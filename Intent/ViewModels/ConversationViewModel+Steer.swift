import Foundation

extension ConversationViewModel {
    var supportsAgentSteer: Bool { connection.capabilities.supportsAgentSteer }

    var canSteerAgent: Bool {
        AgentSteerPolicy.canSteer(
            serverSupportsSteer: supportsAgentSteer,
            agentSteerSupport: store.steerSupport,
            isStreaming: store.isStreaming
        )
    }

    func steerQueuedMessage(messageId: String) async {
        do {
            try await store.sendQueuedMessageNow(
                agentId: agentId,
                messageId: messageId,
                workspaceId: workspaceId,
                mode: .steer
            )
        } catch {
            AppLog.conversation.error("[ConversationViewModel] Steer queued message failed: \(error)")
        }
    }
}
