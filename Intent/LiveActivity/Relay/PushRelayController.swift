#if os(iOS)
import ActivityKit
import Combine
import Foundation
import UIKit

@MainActor
final class PushRelayController {
    static let shared = PushRelayController()

    private static let methodNotFoundCode = -32_601
    private static let relayNotFoundStatus = 404
    private static let snapshotStaleAfter: TimeInterval = 600
    private static let tokenSyncMaxAttempts = 3
    private static let tokenSyncRetryDelay: Duration = .seconds(1)

    private let defaults: UserDefaults = .standard
    private var state: RelayLinkState
    private var key: RelayDeviceKey?
    private var sessions: [UUID: BackendSession] = [:]
    private var connectionObservers: [UUID: AnyCancellable] = [:]
    private var declined: Set<UUID> = []
    private var linking: Set<UUID> = []
    private var removedConnections: Set<UUID> = []
    private var relayOperations: Task<Void, Never>?
    private var pushToken: String?
    private var pushToStartToken: String?
    private var trackedActivity: (id: String, token: String?)?
    private var observedActivities: Set<String> = []
    private var retiredActivities: Set<String> = []
    private var tokenSync = LiveActivityTokenSync()
    private let deviceSync = CoalescedRead()
    private let activityTokenSync = CoalescedRead()
    private var activeObserver: NSObjectProtocol?

    private init() {
        state = RelayLinkState.load(from: defaults)
    }

    func deliversAlerts(for connectionId: UUID) -> Bool {
        state.link(for: connectionId) != nil
    }

    func start() {
        AgentLiveActivityController.shared.setRelayDriven(state.isRelayDriven)
        Task { [weak self] in
            await Self.pushToStartTokens { token in self?.pushToStartTokenChanged(token) }
        }
        if state.isRelayDriven {
            reconcileActivities()
        }
        Task { [weak self] in
            await Self.activityIDs { id in self?.activityObserved(id: id) }
        }
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.becameActive() }
        }
    }

    // MARK: - Sessions

    func attach(_ session: BackendSession) {
        guard let connectionId = session.backendID?.connectionID else { return }
        sessions[connectionId] = session
        connectionObservers[connectionId] = session.connection.connectionStatePublisher
            .filter { $0 == .connected }
            .sink { [weak self] _ in
                Task { @MainActor in self?.linkIfNeeded(connectionId) }
            }
    }

    func detach(_ backendID: BackendID) {
        sessions[backendID.connectionID] = nil
        connectionObservers[backendID.connectionID] = nil
    }

    func connectionsRemoved(_ backendIDs: [BackendID]) {
        for backendID in backendIDs {
            removedConnections.insert(backendID.connectionID)
            Task { await unlink(connectionId: backendID.connectionID) }
        }
    }

    // MARK: - Tokens and preferences

    func deviceTokenChanged(_ token: Data) {
        pushToken = token.hexString
        scheduleDeviceSync()
    }

    func preferencesChanged() {
        if state.isRelayDriven, !isEnabled {
            endAllRelayActivities()
        }
        scheduleDeviceSync()
        for connectionId in sessions.keys { linkIfNeeded(connectionId) }
    }

    private func pushToStartTokenChanged(_ token: Data) {
        pushToStartToken = token.hexString
        scheduleDeviceSync()
    }

    static let quietWhileDesktopActiveKey = "quietWhileDesktopActive"

    private var isEnabled: Bool {
        defaults.object(forKey: AgentLiveActivityController.enabledKey) as? Bool ?? true
    }

    private var quietWhileDesktopActive: Bool {
        defaults.object(forKey: Self.quietWhileDesktopActiveKey) as? Bool ?? true
    }

    private func currentDevice() -> RelayDeviceInfo {
        RelayDeviceInfo(
            bundleId: Bundle.main.bundleIdentifier,
            apsEnvironment: Bundle.main.object(forInfoDictionaryKey: "IntentApsEnvironment") as? String ?? "production",
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            osVersion: UIDevice.current.systemVersion,
            pushToken: pushToken ?? state.sentDevice?.pushToken,
            pushToStartToken: pushToStartToken ?? state.sentDevice?.pushToStartToken,
            preferences: RelayDeviceInfo.Preferences(
                liveActivity: isEnabled,
                quietWhileDesktopActive: quietWhileDesktopActive
            )
        )
    }

    private func scheduleDeviceSync() {
        guard deviceSync.invalidate() else { return }
        Task { [weak self] in
            guard let self else { return }
            _ = await deviceSync.run(isCurrent: { true }, pass: { [weak self] _ in await self?.syncDevice() })
            deviceSync.settleScheduled()
        }
    }

    private func syncDevice() async {
        await Self.withBackgroundTask(name: "Push relay device sync") {
            let device = currentDevice()
            guard let patch = state.devicePatch(for: device), let client = makeClient() else { return }
            do {
                try await client.updateDevice(patch)
                state.sentDevice = patch
                state.save(to: defaults)
            } catch {
                AppLog.notifications.warning("[PushRelay] Device update failed: \(error)")
            }
        }
    }

    // MARK: - Linking

    private func linkIfNeeded(_ connectionId: UUID) {
        guard let session = sessions[connectionId],
              state.shouldLink(
                  connectionId: connectionId,
                  enabled: isEnabled,
                  connected: session.connection.connectionState == .connected,
                  declined: declined
              ),
              linking.insert(connectionId).inserted
        else { return }
        Task {
            defer { linking.remove(connectionId) }
            do {
                try await link(connectionId, over: session.connection)
            } catch {
                declined.insert(connectionId)
                if (error as NSError).code != Self.methodNotFoundCode {
                    AppLog.notifications.warning("[PushRelay] Link failed: \(error)")
                }
            }
        }
    }

    private func link(_ connectionId: UUID, over connection: any SessionConnectionManaging) async throws {
        let response = try await connection.request("push.createLink", params: [:], timeout: ConnectionManager.defaultRequestTimeout)
        guard let result = response as? [String: Any],
              let linkToken = result["linkToken"] as? String,
              let relayURL = (result["relayUrl"] as? String).flatMap(URL.init(string:))
        else { throw RelayClientError.invalidResponse }
        guard state.accepts(relayURL: relayURL) else {
            AppLog.notifications.warning("[PushRelay] Machine uses another relay: \(relayURL)")
            declined.insert(connectionId)
            return
        }
        let client = try makeClient(baseURL: relayURL)
        let device = currentDevice()
        let forgotten = try await serialized { [self] in
            guard !removedConnections.contains(connectionId) else { return false }
            let registration = try await client.register(linkToken: linkToken, connectionId: connectionId, device: device)
            let link = RelayLink(connectionId: connectionId, daemonId: registration.daemonId, relayURL: relayURL)
            guard !removedConnections.contains(connectionId) else {
                guard state.links.allSatisfy({ $0.daemonId != link.daemonId }) else { return false }
                state.queueUnlink(link)
                state.save(to: defaults)
                return true
            }
            let wasRelayDriven = state.isRelayDriven
            state.record(link)
            state.sentDevice = device
            state.save(to: defaults)
            if !wasRelayDriven {
                if let endedLocalID = AgentLiveActivityController.shared.setRelayDriven(true) {
                    retiredActivities.insert(endedLocalID)
                }
                reconcileActivities()
            }
            return false
        }
        if forgotten { await retryPendingUnlinks() }
    }

    // MARK: - Launch and foreground

    private func becameActive() {
        declined = []
        if let saved = PersistenceManager.shared.loadConnectionsWithOutcome().connections {
            for link in state.staleLinks(savedConnectionIds: Set(saved.map(\.id))) {
                Task { await unlink(connectionId: link.connectionId) }
            }
        }
        Task { await retryPendingUnlinks() }
        for connectionId in sessions.keys { linkIfNeeded(connectionId) }
        scheduleDeviceSync()
        if state.isRelayDriven {
            reconcileActivities()
            scheduleActivityTokenSync()
        }
        Task { await applySnapshot() }
    }

    private func applySnapshot() async {
        guard state.isRelayDriven, isEnabled, let client = makeClient() else { return }
        do {
            let snapshot = try await client.snapshot()
            guard snapshot.contentState.runningCount > 0 else {
                endAllRelayActivities()
                return
            }
            reconcileActivities()
            guard let id = trackedActivity?.id else { return }
            if !snapshot.liveActivityActive, let token = trackedActivity?.token {
                reportActivityToken(token, force: true)
            }
            let content = ActivityContent(
                state: snapshot.contentState,
                staleDate: .now.addingTimeInterval(Self.snapshotStaleAfter)
            )
            await Self.update(id: id, content: content)
        } catch {
            AppLog.notifications.warning("[PushRelay] Snapshot failed: \(error)")
        }
    }

    // MARK: - Relay client

    private func makeClient() -> RelayClient? {
        guard let relayURL = state.relayURL else { return nil }
        return try? makeClient(baseURL: relayURL)
    }

    private func makeClient(baseURL: URL) throws -> RelayClient {
        if key == nil { key = try RelayDeviceKey.loadOrCreate() }
        guard let key else { throw RelayDeviceKey.LoadError.keyCreationFailed }
        return RelayClient(baseURL: baseURL, signer: key)
    }
}

// MARK: - ActivityKit streams

extension PushRelayController {
    nonisolated private static func pushToStartTokens(_ handle: @MainActor @Sendable (Data) -> Void) async {
        for await token in Activity<AgentActivityAttributes>.pushToStartTokenUpdates {
            await handle(token)
        }
    }

    nonisolated private static func activityIDs(_ handle: @MainActor @Sendable (String) -> Void) async {
        for await activity in Activity<AgentActivityAttributes>.activityUpdates {
            let id = activity.id
            await handle(id)
        }
    }

    nonisolated private static func pushTokens(activityID: String, _ handle: @MainActor @Sendable (Data) -> Void) async {
        guard let activity = Activity<AgentActivityAttributes>.activities.first(where: { $0.id == activityID }) else { return }
        for await token in activity.pushTokenUpdates {
            await handle(token)
        }
    }

    nonisolated private static func waitUntilEnded(activityID: String) async {
        guard let activity = Activity<AgentActivityAttributes>.activities.first(where: { $0.id == activityID }) else { return }
        for await state in activity.activityStateUpdates where state == .ended || state == .dismissed {
            return
        }
    }

    nonisolated private static func currentPushToken(activityID: String) -> Data? {
        Activity<AgentActivityAttributes>.activities.first { $0.id == activityID }?.pushToken
    }

    nonisolated private static func update(
        id: String,
        content: ActivityContent<AgentActivityAttributes.ContentState>
    ) async {
        await Activity<AgentActivityAttributes>.activities.first { $0.id == id }?.update(content)
    }

    private static func withBackgroundTask<T>(
        name: String,
        operation: @MainActor () async -> T
    ) async -> T {
        let beginTask: BackgroundTaskManager.BeginTask = { expirationHandler in
            UIApplication.shared.beginBackgroundTask(
                withName: name,
                expirationHandler: expirationHandler
            )
        }
        let task = BackgroundTaskManager(beginTask: beginTask)
        task.beginIfNeeded()
        defer { task.endIfNeeded() }
        return await operation()
    }
}

// MARK: - Live Activity reconciliation

extension PushRelayController {
    private func reconcileActivities(preferredID: String? = nil) {
        guard state.isRelayDriven else { return }
        guard isEnabled else {
            endAllRelayActivities()
            return
        }
        let records = LiveActivityReconciler.currentRecords()
        let plan = LiveActivityReconciler.reconcile(
            records,
            preferredID: preferredID ?? trackedActivity?.id,
            keepEnded: true,
            retiredIDs: retiredActivities
        )
        if !plan.toEnd.isEmpty {
            retiredActivities.formUnion(plan.toEnd)
            let idsToEnd = plan.toEnd
            Task { await LiveActivityReconciler.end(ids: idsToEnd) }
        }
        if let kept = plan.kept, kept.state.isLive {
            let token = kept.pushToken ?? (trackedActivity?.id == kept.id ? trackedActivity?.token : nil)
            trackedActivity = (kept.id, token)
            observeActivity(id: kept.id)
            if let token {
                reportActivityToken(token)
            }
        } else {
            let previousID = trackedActivity?.id
            trackedActivity = nil
            if let previousID {
                retiredActivities.insert(previousID)
                reportActivityEnded()
            }
        }
    }

    private func activityObserved(id: String) {
        guard state.isRelayDriven else { return }
        guard isEnabled else {
            endAllRelayActivities()
            return
        }
        guard !retiredActivities.contains(id) else { return }
        if trackedActivity?.id == id {
            observeActivity(id: id)
            if let token = Self.currentPushToken(activityID: id) {
                activityTokenChanged(id: id, token: token)
            }
            return
        }
        reconcileActivities(preferredID: id)
    }

    private func observeActivity(id: String) {
        guard observedActivities.insert(id).inserted else { return }
        Task { [weak self] in
            await Self.pushTokens(activityID: id) { token in self?.activityTokenChanged(id: id, token: token) }
        }
        Task { [weak self] in
            await Self.waitUntilEnded(activityID: id)
            self?.activityEnded(id: id)
        }
    }

    private func activityTokenChanged(id: String, token: Data) {
        guard state.isRelayDriven, isEnabled, trackedActivity?.id == id else { return }
        let hex = token.hexString
        trackedActivity = (id, hex)
        reportActivityToken(hex)
    }

    private func activityEnded(id: String) {
        observedActivities.remove(id)
        retiredActivities.insert(id)
        guard state.isRelayDriven, trackedActivity?.id == id else { return }
        trackedActivity = nil
        reconcileActivities()
        if trackedActivity == nil {
            reportActivityEnded()
        }
    }

    private func endAllRelayActivities() {
        let records = LiveActivityReconciler.currentRecords()
        retiredActivities.formUnion(records.map(\.id))
        trackedActivity = nil
        tokenSync.reset()
        activityTokenSync.cancel()
        Task { await LiveActivityReconciler.endAll() }
    }

    private func reportActivityToken(_ token: String, force: Bool = false) {
        if tokenSync.reportToken(token, force: force) {
            scheduleActivityTokenSync()
        }
    }

    private func reportActivityEnded() {
        if tokenSync.reportEnded() {
            scheduleActivityTokenSync()
        }
    }

    private func scheduleActivityTokenSync() {
        guard tokenSync.nextReport != nil, activityTokenSync.invalidate() else { return }
        Task { [weak self] in
            guard let self else { return }
            var needsAnother = true
            while needsAnother {
                needsAnother = await activityTokenSync.run(
                    isCurrent: { [weak self] in self?.tokenSync.nextReport != nil },
                    pass: { [weak self] _ in await self?.syncActivityToken() }
                )
            }
            activityTokenSync.settleScheduled()
        }
    }

    private func syncActivityToken() async {
        await Self.withBackgroundTask(name: "Push relay Live Activity token sync") {
            for attempt in 0..<Self.tokenSyncMaxAttempts {
                guard let report = tokenSync.nextReport, let client = makeClient() else { return }
                do {
                    try await client.setLiveActivityToken(report.payload)
                    tokenSync.markAcknowledged(report)
                    return
                } catch {
                    AppLog.notifications.warning("[PushRelay] Live Activity token update failed: \(error)")
                    guard attempt + 1 < Self.tokenSyncMaxAttempts else { return }
                    try? await Task.sleep(for: Self.tokenSyncRetryDelay * (attempt + 1))
                    guard !Task.isCancelled else { return }
                }
            }
        }
    }
}

// MARK: - Unlinking

extension PushRelayController {
    private func serialized<T: Sendable>(_ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = relayOperations
        let task = Task { @MainActor in
            await previous?.value
            return try await operation()
        }
        relayOperations = Task { _ = try? await task.value }
        return try await task.value
    }

    private func unlink(connectionId: UUID) async {
        guard state.link(for: connectionId) != nil else { return }
        state.queueUnlink(connectionId: connectionId)
        state.save(to: defaults)
        if !state.isRelayDriven {
            trackedActivity = nil
            tokenSync.reset()
            activityTokenSync.cancel()
            AgentLiveActivityController.shared.setRelayDriven(false)
        }
        if let connection = sessions[connectionId]?.connection, connection.connectionState == .connected {
            _ = try? await connection.request("push.revokeLink", params: [:], timeout: ConnectionManager.defaultRequestTimeout)
        }
        await retryPendingUnlinks()
    }

    private func retryPendingUnlinks() async {
        try? await serialized { [self] in
            for link in state.pendingUnlinks {
                await sendUnlink(link)
            }
        }
    }

    private func sendUnlink(_ link: RelayLink) async {
        guard state.pendingUnlinks.contains(link),
              let client = try? makeClient(baseURL: link.relayURL)
        else { return }
        do {
            try await client.unlink(daemonId: link.daemonId)
        } catch RelayClientError.status(Self.relayNotFoundStatus, _) {
        } catch {
            AppLog.notifications.warning("[PushRelay] Unlink will retry: \(error)")
            return
        }
        state.unlinkConfirmed(daemonId: link.daemonId)
        state.save(to: defaults)
    }
}
#endif
