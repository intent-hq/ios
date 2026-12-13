import Foundation

extension ConnectionManager {
    nonisolated private static let webSocketErrorDomain = "WebSocket"
    private static let requestTimedOutErrorCode = -2
    private static let connectionClosedErrorCode = -3
    private static let notConnectedErrorCode = -4

    static func notConnectedRequestError() -> NSError {
        localRequestError(code: notConnectedErrorCode, message: "Not connected to \(UserFacingErrorText.hostComputer).", classification: .notConnected)
    }

    // MARK: - Public API

    static let defaultRequestTimeout: TimeInterval = 10

    func request(
        _ method: String,
        params: [String: Any] = [:],
        timeout: TimeInterval = ConnectionManager.defaultRequestTimeout
    ) async throws -> Any {
        if let requestTransport { return try await requestTransport.response(for: method, params: params, on: self) }
        guard let currentSocket = socket else {
            let error = Self.notConnectedRequestError()
            recordRequestFailure(error)
            throw error
        }

        let id = takeNextRequestId()

        var rpcDict: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
        if !params.isEmpty {
            rpcDict["params"] = params
        }
        let data: Data
        do {
            data = try JSONSerialization.data(withJSONObject: rpcDict)
        } catch {
            let owned = DiagnosticErrorOwnership.attaching(
                to: error as NSError,
                failure: DiagnosticFailure(origin: .localRequest, classification: .encodingFailed)
            )
            recordRequestFailure(owned)
            throw owned
        }
        guard let requestText = String(data: data, encoding: .utf8) else {
            throw WebSocketTransportError.failed(
                host: currentSocket.host,
                message: "JSON-RPC request was not valid UTF-8"
            )
        }

        return try await awaitResponse(id: id, timeout: timeout) { [weak self] in
            AppLog.connection.debug("[ConnectionManager] Writing request id=\(id) method=\(method), socket=\(self?.socket != nil ? "exists" : "nil")")
            return Task { [weak self] in
                do {
                    try await currentSocket.send(requestText)
                    guard !Task.isCancelled else { return }
                    AppLog.connection.debug("[ConnectionManager] Write completed for request id=\(id) method=\(method)")
                } catch {
                    guard !Task.isCancelled else { return }
                    AppLog.connection.debug("[ConnectionManager] Write failed for request id=\(id) method=\(method): \(error.localizedDescription)")
                    guard self?.socket === currentSocket else { return }
                    self?.handleDisconnection(cause: .socketFailure, failure: TransportDiagnosticFailure.classify(error))
                }
            }
        }
    }

    private static func localRequestError(
        code: Int,
        message: String,
        classification: DiagnosticFailure.Classification,
        suppressed: Bool = false
    ) -> NSError {
        DiagnosticErrorOwnership.attaching(
            to: NSError(
                domain: webSocketErrorDomain,
                code: code,
                userInfo: [NSLocalizedDescriptionKey: message]
            ),
            failure: DiagnosticFailure(origin: .localRequest, classification: classification),
            suppressed: suppressed
        )
    }

    func awaitResponse(
        id: Int,
        timeout: TimeInterval,
        write: @escaping @MainActor () -> Task<Void, Never>?
    ) async throws -> Any {
        let timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0, timeout)))
            guard !Task.isCancelled else { return }
            if let continuation = self?.pendingRequests.removeValue(forKey: id) {
                continuation.resume(throwing: Self.localRequestError(
                    code: Self.requestTimedOutErrorCode,
                    message: UserFacingErrorText.timedOut(host: ""),
                    classification: .requestTimeout
                ))
            }
        }
        var writeTask: Task<Void, Never>?
        defer {
            timeoutTask.cancel()
            writeTask?.cancel()
        }
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Any, Error>) in
                    guard !Task.isCancelled else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    pendingRequests[id] = continuation
                    writeTask = write()
                }
            } onCancel: {
                Task { @MainActor [weak self] in
                    if let continuation = self?.pendingRequests.removeValue(forKey: id) {
                        continuation.resume(throwing: CancellationError())
                    }
                }
            }
        } catch {
            recordRequestFailure(error)
            throw error
        }
    }

    func recordRequestFailure(_ error: any Error) {
        let owner = DiagnosticRequestContext.owner ?? .init(operation: .otherRequest, site: .connectionManager)
        guard owner.recording == .immediate, !Task.isCancelled else { return }
        let failure = DiagnosticErrorOwnership.failure(for: error)
        DiagnosticErrorOwnership.record(
            error,
            event: DiagnosticEvent(
                kind: owner.kind,
                operation: owner.operation,
                site: owner.site,
                stage: .request,
                outcome: owner.outcome,
                failure: failure,
                effect: Self.requestFailureEffect(for: failure)
            ),
            store: diagnostics
        )
    }

    nonisolated private static func requestFailureEffect(for failure: DiagnosticFailure) -> DiagnosticEvent.Effect {
        if failure.origin == .remoteRPC { return .remoteRejected }
        if failure.classification == .notConnected || failure.classification == .encodingFailed { return .notSent }
        return .unknown
    }

    nonisolated static func parseInboundFrame(_ text: String) -> InboundFrame? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        if let method = json["method"] as? String, let id = json["id"], id is String || id is Int {
            return .request(id: InboundJSONValue(value: id), method: method, params: InboundJSONValue(value: json["params"] ?? [:]))
        }
        if let id = json["id"] as? Int {
            guard let error = json["error"] as? [String: Any] else {
                return .response(id: id, result: InboundJSONValue(value: json["result"] as Any))
            }
            let parsedCode = error["code"] as? Int
            let code = parsedCode ?? -1
            let topMessage = error["message"] as? String ?? "Unknown error"
            let errorData = error["data"] as? [String: Any]
            let dataMessage = (error["data"] as? String) ?? (errorData?["message"] as? String)
            let effectiveMessage = dataMessage.flatMap { $0.isEmpty ? nil : $0 } ?? topMessage
            let dataCode = errorData?["code"] as? String
            var userInfo: [String: Any] = [
                NSLocalizedDescriptionKey: UserFacingErrorText.remote(
                    message: effectiveMessage, code: parsedCode, dataCode: dataCode
                ),
                NSDebugDescriptionErrorKey: parsedCode == nil ? effectiveMessage : "\(effectiveMessage) (\(code))"
            ]
            if let dataCode {
                userInfo[NSError.intentErrorDataCodeKey] = dataCode
            }
            return .error(
                id: id,
                error: DiagnosticErrorOwnership.attaching(
                    to: NSError(domain: Self.webSocketErrorDomain, code: code, userInfo: userInfo),
                    failure: .remoteRPC(code: code)
                )
            )
        }
        if let method = json["method"] as? String {
            let params = json["params"] as Any
            if let push = SubscriptionPush.parse(method: method, params: params) {
                return .subscriptionPush(push)
            }
            return .notification(method: method, params: InboundJSONValue(value: params))
        }
        return nil
    }

    func handleTextMessage(_ text: String) {
        let parseStart = CFAbsoluteTimeGetCurrent()
        guard let frame = Self.parseInboundFrame(text) else {
            recordMalformedFrame()
            return
        }
        let parseElapsed = CFAbsoluteTimeGetCurrent() - parseStart
        dispatchInboundFrame(
            frame,
            byteCount: text.utf8.count,
            parseElapsed: parseElapsed,
            waitElapsed: 0
        )
    }

    func dispatchInboundFrame(
        _ frame: InboundFrame,
        byteCount: Int,
        parseElapsed: TimeInterval,
        waitElapsed: TimeInterval
    ) {
        let dispatchStart = CFAbsoluteTimeGetCurrent()
        switch frame {
        case let .request(id, method, params):
            handleReverseRequest(id: id.value, method: method, params: params.value)
        case let .response(id, result):
            pendingRequests.removeValue(forKey: id)?.resume(returning: result.value)
        case let .error(id, error):
            pendingRequests.removeValue(forKey: id)?.resume(throwing: error)
        case .subscriptionPush(let push):
            subscriptionRouter.route(push)
        case let .notification(method, params):
            invalidatePrincipalIfNeeded(method: method, params: params.value)
            if !subscriptionRouter.route(method: method, params: params.value) {
                for handler in eventHandlers.values {
                    handler(method, params.value)
                }
            }
        }
        let dispatchElapsed = CFAbsoluteTimeGetCurrent() - dispatchStart
        if let line = Self.slowFrameLogLine(
            label: frame.label,
            byteCount: byteCount,
            parseElapsed: parseElapsed,
            waitElapsed: waitElapsed,
            dispatchElapsed: dispatchElapsed,
            threshold: Constants.Connection.slowFrameLogThreshold
        ) {
            AppLog.connection.info("\(line)")
        }
    }

    // swiftlint:disable:next function_parameter_count
    nonisolated static func slowFrameLogLine(
        label: String,
        byteCount: Int,
        parseElapsed: TimeInterval,
        waitElapsed: TimeInterval,
        dispatchElapsed: TimeInterval,
        threshold: TimeInterval
    ) -> String? {
        guard parseElapsed > threshold || waitElapsed > threshold || dispatchElapsed > threshold else {
            return nil
        }
        return "[ConnectionManager] slow frame \(label) bytes=\(byteCount) "
            + "parse=\(Int(parseElapsed * millisecondsPerSecond))ms "
            + "wait=\(Int(waitElapsed * millisecondsPerSecond))ms "
            + "dispatch=\(Int(dispatchElapsed * millisecondsPerSecond))ms"
    }

    func removeEventHandler(id: UUID) {
        eventHandlers.removeValue(forKey: id)
    }

    @discardableResult
    func onEvent(_ handler: @escaping (String, Any) -> Void) -> UUID {
        let id = UUID()
        eventHandlers[id] = handler
        return id
    }

    // MARK: - Subscription Push Routing

    func registerSubscriptionHandler(id: String, handler: @escaping @MainActor (SubscriptionPush) -> Void) {
        subscriptionRouter.register(id: id, handler: handler)
    }

    var subscriptionHandlerCount: Int {
        subscriptionRouter.handlerCount
    }

    func unregisterSubscriptionHandler(id: String) {
        subscriptionRouter.unregister(id: id)
    }

    func hasBufferedSubscriptionPush(for id: String) -> Bool {
        subscriptionRouter.hasBufferedPush(for: id)
    }

    func hasRecentlyUnregisteredSubscription(id: String) -> Bool {
        subscriptionRouter.hasRecentlyUnregisteredId(id)
    }

    var bufferedSubscriptionPushCount: Int {
        subscriptionRouter.bufferedPushCount
    }

    @MainActor
    func dispatchMessage(_ text: String) {
        handleTextMessage(text)
    }

    nonisolated static let globalEventTypes = [
        "workspace:*", "note:*", "agent:*", "browser:*", "specialists:changed", "settings:changed", "host:members-changed"
    ]
    nonisolated static let globalSubscriptionMaxAttempts = 5
    nonisolated static let globalSubscriptionBackoffMaximumSeconds = 8
    nonisolated static let globalSubscriptionBackoffMaximumExponent = 3
    nonisolated static let globalSubscriptionBackoffMaximum: Duration = .seconds(
        globalSubscriptionBackoffMaximumSeconds
    )

    nonisolated static func globalSubscriptionBackoff(afterAttempt attempt: Int) -> Duration {
        let exponent = min(
            max(attempt, 1) - 1,
            Self.globalSubscriptionBackoffMaximumExponent
        )
        let backoff: Duration = .seconds(1 << exponent)
        return min(backoff, Self.globalSubscriptionBackoffMaximum)
    }

    private func isCurrentGlobalSubscription(
        socket currentSocket: WebSocketConnection,
        generation: Int
    ) -> Bool {
        connectionGeneration == generation && socket === currentSocket
    }

    private func requestGlobalSubscription(attempt: Int) async throws {
        let owner = DiagnosticRequestContext.Owner(
            operation: .subscriptionGlobal,
            site: .connectionManager,
            outcome: attempt >= Self.globalSubscriptionMaxAttempts ? .exhausted : .retrying,
            kind: .subscriptionRecovery
        )
        _ = try await DiagnosticRequestContext.$owner.withValue(owner) {
            try await request(
                "events.subscribe",
                params: [
                    "eventTypes": Self.globalEventTypes,
                    "replaceGroup": "global"
                ]
            )
        }
    }

    private func runGlobalSubscription(
        socket currentSocket: WebSocketConnection,
        generation: Int,
        clock: any HeartbeatClock
    ) async {
        var attempt = 1
        while true {
            guard !Task.isCancelled,
                  isCurrentGlobalSubscription(socket: currentSocket, generation: generation)
            else { return }
            do {
                try await requestGlobalSubscription(attempt: attempt)
                guard !Task.isCancelled,
                      isCurrentGlobalSubscription(socket: currentSocket, generation: generation)
                else { return }
                globalSubscriptionState = .subscribed
                diagnostics.record(DiagnosticEvent(
                    kind: .subscriptionRecovery,
                    operation: .subscriptionGlobal,
                    site: .connectionManager,
                    stage: .response,
                    outcome: attempt == 1 ? .succeeded : .recovered
                ))
                AppLog.connection.debug("[ConnectionManager] Subscribed to all events (attempt \(attempt))")
                return
            } catch {
                guard !Task.isCancelled,
                      isCurrentGlobalSubscription(socket: currentSocket, generation: generation)
                else { return }
                if attempt >= Self.globalSubscriptionMaxAttempts {
                    globalSubscriptionState = .failed(
                        attempts: attempt,
                        lastError: error.localizedDescription
                    )
                    AppLog.connection.error("[ConnectionManager] Failed to subscribe after \(attempt) attempts: \(error)")
                    return
                }
                let backoff = Self.globalSubscriptionBackoff(afterAttempt: attempt)
                attempt += 1
                globalSubscriptionState = .subscribing(attempt: attempt)
                do {
                    try await clock.sleep(for: backoff)
                } catch {
                    return
                }
            }
        }
    }

    func subscribeToAllEvents() {
        globalSubscriptionTask?.cancel()
        guard let currentSocket = socket else {
            globalSubscriptionState = .idle
            return
        }
        let generation = connectionGeneration
        let clock = heartbeatClock
        globalSubscriptionState = .subscribing(attempt: 1)
        globalSubscriptionTask = Task { [weak self] in
            await self?.runGlobalSubscription(
                socket: currentSocket,
                generation: generation,
                clock: clock
            )
        }
    }

    func retryGlobalSubscription() {
        guard connectionState == .connected, socket != nil else { return }
        subscribeToAllEvents()
    }

    func stopGlobalSubscription() {
        globalSubscriptionTask?.cancel()
        globalSubscriptionTask = nil
        globalSubscriptionState = .idle
    }

    func failAllPending(error message: String) {
        let pending = pendingRequests
        pendingRequests.removeAll()
        for (_, continuation) in pending {
            continuation.resume(throwing: Self.localRequestError(
                code: Self.connectionClosedErrorCode,
                message: message,
                classification: .connectionClosed,
                suppressed: true
            ))
        }
    }
}

nonisolated protocol HeartbeatClock: Sendable {
    func sleep(for duration: Duration) async throws
}

nonisolated struct ContinuousHeartbeatClock: HeartbeatClock {
    func sleep(for duration: Duration) async throws {
        try await ContinuousClock().sleep(for: duration)
    }
}
