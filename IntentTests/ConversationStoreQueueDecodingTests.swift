import Foundation
@testable import Intent
import Testing

extension ConversationStoreIntegrationTests {
    // MARK: - Queue snapshot decoding (ios#252)

    @Test func fetchQueueKeepsValidSiblingsWhenOneElementIsMalformed() async {
        let fake = FakeConnectionManager()
        let store = ConversationStore(connectionManager: fake)
        fake.responseMap["agent.getQueue"] = [
            "queue": [
                ["id": "q-1", "content": "first", "queuedAt": "2025-01-01T00:00:00Z", "position": 0],
                ["id": "q-broken", "queuedAt": "2025-01-01T00:00:01Z", "position": 1],
                ["id": "q-3", "content": "third", "queuedAt": "2025-01-01T00:00:02Z", "position": 2]
            ]
        ]

        await store.fetchQueue(agentId: "agent-1")

        #expect(store.queuedMessages.map(\.id) == ["q-1", "q-3"])
        #expect(store.queuedMessages.map(\.position) == [0, 2])
        #expect(store.queuedMessages.map(\.content) == ["first", "third"])
    }

    @Test func fetchQueueDropsNonObjectElementsButKeepsSiblings() async {
        let fake = FakeConnectionManager()
        let store = ConversationStore(connectionManager: fake)
        fake.responseMap["agent.getQueue"] = [
            "queue": [
                ["id": "q-1", "content": "first", "queuedAt": "2025-01-01T00:00:00Z", "position": 0],
                "not-an-object",
                NSNull(),
                ["id": "q-4", "content": "fourth", "queuedAt": "2025-01-01T00:00:03Z", "position": 3]
            ] as [Any]
        ]

        await store.fetchQueue(agentId: "agent-1")

        #expect(store.queuedMessages.map(\.id) == ["q-1", "q-4"])
    }

    @Test func fetchQueueEmptyArrayClearsQueue() async {
        let fake = FakeConnectionManager()
        let store = ConversationStore(connectionManager: fake)
        store.queuedMessages = [
            QueuedMessage(id: "q-stale", content: "stale", queuedAt: "2025-01-01T00:00:00Z", position: 0)
        ]
        fake.responseMap["agent.getQueue"] = ["queue": [] as [Any]]

        await store.fetchQueue(agentId: "agent-1")

        #expect(store.queuedMessages.isEmpty)
    }

    @Test func fetchQueueMalformedEnvelopePreservesPreviousQueue() async {
        let fake = FakeConnectionManager()
        let store = ConversationStore(connectionManager: fake)
        let previous = [
            QueuedMessage(id: "q-1", content: "first", queuedAt: "2025-01-01T00:00:00Z", position: 0),
            QueuedMessage(id: "q-2", content: "second", queuedAt: "2025-01-01T00:00:01Z", position: 1)
        ]

        store.queuedMessages = previous
        fake.responseMap["agent.getQueue"] = ["queue": "not-an-array"]
        await store.fetchQueue(agentId: "agent-1")
        #expect(store.queuedMessages.map(\.id) == ["q-1", "q-2"])

        store.queuedMessages = previous
        fake.responseMap["agent.getQueue"] = ["unexpected": 1]
        await store.fetchQueue(agentId: "agent-1")
        #expect(store.queuedMessages.map(\.id) == ["q-1", "q-2"])

        store.queuedMessages = previous
        fake.responseMap["agent.getQueue"] = "not-an-object"
        await store.fetchQueue(agentId: "agent-1")
        #expect(store.queuedMessages.map(\.id) == ["q-1", "q-2"])
    }

    @Test func queueUpdatedEventKeepsValidSiblingsWhenOneElementIsMalformed() async {
        let fake = FakeConnectionManager()
        fake.stubChatSnapshot()
        fake.responseMap["agent.getQueue"] = ["queue": [] as [Any]]
        let store = ConversationStore(connectionManager: fake)
        await store.subscribeLiveChat(agentId: "a", workspaceId: "w")
        fake.requestLog.removeAll()

        store.handleStreamEvent("events.event", params: [
            "event": [
                "type": "agent:queue:updated",
                "data": [
                    "agentId": "a",
                    "queue": [
                        ["id": "q-1", "content": "first", "queuedAt": "2025-01-01T00:00:00Z", "position": 0],
                        ["id": "q-broken", "content": 42, "queuedAt": "2025-01-01T00:00:01Z", "position": 1],
                        ["id": "q-3", "content": "third", "queuedAt": "2025-01-01T00:00:02Z", "position": 2]
                    ] as [[String: Any]]
                ] as [String: Any]
            ] as [String: Any]
        ])

        #expect(store.queuedMessages.map(\.id) == ["q-1", "q-3"])
        #expect(!fake.didCallMethod("agent.getQueue"))
    }

    @Test func queueUpdatedEventEmptyArrayClearsQueue() async {
        let fake = FakeConnectionManager()
        fake.stubChatSnapshot()
        fake.responseMap["agent.getQueue"] = ["queue": [] as [Any]]
        let store = ConversationStore(connectionManager: fake)
        await store.subscribeLiveChat(agentId: "a", workspaceId: "w")
        store.queuedMessages = [
            QueuedMessage(id: "q-1", content: "first", queuedAt: "2025-01-01T00:00:00Z", position: 0)
        ]
        fake.requestLog.removeAll()

        store.handleStreamEvent("events.event", params: [
            "event": [
                "type": "agent:queue:updated",
                "data": ["agentId": "a", "queue": [] as [Any]] as [String: Any]
            ] as [String: Any]
        ])

        #expect(store.queuedMessages.isEmpty)
        #expect(!fake.didCallMethod("agent.getQueue"))
    }
}
