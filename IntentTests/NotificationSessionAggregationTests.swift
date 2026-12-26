import Foundation
@testable import Intent
import Testing
import UIKit
import UserNotifications

// MARK: - Cross-session aggregation

@Suite("NotificationManager cross-session aggregation", .serialized)
@MainActor
final class NotificationSessionAggregationTests {
    private static let activeConnectionId = UUID(uuid: (
        0x22, 0x22, 0x22, 0x22, 0x22, 0x22, 0x22, 0x22,
        0x22, 0x22, 0x22, 0x22, 0x22, 0x22, 0x22, 0x22
    ))

    private let persistence: PersistenceManager
    private let suiteName: String

    init() throws {
        _ = TestKeychainStorage.installed
        suiteName = "NotificationManagerSessionAggregationTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        persistence = PersistenceManager(
            defaults: defaults,
            keychainStorage: InMemoryKeychainStorage()
        )
    }

    deinit {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }

    func makeManager(
        defaultConnection: FakeConnectionManager,
        state: UIApplication.State = .active,
        windowEmitsFeedbackSound: Bool = false,
        feedback: @escaping () -> Void = {}
    ) -> (NotificationManager, NotificationManagerFakeCenter) {
        let center = NotificationManagerFakeCenter()
        let service = LocalNotificationService(center: center, playForegroundSound: {}, outputVolume: { 1 })
        let manager = NotificationManager(
            localNotificationService: service,
            applicationState: { state },
            activeConnectionId: { Self.activeConnectionId },
            presentFeedback: feedback,
            windowEmitsFeedbackSound: windowEmitsFeedbackSound,
            connection: defaultConnection,
            workspaceStore: WorkspaceStore(forTesting: true),
            registerEvents: false
        )
        return (manager, center)
    }

    func makeSession(
        backendID: BackendID?,
        connection: SessionFakeConnectionManager,
        attentionCueCenter: WorkspaceAttentionCueCenter =
            WorkspaceAttentionCueCenter {}
    ) -> BackendSession {
        let workspaceStore = WorkspaceStore(forTesting: true)
        let fileLoader = WorkspaceFileImageLoader(connection: connection)
        return BackendSession(
            backendID: backendID,
            connection: connection,
            workspaceStore: workspaceStore,
            coordinatorFactory: { [persistence] claim in
                AppCoordinator(
                    workspaceStore: workspaceStore,
                    connection: connection,
                    persistence: persistence,
                    claimScreenRestoration: claim
                )
            },
            githubRepoStore: GitHubRepoStore(connectionManager: connection),
            creationOptionsStore: CreationOptionsStore(connectionManager: connection),
            prMonitorsStore: WorkspacePrMonitorsStore(connectionManager: connection),
            attachmentUploadService: AttachmentUploadService(connection: connection),
            workspaceFileImageLoader: fileLoader,
            attachmentImageLoader: AttachmentImageLoader(
                connection: connection,
                fileLoader: fileLoader
            ),
            attentionCueCenter: attentionCueCenter
        )
    }

    func idleEventParams(agentId: String, workspaceId: String) -> [String: Any] {
        [
            "event": [
                "type": "agent:idle",
                "workspaceId": workspaceId,
                "data": ["agentId": agentId, "agentName": "Pinned Agent"]
            ] as [String: Any]
        ]
    }

    func waitFor(
        _ description: String,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ condition: () -> Bool
    ) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try #require(
            condition(),
            "Timed out waiting for \(description) after 200 polls at 10 ms intervals",
            sourceLocation: sourceLocation
        )
    }

    func drainMainQueue() async {
        for _ in 0..<20 { await Task.yield() }
    }

    // MARK: - Observer lifecycle

    @Test func attachRegistersOneHandlerAndDetachRemovesIt() {
        let (manager, _) = makeManager(defaultConnection: FakeConnectionManager())
        let backendID = BackendID(UUID())
        let connection = SessionFakeConnectionManager()
        let session = makeSession(backendID: backendID, connection: connection)
        let sessionHandlerCount = connection.eventHandlerCount

        manager.attachSessionObserver(for: session)
        manager.attachSessionObserver(for: session)
        #expect(
            connection.eventHandlerCount == sessionHandlerCount + 1,
            "Repeat attaches for the same backend must not stack handlers"
        )

        manager.detachSessionObserver(for: backendID)
        #expect(connection.eventHandlerCount == sessionHandlerCount)
        manager.detachSessionObserver(for: backendID)
        #expect(connection.eventHandlerCount == sessionHandlerCount)
    }

    @Test func attachingPairingSessionIsNoOp() {
        let (manager, _) = makeManager(defaultConnection: FakeConnectionManager())
        let connection = SessionFakeConnectionManager()
        let session = makeSession(backendID: nil, connection: connection)
        let sessionHandlerCount = connection.eventHandlerCount

        manager.attachSessionObserver(for: session)

        #expect(
            connection.eventHandlerCount == sessionHandlerCount,
            "A transient pairing session has no backend to observe"
        )
    }

    // MARK: - Backend-session alerts

    @Test func idleEventPresentsToastTaggedWithSourceBackend() async throws {
        let defaultFake = FakeConnectionManager()
        let (manager, center) = makeManager(defaultConnection: defaultFake, state: .active)
        let backendID = BackendID(UUID())
        let connection = SessionFakeConnectionManager()
        connection.responseMap["agent.list"] = ["agents": [topLevelAgentRow()]]
        let session = makeSession(backendID: backendID, connection: connection)
        manager.attachSessionObserver(for: session)

        connection.deliverEvent(
            method: "event",
            params: idleEventParams(agentId: "agent-p", workspaceId: "ws-p")
        )
        try await waitFor("idle toast from the source backend") { manager.currentToast != nil }

        #expect(manager.currentToast?.agentId == "agent-p")
        #expect(manager.currentToast?.sourceBackendID == backendID)
        #expect(
            connection.didCallMethod("agent.list"),
            "The suppression read must go through the source session's connection"
        )
        #expect(!defaultFake.didCallMethod("agent.list"))
        #expect(center.requests.map(\.identifier) == [
            "agent-idle-\(backendID.connectionID.uuidString)-agent-p"
        ])
    }

    @Test func idleEventInBackgroundPostsNotificationScopedToBackend() async throws {
        let (manager, center) = makeManager(
            defaultConnection: FakeConnectionManager(),
            state: .background
        )
        let backendID = BackendID(UUID())
        let connection = SessionFakeConnectionManager()
        connection.responseMap["agent.list"] = ["agents": [topLevelAgentRow()]]
        let session = makeSession(backendID: backendID, connection: connection)
        manager.attachSessionObserver(for: session)

        connection.deliverEvent(
            method: "event",
            params: idleEventParams(agentId: "agent-p", workspaceId: "ws-p")
        )
        try await waitFor("background idle notification") { !center.requests.isEmpty }

        #expect(center.requests.map(\.identifier) == [
            "agent-idle-\(backendID.connectionID.uuidString)-agent-p"
        ])
        #expect(manager.currentToast == nil)
    }

    @Test func sessionOnLastUsedBackendStillAlerts() async throws {
        let (manager, _) = makeManager(defaultConnection: FakeConnectionManager())
        let backendID = BackendID(Self.activeConnectionId)
        let connection = SessionFakeConnectionManager()
        connection.responseMap["agent.list"] = ["agents": [topLevelAgentRow()]]
        let session = makeSession(backendID: backendID, connection: connection)
        manager.attachSessionObserver(for: session)

        connection.deliverEvent(
            method: "event",
            params: idleEventParams(agentId: "agent-p", workspaceId: "ws-p")
        )
        try await waitFor("idle toast from the last-used backend") { manager.currentToast != nil }

        #expect(
            connection.didCallMethod("agent.list"),
            "Every backend session is observed directly (v2: no default handler dedup)"
        )
        #expect(manager.currentToast?.sourceBackendID == backendID)
    }

    @Test func detachedSessionNoLongerAlerts() async {
        let (manager, center) = makeManager(defaultConnection: FakeConnectionManager())
        let backendID = BackendID(UUID())
        let connection = SessionFakeConnectionManager()
        connection.responseMap["agent.list"] = ["agents": [topLevelAgentRow()]]
        let session = makeSession(backendID: backendID, connection: connection)
        manager.attachSessionObserver(for: session)
        manager.detachSessionObserver(for: backendID)

        connection.deliverEvent(
            method: "event",
            params: idleEventParams(agentId: "agent-p", workspaceId: "ws-p")
        )
        await drainMainQueue()

        #expect(manager.currentToast == nil)
        #expect(center.requests.isEmpty)
    }

    // MARK: - Alert-chime / attention-cue dedup (visionOS double chime)

    private func makeCueWorkspace(id: String, attention: String? = nil) -> Workspace {
        Workspace(
            id: id,
            title: "Test",
            branch: nil,
            baseRef: nil,
            status: nil,
            activity: nil,
            displayStatus: nil,
            attention: attention,
            lastActivity: nil,
            updatedAt: nil,
            repositoryOwner: nil,
            repositoryName: nil,
            prStatus: nil,
            prNumber: nil,
            diffSummaryTotalFiles: nil,
            taskStatsTotal: nil,
            taskStatsCompleted: nil,
            taskStatsInProgress: nil,
            agentSummaryCount: nil
        )
    }

    @Test func idleAlertChimeThenAttentionFlipYieldsOneAudibleTrigger() async throws {
        let (manager, _) = makeManager(
            defaultConnection: FakeConnectionManager(),
            windowEmitsFeedbackSound: true
        )
        let backendID = BackendID(UUID())
        let connection = SessionFakeConnectionManager()
        connection.responseMap["agent.list"] = ["agents": [topLevelAgentRow()]]
        let cueCenter = WorkspaceAttentionCueCenter(
            playSound: {},
            windowEmitsCueSound: true
        )
        let session = makeSession(
            backendID: backendID,
            connection: connection,
            attentionCueCenter: cueCenter
        )
        manager.attachSessionObserver(for: session)
        cueCenter.observe(workspaces: [makeCueWorkspace(id: "ws-p")])

        connection.deliverEvent(
            method: "event",
            params: idleEventParams(agentId: "agent-p", workspaceId: "ws-p")
        )
        try await waitFor("first idle-alert audible feedback") { manager.windowFeedbackEvent != nil }
        let feedbackEvent = try #require(
            manager.windowFeedbackEvent,
            "The first alert must request a chime before duplicate suppression is tested"
        )
        #expect(feedbackEvent.sourceBackendID == backendID)

        cueCenter.observe(workspaces: [makeCueWorkspace(id: "ws-p", attention: "unread")])
        #expect(
            cueCenter.windowCueEvent == nil,
            "The alert chime already sounded for ws-p — no second chime"
        )
    }

    @Test func attentionCueThenIdleAlertYieldsOneAudibleTrigger() async throws {
        let (manager, _) = makeManager(
            defaultConnection: FakeConnectionManager(),
            windowEmitsFeedbackSound: true
        )
        let backendID = BackendID(UUID())
        let connection = SessionFakeConnectionManager()
        connection.responseMap["agent.list"] = ["agents": [topLevelAgentRow()]]
        let cueCenter = WorkspaceAttentionCueCenter(
            playSound: {},
            windowEmitsCueSound: true
        )
        let session = makeSession(
            backendID: backendID,
            connection: connection,
            attentionCueCenter: cueCenter
        )
        manager.attachSessionObserver(for: session)
        cueCenter.observe(workspaces: [makeCueWorkspace(id: "ws-p")])
        cueCenter.observe(workspaces: [makeCueWorkspace(id: "ws-p", attention: "unread")])
        #expect(cueCenter.windowCueEvent != nil)

        connection.deliverEvent(
            method: "event",
            params: idleEventParams(agentId: "agent-p", workspaceId: "ws-p")
        )
        try await waitFor("idle toast after the attention cue") { manager.currentToast != nil }

        #expect(
            manager.windowFeedbackEvent == nil,
            "The attention cue already sounded for ws-p — no alert chime"
        )
        #expect(
            manager.currentToast != nil,
            "Dedup silences the sound only; the toast still shows"
        )
    }
}

// MARK: - Top-level & muted gating for completions, questions, blockers, and discussions

extension NotificationSessionAggregationTests {
    func topLevelAgentRow(
        id: String = "agent-p",
        name: String = "Pinned Agent",
        muted: Bool = false,
        parentAgentId: String? = nil,
        isBackground: Bool = false,
        pendingQuestionsMessageId: String? = nil,
        dismissedQuestionsMessageId: String? = nil,
        attentionRequestKind: String? = nil,
        attentionRequestReason: String? = nil
    ) -> [String: Any] {
        var metadata: [String: Any] = ["isBackground": isBackground]
        if let pendingQuestionsMessageId { metadata["pendingQuestionsMessageId"] = pendingQuestionsMessageId }
        if let dismissedQuestionsMessageId { metadata["dismissedQuestionsMessageId"] = dismissedQuestionsMessageId }
        if let attentionRequestKind { metadata["attentionRequestKind"] = attentionRequestKind }
        if let attentionRequestReason { metadata["attentionRequestReason"] = attentionRequestReason }
        var row: [String: Any] = [
            "id": id,
            "name": name,
            "status": "idle",
            "notificationsMuted": muted,
            "metadata": metadata
        ]
        if let parentAgentId { row["parentAgentId"] = parentAgentId }
        return row
    }

    func attentionEventParams(
        agentId: String,
        workspaceId: String,
        kind: String,
        reason: String = "Need input",
        parentAgentId: String? = nil,
        notificationsMuted: Bool = false
    ) -> [String: Any] {
        var data: [String: Any] = [
            "agentId": agentId,
            "agentName": "Pinned Agent",
            "kind": kind,
            "reason": reason
        ]
        if let parentAgentId { data["parentAgentId"] = parentAgentId }
        if notificationsMuted { data["notificationsMuted"] = true }
        return [
            "event": [
                "type": "agent:attention-requested",
                "workspaceId": workspaceId,
                "data": data
            ] as [String: Any]
        ]
    }

    func questionEventParams(
        agentId: String,
        workspaceId: String,
        messageId: String,
        dismissedMessageId: String? = nil
    ) -> [String: Any] {
        var data: [String: Any] = [
            "agentId": agentId,
            "pendingQuestionsMessageId": messageId
        ]
        if let dismissedMessageId { data["dismissedQuestionsMessageId"] = dismissedMessageId }
        return [
            "event": [
                "type": "agent:updated",
                "workspaceId": workspaceId,
                "data": data
            ] as [String: Any]
        ]
    }

    @Test(arguments: ["blocker", "discussion"])
    func topLevelAttentionRequestAlertsAndSuppressesPairedIdle(kind: String) async throws {
        let (manager, center) = makeManager(defaultConnection: FakeConnectionManager(), state: .active)
        let backendID = BackendID(UUID())
        let connection = SessionFakeConnectionManager()
        let row = topLevelAgentRow(attentionRequestKind: kind, attentionRequestReason: "Build broke")
        connection.responseMap["agent.get"] = ["agent": row]
        connection.responseMap["agent.list"] = ["agents": [row]]
        let session = makeSession(backendID: backendID, connection: connection)
        manager.attachSessionObserver(for: session)

        connection.deliverEvent(
            method: "event",
            params: attentionEventParams(agentId: "agent-p", workspaceId: "ws-p", kind: kind, reason: "Build broke")
        )
        connection.deliverEvent(
            method: "event",
            params: idleEventParams(agentId: "agent-p", workspaceId: "ws-p")
        )
        try await waitFor("attention toast") { manager.currentToast != nil }
        await drainMainQueue()

        let expectedKind: AgentNotificationKind = kind == "blocker" ? .blocker : .discussion
        #expect(manager.currentToast?.kind == expectedKind)
        #expect(center.requests.count == 1)
        #expect(center.requests.first?.content.userInfo["kind"] as? String == expectedKind.rawValue)
    }

    @Test func mutedOrSubAgentAttentionRequestDoesNotAlert() async {
        let (manager, center) = makeManager(defaultConnection: FakeConnectionManager(), state: .active)
        let backendID = BackendID(UUID())
        let connection = SessionFakeConnectionManager()
        connection.responseMap["agent.get"] = ["agent": topLevelAgentRow(muted: true, attentionRequestKind: "blocker")]
        let session = makeSession(backendID: backendID, connection: connection)
        manager.attachSessionObserver(for: session)

        connection.deliverEvent(
            method: "event",
            params: attentionEventParams(agentId: "child", workspaceId: "ws-p", kind: "blocker", parentAgentId: "parent")
        )
        connection.deliverEvent(
            method: "event",
            params: attentionEventParams(agentId: "muted", workspaceId: "ws-p", kind: "discussion", notificationsMuted: true)
        )
        connection.deliverEvent(
            method: "event",
            params: attentionEventParams(agentId: "agent-p", workspaceId: "ws-p", kind: "blocker")
        )
        await drainMainQueue()

        #expect(manager.currentToast == nil)
        #expect(center.requests.isEmpty)
    }

    @Test func clearedOrReplacedAttentionRequestDoesNotAlert() async {
        let (manager, center) = makeManager(defaultConnection: FakeConnectionManager(), state: .active)
        let backendID = BackendID(UUID())
        let connection = SessionFakeConnectionManager()
        let session = makeSession(backendID: backendID, connection: connection)
        manager.attachSessionObserver(for: session)

        connection.responseMap["agent.get"] = ["agent": topLevelAgentRow()]
        connection.deliverEvent(
            method: "event",
            params: attentionEventParams(agentId: "agent-p", workspaceId: "ws-p", kind: "blocker", reason: "Build broke")
        )
        await drainMainQueue()

        connection.responseMap["agent.get"] = [
            "agent": topLevelAgentRow(attentionRequestKind: "discussion", attentionRequestReason: "Build broke")
        ]
        connection.deliverEvent(
            method: "event",
            params: attentionEventParams(agentId: "agent-p", workspaceId: "ws-p", kind: "blocker", reason: "Build broke")
        )
        await drainMainQueue()

        connection.responseMap["agent.get"] = [
            "agent": topLevelAgentRow(attentionRequestKind: "blocker", attentionRequestReason: "Different blocker")
        ]
        connection.deliverEvent(
            method: "event",
            params: attentionEventParams(agentId: "agent-p", workspaceId: "ws-p", kind: "blocker", reason: "Build broke")
        )
        await drainMainQueue()

        #expect(manager.currentToast == nil)
        #expect(center.requests.isEmpty)
    }

    @Test func topLevelQuestionAlertsAndSuppressesPairedIdle() async throws {
        let (manager, center) = makeManager(defaultConnection: FakeConnectionManager(), state: .active)
        let backendID = BackendID(UUID())
        let connection = SessionFakeConnectionManager()
        let row = topLevelAgentRow(pendingQuestionsMessageId: "msg-q1")
        connection.responseMap["agent.get"] = ["agent": row]
        connection.responseMap["agent.list"] = ["agents": [row]]
        let session = makeSession(backendID: backendID, connection: connection)
        manager.attachSessionObserver(for: session)

        connection.deliverEvent(
            method: "event",
            params: questionEventParams(agentId: "agent-p", workspaceId: "ws-p", messageId: "msg-q1")
        )
        connection.deliverEvent(
            method: "event",
            params: idleEventParams(agentId: "agent-p", workspaceId: "ws-p")
        )
        try await waitFor("question toast") { manager.currentToast != nil }
        await drainMainQueue()

        #expect(manager.currentToast?.kind == .question)
        #expect(center.requests.count == 1)
        #expect(center.requests.first?.content.userInfo["kind"] as? String == AgentNotificationKind.question.rawValue)
    }

    @Test func mutedSubAgentOrDismissedQuestionDoesNotAlert() async {
        let (manager, center) = makeManager(defaultConnection: FakeConnectionManager(), state: .active)
        let backendID = BackendID(UUID())
        let connection = SessionFakeConnectionManager()
        let session = makeSession(backendID: backendID, connection: connection)
        manager.attachSessionObserver(for: session)

        connection.deliverEvent(
            method: "event",
            params: questionEventParams(agentId: "agent-p", workspaceId: "ws-p", messageId: "msg-q1", dismissedMessageId: "msg-q1")
        )
        connection.responseMap["agent.get"] = ["agent": topLevelAgentRow(muted: true, pendingQuestionsMessageId: "msg-q2")]
        connection.deliverEvent(
            method: "event",
            params: questionEventParams(agentId: "agent-p", workspaceId: "ws-p", messageId: "msg-q2")
        )
        await drainMainQueue()

        connection.responseMap["agent.get"] = ["agent": topLevelAgentRow(parentAgentId: "parent", pendingQuestionsMessageId: "msg-q3")]
        connection.deliverEvent(
            method: "event",
            params: questionEventParams(agentId: "agent-p", workspaceId: "ws-p", messageId: "msg-q3")
        )
        await drainMainQueue()

        #expect(manager.currentToast == nil)
        #expect(center.requests.isEmpty)
    }

    @Test func foregroundRemoteNotificationSuppressesMutedSubAgentAndReviewRequired() async {
        let (manager, _) = makeManager(defaultConnection: FakeConnectionManager(), state: .active)
        let backendID = BackendID(UUID())
        let connection = SessionFakeConnectionManager()
        let session = makeSession(backendID: backendID, connection: connection)
        let boundary = session.agentSummaries.beginRead()
        session.agentSummaries.seed(
            [
                topLevelAgentRow(id: "muted-agent", muted: true),
                topLevelAgentRow(id: "child-agent", parentAgentId: "parent"),
                topLevelAgentRow(id: "top-agent")
            ],
            workspaceId: "ws-p",
            since: boundary
        )
        manager.attachSessionObserver(for: session)

        let payloads: [[AnyHashable: Any]] = [
            [
                "agentId": "muted-agent", "workspaceId": "ws-p", "agentName": "Muted",
                "connectionId": backendID.connectionID.uuidString, "kind": "done"
            ],
            [
                "agentId": "child-agent", "workspaceId": "ws-p", "agentName": "Child",
                "connectionId": backendID.connectionID.uuidString, "kind": "done"
            ],
            [
                "agentId": "top-agent", "workspaceId": "ws-p", "agentName": "Top",
                "connectionId": backendID.connectionID.uuidString, "kind": "review_required"
            ]
        ]

        for userInfo in payloads {
            let response = LocalNotificationService.response(
                actionIdentifier: UNNotificationDefaultActionIdentifier,
                userInfo: userInfo
            )
            let options = await withCheckedContinuation { continuation in
                manager.localNotificationService.deliverForegroundNotification(response) { options in
                    continuation.resume(returning: options)
                }
            }
            #expect(options.isEmpty)
        }
        #expect(manager.currentToast == nil)
    }

    @Test func foregroundRemoteNotificationRespectsLiveUnmuteAndBackgroundUpdates() async throws {
        let (manager, _) = makeManager(defaultConnection: FakeConnectionManager(), state: .active)
        let backendID = BackendID(UUID())
        let connection = SessionFakeConnectionManager()
        let session = makeSession(backendID: backendID, connection: connection)
        let staleWorkspace: [String: Any] = [
            "id": "ws-p",
            "title": "Workspace",
            "agentSummary": [
                "agents": [
                    [
                        "id": "agent-toggle", "name": "Agent", "status": "idle",
                        "isStreaming": false, "isResponding": false, "notificationsMuted": true
                    ]
                ]
            ]
        ]
        let workspace = try #require(WorkspaceStore.parseWorkspace(staleWorkspace))
        session.workspaceStore.workspaces = [workspace]
        let boundary = session.agentSummaries.beginRead()
        session.agentSummaries.seedWorkspaces([workspace], since: boundary)
        manager.attachSessionObserver(for: session)

        #expect(manager.isKnownSuppressedAgent(
            agentId: "agent-toggle",
            workspaceId: "ws-p",
            connectionId: backendID.connectionID
        ))

        session.agentSummaries.handleEvent([
            "event": [
                "type": "agent:updated",
                "workspaceId": "ws-p",
                "data": ["agentId": "agent-toggle", "notificationsMuted": false]
            ] as [String: Any]
        ])
        #expect(!manager.isKnownSuppressedAgent(
            agentId: "agent-toggle",
            workspaceId: "ws-p",
            connectionId: backendID.connectionID
        ))

        let userInfo: [AnyHashable: Any] = [
            "agentId": "agent-toggle", "workspaceId": "ws-p", "agentName": "Agent",
            "connectionId": backendID.connectionID.uuidString, "kind": "done"
        ]
        let response = LocalNotificationService.response(
            actionIdentifier: UNNotificationDefaultActionIdentifier,
            userInfo: userInfo
        )
        _ = await withCheckedContinuation { continuation in
            manager.localNotificationService.deliverForegroundNotification(response) { options in
                continuation.resume(returning: options)
            }
        }
        #expect(manager.currentToast?.agentId == "agent-toggle")

        manager.dismissToast()
        session.agentSummaries.handleEvent([
            "event": [
                "type": "agent:updated",
                "workspaceId": "ws-p",
                "data": ["agentId": "agent-toggle", "isBackground": true]
            ] as [String: Any]
        ])
        #expect(manager.isKnownSuppressedAgent(
            agentId: "agent-toggle",
            workspaceId: "ws-p",
            connectionId: backendID.connectionID
        ))
        let afterBackground = await withCheckedContinuation { continuation in
            manager.localNotificationService.deliverForegroundNotification(response) { options in
                continuation.resume(returning: options)
            }
        }
        #expect(afterBackground.isEmpty)
        #expect(manager.currentToast == nil)
    }
}
