import Foundation
import os
import Security

nonisolated struct MediaStreamHTTPRequest: Equatable, Sendable {
    enum Method: String, Equatable, Sendable {
        case get = "GET"
        case head = "HEAD"
    }

    let method: Method
    let url: URL
    let range: String?
    let ifRange: String?
    let ifNoneMatch: String?

    init(
        method: Method,
        url: URL,
        range: String? = nil,
        ifRange: String? = nil,
        ifNoneMatch: String? = nil
    ) {
        self.method = method
        self.url = url
        self.range = range
        self.ifRange = ifRange
        self.ifNoneMatch = ifNoneMatch
    }

    func makeURLRequest() -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpShouldHandleCookies = false
        if let range {
            request.setValue(range, forHTTPHeaderField: "Range")
        }
        if let ifRange {
            request.setValue(ifRange, forHTTPHeaderField: "If-Range")
        }
        if let ifNoneMatch {
            request.setValue(ifNoneMatch, forHTTPHeaderField: "If-None-Match")
        }
        return request
    }
}

nonisolated final class MediaStreamByteChannel: Sendable {
    private static let highWaterKibibytes = 512
    private static let lowWaterKibibytes = 128
    static let highWaterBytes = highWaterKibibytes * ByteCount.kibibyte
    static let lowWaterBytes = lowWaterKibibytes * ByteCount.kibibyte

    private enum Phase {
        case cancelled
        case finished((any Error)?)
        case flowing
        case paused
    }

    private enum AppliedControl {
        case cancelled
        case flowing
        case paused
    }

    private enum ControlAction {
        case cancel(@Sendable () -> Void)
        case resume(@Sendable () -> Void)
        case suspend(@Sendable () -> Void)
    }

    private struct State: @unchecked Sendable {
        var phase: Phase = .flowing
        var chunks: [Data] = []
        var bufferedBytes = 0
        var waiter: CheckedContinuation<Data?, any Error>?
        var cancelAction: (@Sendable () -> Void)?
        var suspendAction: (@Sendable () -> Void)?
        var resumeAction: (@Sendable () -> Void)?
    }

    private enum NextDecision {
        case chunk(Data, Bool)
        case eof
        case failure(any Error)
        case parked
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let controlLock = OSAllocatedUnfairLock(initialState: AppliedControl.flowing)

    func attachControls(
        cancel: @escaping @Sendable () -> Void,
        suspend: @escaping @Sendable () -> Void,
        resume: @escaping @Sendable () -> Void
    ) {
        let needsSync = state.withLock { current -> Bool in
            switch current.phase {
            case .finished:
                return false
            case .cancelled:
                current.cancelAction = cancel
                return true
            case .flowing, .paused:
                current.cancelAction = cancel
                current.suspendAction = suspend
                current.resumeAction = resume
                if case .paused = current.phase { return true }
                return false
            }
        }
        if needsSync { syncTaskControl() }
    }

    func push(_ data: Data) {
        guard !data.isEmpty else { return }
        let outcome = state.withLock { current -> (waiter: CheckedContinuation<Data?, any Error>?, needsSync: Bool) in
            switch current.phase {
            case .finished, .cancelled:
                return (nil, false)
            case .flowing, .paused:
                break
            }
            if let waiter = current.waiter {
                current.waiter = nil
                return (waiter, false)
            }
            current.chunks.append(data)
            current.bufferedBytes += data.count
            if case .flowing = current.phase, current.bufferedBytes >= Self.highWaterBytes {
                current.phase = .paused
                return (nil, true)
            }
            return (nil, false)
        }
        outcome.waiter?.resume(returning: data)
        if outcome.needsSync { syncTaskControl() }
    }

    func finish(error: (any Error)? = nil) {
        let waiter = state.withLock { current -> CheckedContinuation<Data?, any Error>? in
            switch current.phase {
            case .finished, .cancelled:
                return nil
            case .flowing, .paused:
                break
            }
            current.phase = .finished(error)
            current.cancelAction = nil
            current.suspendAction = nil
            current.resumeAction = nil
            if error != nil {
                current.chunks.removeAll()
                current.bufferedBytes = 0
            }
            let pending = current.waiter
            current.waiter = nil
            return pending
        }
        if let waiter {
            if let error {
                waiter.resume(throwing: error)
            } else {
                waiter.resume(returning: nil)
            }
        }
    }

    func cancel() {
        let outcome = state.withLock { current -> (waiter: CheckedContinuation<Data?, any Error>?, needsSync: Bool) in
            switch current.phase {
            case .finished, .cancelled:
                return (nil, false)
            case .flowing, .paused:
                break
            }
            current.phase = .cancelled
            current.chunks.removeAll()
            current.bufferedBytes = 0
            current.suspendAction = nil
            current.resumeAction = nil
            let pending = current.waiter
            current.waiter = nil
            return (pending, true)
        }
        if outcome.needsSync { syncTaskControl() }
        outcome.waiter?.resume(throwing: CancellationError())
    }

    func next() async throws -> Data? {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                deliverNext(to: continuation)
            }
        } onCancel: {
            cancel()
        }
    }

    private func deliverNext(to continuation: CheckedContinuation<Data?, any Error>) {
        let decision = state.withLock { current -> NextDecision in
            if !current.chunks.isEmpty {
                let chunk = current.chunks.removeFirst()
                current.bufferedBytes -= chunk.count
                var needsSync = false
                if case .paused = current.phase, current.bufferedBytes <= Self.lowWaterBytes {
                    current.phase = .flowing
                    needsSync = true
                }
                return .chunk(chunk, needsSync)
            }
            switch current.phase {
            case .finished(let error):
                return error.map(NextDecision.failure) ?? .eof
            case .cancelled:
                return .failure(CancellationError())
            case .flowing, .paused:
                current.waiter = continuation
                return .parked
            }
        }
        switch decision {
        case let .chunk(chunk, needsSync):
            if needsSync { syncTaskControl() }
            continuation.resume(returning: chunk)
        case .eof:
            continuation.resume(returning: nil)
        case .failure(let error):
            continuation.resume(throwing: error)
        case .parked:
            break
        }
    }

    private func syncTaskControl() {
        controlLock.withLock { applied in
            while let action = nextControlAction(applied: applied) {
                switch action {
                case .cancel(let invoke):
                    applied = .cancelled
                    invoke()
                case .suspend(let invoke):
                    applied = .paused
                    invoke()
                case .resume(let invoke):
                    applied = .flowing
                    invoke()
                }
            }
        }
    }

    private func nextControlAction(applied: AppliedControl) -> ControlAction? {
        state.withLock { current -> ControlAction? in
            switch current.phase {
            case .cancelled:
                guard applied != .cancelled, let cancel = current.cancelAction else { return nil }
                current.cancelAction = nil
                return .cancel(cancel)
            case .finished:
                return nil
            case .paused:
                guard applied == .flowing, let suspend = current.suspendAction else { return nil }
                return .suspend(suspend)
            case .flowing:
                guard applied == .paused, let resume = current.resumeAction else { return nil }
                return .resume(resume)
            }
        }
    }

    static func preloaded(_ chunks: [Data]) -> MediaStreamByteChannel {
        let channel = MediaStreamByteChannel()
        for chunk in chunks where !chunk.isEmpty {
            channel.push(chunk)
        }
        channel.finish()
        return channel
    }
}

nonisolated struct MediaStreamHTTPResponse: Sendable {
    let statusCode: Int
    let contentType: String?
    let contentLength: Int64?
    let contentRange: String?
    let etag: String?
    let acceptRanges: String?
    let chunks: MediaStreamByteChannel

    init(
        statusCode: Int,
        contentType: String? = nil,
        contentLength: Int64? = nil,
        contentRange: String? = nil,
        etag: String? = nil,
        acceptRanges: String? = nil,
        chunks: MediaStreamByteChannel = .preloaded([])
    ) {
        self.statusCode = statusCode
        self.contentType = contentType
        self.contentLength = contentLength
        self.contentRange = contentRange
        self.etag = etag
        self.acceptRanges = acceptRanges
        self.chunks = chunks
    }

    init(httpResponse: HTTPURLResponse, chunks: MediaStreamByteChannel) {
        statusCode = httpResponse.statusCode
        contentType = httpResponse.value(forHTTPHeaderField: "Content-Type")
        if let lengthHeader = httpResponse.value(forHTTPHeaderField: "Content-Length"),
           let parsedLength = Int64(lengthHeader.trimmingCharacters(in: .whitespacesAndNewlines)),
           parsedLength >= 0 {
            contentLength = parsedLength
        } else if httpResponse.expectedContentLength >= 0 {
            contentLength = httpResponse.expectedContentLength
        } else {
            contentLength = nil
        }
        contentRange = httpResponse.value(forHTTPHeaderField: "Content-Range")
        etag = httpResponse.value(forHTTPHeaderField: "ETag")
        acceptRanges = httpResponse.value(forHTTPHeaderField: "Accept-Ranges")
        self.chunks = chunks
    }

    var supportsByteRanges: Bool {
        acceptRanges?.lowercased().contains("bytes") == true
    }

    func cancel() {
        chunks.cancel()
    }
}

nonisolated protocol MediaStreamHTTPTransport: Sendable {
    func open(_ request: MediaStreamHTTPRequest, endpoint: MediaStreamEndpoint) async throws -> MediaStreamHTTPResponse
    func invalidate(backendKey: String?) async
}

nonisolated final class MediaStreamSessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct TaskEntry: @unchecked Sendable {
        let channel: MediaStreamByteChannel
        var responseContinuation: CheckedContinuation<MediaStreamHTTPResponse, any Error>?
        var pinMismatch: (host: String, fingerprint: String)?
    }

    private struct Registry: @unchecked Sendable {
        var entries: [Int: TaskEntry] = [:]
        var cancelledTaskIDs: Set<Int> = []
    }

    let tls: MediaStreamEndpoint.TLSMode
    private let registry = OSAllocatedUnfairLock(initialState: Registry())

    init(tls: MediaStreamEndpoint.TLSMode) {
        self.tls = tls
    }

    @discardableResult
    func register(
        taskID: Int,
        channel: MediaStreamByteChannel,
        continuation: CheckedContinuation<MediaStreamHTTPResponse, any Error>
    ) -> Bool {
        let accepted = registry.withLock { current -> Bool in
            if current.cancelledTaskIDs.remove(taskID) != nil || Task.isCancelled {
                return false
            }
            current.entries[taskID] = TaskEntry(channel: channel, responseContinuation: continuation)
            return true
        }
        if !accepted {
            continuation.resume(throwing: CancellationError())
            channel.cancel()
        }
        return accepted
    }

    func cancelRegistration(taskID: Int) {
        let entry = registry.withLock { current -> TaskEntry? in
            if let existing = current.entries.removeValue(forKey: taskID) {
                return existing
            }
            current.cancelledTaskIDs.insert(taskID)
            return nil
        }
        entry?.responseContinuation?.resume(throwing: CancellationError())
        entry?.channel.cancel()
    }

    func recordPinMismatch(taskID: Int, host: String, fingerprint: String) {
        registry.withLock { current in
            current.entries[taskID]?.pinMismatch = (host: host, fingerprint: fingerprint)
        }
    }

    func hasRegistration(taskID: Int) -> Bool {
        registry.withLock { $0.entries[taskID] != nil }
    }

    func completeTask(taskID: Int, error: (any Error)?) {
        let entry = registry.withLock { current -> TaskEntry? in
            current.cancelledTaskIDs.remove(taskID)
            return current.entries.removeValue(forKey: taskID)
        }
        guard let entry else { return }
        let mappedError: (any Error)?
        if let error {
            if let mismatch = entry.pinMismatch, (error as NSError).domain == NSURLErrorDomain {
                mappedError = MediaStreamError.certificateMismatch(host: mismatch.host, fingerprint: mismatch.fingerprint)
            } else {
                mappedError = error
            }
        } else {
            mappedError = nil
        }
        if let continuation = entry.responseContinuation {
            continuation.resume(throwing: mappedError ?? URLError(.badServerResponse))
        }
        entry.channel.finish(error: mappedError)
    }

    nonisolated static func certificateFingerprint(in serverTrust: SecTrust?) -> String? {
        guard let serverTrust,
              SecTrustGetCertificateCount(serverTrust) > 0,
              let certChain = SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate],
              let serverCert = certChain.first
        else { return nil }
        let certData = SecCertificateCopyData(serverCert) as Data
        return WebSocketConnection.fingerprint(ofCertificate: certData)
    }

    nonisolated static func matchesPinnedCertificate(
        serverTrust: SecTrust?,
        expectedFingerprint: String
    ) -> Bool {
        guard let received = certificateFingerprint(in: serverTrust) else { return false }
        return WebSocketConnection.fingerprintMatches(received, pinned: expectedFingerprint)
    }

    func urlSession(
        _: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        // swiftlint:disable:next unneeded_escaping
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
            completionHandler(.rejectProtectionSpace, nil)
            return
        }
        switch tls {
        case .caVerified:
            completionHandler(.performDefaultHandling, nil)
        case .pinned(let expectedFingerprint):
            guard let serverTrust = challenge.protectionSpace.serverTrust,
                  let received = Self.certificateFingerprint(in: serverTrust) else {
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            if WebSocketConnection.fingerprintMatches(received, pinned: expectedFingerprint) {
                completionHandler(.useCredential, URLCredential(trust: serverTrust))
            } else {
                recordPinMismatch(
                    taskID: task.taskIdentifier,
                    host: challenge.protectionSpace.host,
                    fingerprint: received
                )
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
        #if DEBUG
        case .insecureLoopback:
            completionHandler(.cancelAuthenticationChallenge, nil)
        #endif
        }
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        // swiftlint:disable:next unneeded_escaping
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        // swiftlint:disable:next unneeded_escaping
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let taken = registry.withLock { current -> (MediaStreamByteChannel, CheckedContinuation<MediaStreamHTTPResponse, any Error>)? in
            guard var entry = current.entries[dataTask.taskIdentifier],
                  let continuation = entry.responseContinuation
            else { return nil }
            entry.responseContinuation = nil
            current.entries[dataTask.taskIdentifier] = entry
            return (entry.channel, continuation)
        }
        guard let (channel, continuation) = taken else {
            completionHandler(.cancel)
            return
        }
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            continuation.resume(throwing: URLError(.badServerResponse))
            channel.finish(error: URLError(.badServerResponse))
            return
        }
        completionHandler(.allow)
        continuation.resume(returning: MediaStreamHTTPResponse(httpResponse: http, chunks: channel))
    }

    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let channel = registry.withLock { $0.entries[dataTask.taskIdentifier]?.channel }
        channel?.push(data)
    }

    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        completeTask(taskID: task.taskIdentifier, error: error)
    }
}

actor URLSessionMediaStreamTransport: MediaStreamHTTPTransport {
    nonisolated private struct PoolKey: Hashable, Sendable {
        let sessionScope: String
        let backendKey: String
        let tls: MediaStreamEndpoint.TLSMode
    }

    nonisolated private struct PooledSession {
        let session: URLSession
        let delegate: MediaStreamSessionDelegate
    }

    private static let requestTimeoutSeconds: TimeInterval = 30
    private static let maxConnectionsPerHost = 6

    private var sessions: [PoolKey: PooledSession] = [:]

    deinit {
        for entry in sessions.values {
            entry.session.invalidateAndCancel()
        }
    }

    var pooledSessionCount: Int { sessions.count }

    func prepareSession(for endpoint: MediaStreamEndpoint) {
        _ = session(for: endpoint)
    }

    func open(
        _ request: MediaStreamHTTPRequest,
        endpoint: MediaStreamEndpoint
    ) async throws -> MediaStreamHTTPResponse {
        try Task.checkCancellation()
        let pooled = session(for: endpoint)
        let dataTask = pooled.session.dataTask(with: request.makeURLRequest())
        let channel = MediaStreamByteChannel()
        let taskID = dataTask.taskIdentifier
        let delegate = pooled.delegate
        channel.attachControls(
            cancel: { dataTask.cancel() },
            suspend: { dataTask.suspend() },
            resume: { dataTask.resume() }
        )
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if delegate.register(taskID: taskID, channel: channel, continuation: continuation) {
                    dataTask.resume()
                }
            }
        } onCancel: {
            delegate.cancelRegistration(taskID: taskID)
            dataTask.cancel()
        }
    }

    func invalidate(backendKey: String?) {
        if let backendKey {
            let matching = sessions.keys.filter { $0.backendKey == backendKey || $0.sessionScope == backendKey }
            for key in matching {
                sessions.removeValue(forKey: key)?.session.invalidateAndCancel()
            }
            return
        }
        let existing = sessions.values
        sessions.removeAll()
        for entry in existing {
            entry.session.invalidateAndCancel()
        }
    }

    private func session(for endpoint: MediaStreamEndpoint) -> PooledSession {
        let key = PoolKey(sessionScope: endpoint.sessionScope, backendKey: endpoint.backendKey, tls: endpoint.tls)
        if let existing = sessions[key] {
            return existing
        }
        let staleKeys = sessions.keys.filter { existing in
            existing.sessionScope == endpoint.sessionScope || existing.backendKey == endpoint.backendKey
        }
        for stale in staleKeys {
            sessions.removeValue(forKey: stale)?.session.finishTasksAndInvalidate()
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = Self.requestTimeoutSeconds
        configuration.httpMaximumConnectionsPerHost = Self.maxConnectionsPerHost
        let delegate = MediaStreamSessionDelegate(tls: endpoint.tls)
        let delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.name = "com.cloudlands.intent.media-stream-session"
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: delegateQueue)
        let pooled = PooledSession(session: session, delegate: delegate)
        sessions[key] = pooled
        return pooled
    }
}
