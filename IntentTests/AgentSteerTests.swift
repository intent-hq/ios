import Foundation
@testable import Intent
import Testing

@MainActor
struct AgentSteerTests {
    private struct Harness {
        let viewModel: ConversationViewModel
        let fake: FakeConnectionManager
        let defaults: UserDefaults
    }

    private static let steerCapabilities = ConnectionCapabilities(hello: [
        "server": ["protocolVersion": ProtocolFixtures.currentProtocolVersion, "capabilities": ["agentSteer": 1]]
    ])

    private static func steerUnsupportedError() -> NSError {
        NSError(
            domain: "WebSocket",
            code: -32_602,
            userInfo: [
                NSLocalizedDescriptionKey: "agent does not support steering",
                NSError.intentErrorDataCodeKey: "steer-unsupported"
            ]
        )
    }

    private func makeViewModel(supported: Bool = true) async -> Harness {
        let fake = FakeConnectionManager()
        if supported { fake.capabilities = Self.steerCapabilities }
        fake.stubChatSnapshot()
        let suiteName = "AgentSteerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        let viewModel = ConversationViewModel(
            agentId: "test-agent",
            workspaceId: "test-ws",
            agentName: "Test",
            connection: fake,
            uploadService: AttachmentUploadService(connection: fake),
            optionsStore: CreationOptionsStore(connectionManager: fake),
            persistence: PersistenceManager(defaults: defaults, keychainStorage: EphemeralKeychainStorage())
        )
        viewModel.steerDefaults = defaults
        await viewModel.store.subscribeLiveChat(agentId: "test-agent", workspaceId: "test-ws")
        return Harness(viewModel: viewModel, fake: fake, defaults: defaults)
    }

    private func agentUpdated(_ data: [String: Any]) -> [String: Any] {
        ["event": ["type": "agent:updated", "workspaceId": "test-ws", "data": data] as [String: Any]]
    }

    @Test func capabilityRequiresExactVersionOne() {
        func capabilities(_ value: Any?) -> ConnectionCapabilities {
            var advertised: [String: Any] = [:]
            if let value { advertised["agentSteer"] = value }
            return ConnectionCapabilities(hello: ["server": ["protocolVersion": ProtocolFixtures.currentProtocolVersion, "capabilities": advertised]])
        }
        #expect(capabilities(1).supportsAgentSteer)
        #expect(!capabilities(nil).supportsAgentSteer)
        #expect(!capabilities(0).supportsAgentSteer)
        #expect(!capabilities(2).supportsAgentSteer)
        #expect(!capabilities(true).supportsAgentSteer)
        #expect(!ConnectionCapabilities.unknown.supportsAgentSteer)
    }

    @Test func agentSessionParsesSteerableAndPreservesItAcrossPreview() {
        let steerable = AgentSession.parseAgent(["id": "a", "name": "A", "steerable": true])
        let absent = AgentSession.parseAgent(["id": "a", "name": "A"])
        #expect(steerable?.steerable == true)
        #expect(absent?.steerable == false)
        #expect(steerable?.applyingPreview(lastAgentResponse: "hi", digest: nil).steerable == true)
    }

    @Test func steerPreferenceDefaultsToOnAndPersistsOverride() {
        let suiteName = "AgentSteerPreferenceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        #expect(SteerByDefaultPreference.isEnabled(in: defaults))
        defaults.set(false, forKey: SteerByDefaultPreference.key)
        #expect(!SteerByDefaultPreference.isEnabled(in: defaults))
        defaults.set(true, forKey: SteerByDefaultPreference.key)
        #expect(SteerByDefaultPreference.isEnabled(in: defaults))
    }

    @Test func agentGetAndAgentUpdatedTrackSteerableWithoutStaleOverwrite() async throws {
        let harness = await makeViewModel()
        let store = harness.viewModel.store
        let fake = harness.fake
        #expect(!AgentDetailStore.requiresReconciliation(["agentId": "test-agent", "steerable": true]))

        fake.responseMap["agent.get"] = [
            "agent": ["id": "test-agent", "name": "Test", "workspaceId": "test-ws", "steerable": true]
        ]
        await store.fetchAgentStreamingState(agentId: "test-agent")
        #expect(store.steerSupport == .supported)

        store.handleStreamEvent("events.event", params: agentUpdated(["agentId": "test-agent", "steerable": false]))
        #expect(store.steerSupport == .unsupported)

        fake.pendingMethods.insert("agent.get")
        let refresh = Task { await store.fetchAgentStreamingState(agentId: "test-agent") }
        try await fake.waitForPendingRequests("agent.get")
        store.handleStreamEvent("events.event", params: agentUpdated(["agentId": "test-agent", "steerable": true]))
        fake.resolvePending(
            "agent.get",
            with: ["agent": ["id": "test-agent", "name": "Test", "workspaceId": "test-ws", "steerable": false]] as [String: Any]
        )
        await refresh.value
        #expect(store.steerSupport == .supported)
    }

    @Test func sendMessageSteersByDefaultWhenRunningAndSteerable() async throws {
        let harness = await makeViewModel()
        let viewModel = harness.viewModel
        let fake = harness.fake
        let defaults = harness.defaults
        fake.responseMap["agent.sendMessage"] = ["success": true, "queued": false, "messageId": "m1"]
        viewModel.store.isStreaming = true
        viewModel.store.steerSupport = .supported
        #expect(viewModel.canSteerAgent)

        await viewModel.sendMessage("steer this")
        let firstParams = try #require(fake.paramsForMethod("agent.sendMessage").last)
        #expect(firstParams["priority"] as? String == "steer")

        await viewModel.sendMessage("queue explicitly", priority: .normal)
        let queueOverrideParams = try #require(fake.paramsForMethod("agent.sendMessage").last)
        #expect(queueOverrideParams["priority"] == nil)

        defaults.set(false, forKey: SteerByDefaultPreference.key)
        await viewModel.sendMessage("queue with setting off")
        let settingOffParams = try #require(fake.paramsForMethod("agent.sendMessage").last)
        #expect(settingOffParams["priority"] == nil)

        await viewModel.sendMessage("steer explicitly", priority: .steer)
        let steerOverrideParams = try #require(fake.paramsForMethod("agent.sendMessage").last)
        #expect(steerOverrideParams["priority"] as? String == "steer")

        defaults.set(true, forKey: SteerByDefaultPreference.key)
        viewModel.store.isStreaming = false
        await viewModel.sendMessage("idle send")
        let idleParams = try #require(fake.paramsForMethod("agent.sendMessage").last)
        #expect(idleParams["priority"] == nil)
    }

    @Test func refusedComposerSteerFallsBackOnceToNormalSend() async {
        let harness = await makeViewModel()
        let viewModel = harness.viewModel
        let fake = harness.fake
        viewModel.store.isStreaming = true
        viewModel.store.steerSupport = .supported
        fake.errorQueueMap["agent.sendMessage"] = [Self.steerUnsupportedError()]
        fake.responseMap["agent.sendMessage"] = [
            "success": true,
            "queued": true,
            "queuedMessage": ["id": "q1", "content": "follow up", "queuedAt": "now", "position": 0]
        ]

        await viewModel.sendMessage("follow up")
        let calls = fake.paramsForMethod("agent.sendMessage")
        #expect(calls.count == 2)
        #expect(calls[0]["priority"] as? String == "steer")
        #expect(calls[1]["priority"] == nil)
        #expect(calls[0]["messageId"] as? String == calls[1]["messageId"] as? String)
        #expect(viewModel.store.steerSupport == .unsupported)
    }

    @Test func queuedSteerSendsModeSteerAndFallsBackOnceToInterrupt() async {
        let harness = await makeViewModel()
        let viewModel = harness.viewModel
        let fake = harness.fake
        viewModel.store.isStreaming = true
        viewModel.store.steerSupport = .supported
        fake.errorQueueMap["agent.sendQueuedMessageNow"] = [Self.steerUnsupportedError()]
        fake.responseMap["agent.sendQueuedMessageNow"] = ["success": true, "queued": false, "messageId": "m2"]

        await viewModel.steerQueuedMessage(messageId: "q1")
        let calls = fake.paramsForMethod("agent.sendQueuedMessageNow")
        #expect(calls.count == 2)
        #expect(calls[0]["mode"] as? String == "steer")
        #expect(calls[1]["mode"] == nil)
        #expect(viewModel.store.steerSupport == .unsupported)
    }

    @Test func steerSplitDeltaKeepsRawAndCondensedTranscriptStreaming() {
        let fake = FakeConnectionManager()
        let transcript = ConversationLiveTranscript(connectionManager: fake)
        transcript.setTestChannel(subscriptionId: "sub-1")
        let snapshotRow: [String: Any] = [
            "id": "a1",
            "role": "assistant",
            "isStreaming": true,
            "contentBlocks": [["id": "a1:0", "type": "text", "text": "Working"]]
        ]
        let snapshotPush = SubscriptionPush(
            subscriptionId: "sub-1",
            seq: 0,
            conversationSnapshot: [snapshotRow],
            metadata: ["turnInFlight": true]
        )
        transcript.handlePush(snapshotPush)
        #expect(transcript.isStreaming)

        let steeredUserEntity: [String: Any] = [
            "agentId": "test-agent",
            "messageId": "u-steer",
            "role": "user",
            "streamingComplete": true,
            "metadata": ["delivery": "steer"],
            "block": ["id": "u-steer:0", "type": "text", "text": "Change direction"]
        ]
        let closedAssistantEntity: [String: Any] = [
            "agentId": "test-agent",
            "messageId": "a1",
            "role": "assistant",
            "streamingComplete": true,
            "block": ["id": "a1:0", "type": "text", "text": "Working"]
        ]
        let steerSplitDelta = SubscriptionPush(
            subscriptionId: "sub-1",
            kind: .delta,
            seq: 1,
            snapshot: nil,
            delta: SubscriptionPush.DeltaPayload(
                added: [steeredUserEntity],
                updated: [closedAssistantEntity],
                removedIds: []
            )
        )
        transcript.handlePush(steerSplitDelta)
        #expect(transcript.isStreaming)

        var condensedState = CondensedTimelineReconciler.State()
        let entities = SubscriptionPush.ChatBlockEntity.decodeAll(
            (steerSplitDelta.delta?.added ?? []) + (steerSplitDelta.delta?.updated ?? [])
        )
        let outcome = CondensedTimelineReconciler.applyLiveBlocks(
            entities,
            removedIds: [],
            incrementalDeltas: false,
            to: &condensedState,
            fallbackTimestamp: "2026-12-24T00:00:00Z"
        )
        #expect(outcome.sawSteer)
    }
}
