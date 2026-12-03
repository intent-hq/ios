import Foundation
@testable import Intent
import UIKit

extension SyncedBackendRegistry {
    func listLiveBackends(now: Date = Date()) -> SyncedBackendRegistryList {
        switch listBackends(now: now) {
        case .unavailable(let reason):
            return .unavailable(reason)
        case .available(let records):
            return .available(records.filter { !$0.deleted })
        }
    }
}

extension NotificationManager {
    static func shouldSuppressIdleAlert(idleAgentId: String, agents: [AgentSession]) -> Bool {
        shouldSuppressIdleAlert(idleAgentId: idleAgentId, agentList: .sessions(agents))
    }

    func presentIdleAlert(agentId: String, workspaceId: String, agentName: String) {
        guard let connectionId = activeConnectionId() else { return }
        presentIdleAlert(
            agentId: agentId,
            workspaceId: workspaceId,
            agentName: agentName,
            connectionId: connectionId,
            sourceBackendID: nil
        )
    }
}

extension CreateWorkspaceView {
    static func buildCreateWorkspaceParams(
        githubUrl: String,
        baseRef: String,
        idempotencyKey: String,
        initialAgent: InitialAgentInput
    ) -> [String: Any] {
        buildCreateWorkspaceParams(
            source: .github(url: githubUrl, baseRef: baseRef),
            idempotencyKey: idempotencyKey,
            initialAgent: initialAgent
        )
    }
}

extension ConversationViewModel {
    var sendRecoveryAttempts: [ConversationSendAttempt] {
        store.sendAttempts.filter { $0.status.needsRecovery }
    }

    var totalMessageCount: Int { store.totalMessageCount }

    func addImage(_ image: UIImage) { attachmentPipeline.addImage(image) }

    func clearPendingFiles() { attachmentPipeline.clearPendingFiles() }
}

extension ConversationAttachmentPipeline {
    func addImage(_ image: UIImage) { pendingImages.append(image) }
}

extension ConversationStore {
    var isTruncated: Bool {
        get { liveTranscript.isTruncated }
        set { liveTranscript.isTruncated = newValue }
    }

    var totalMessageCount: Int {
        get { liveTranscript.totalMessageCount }
        set { liveTranscript.totalMessageCount = newValue }
    }

    @discardableResult
    func subscribeToStreaming(agentId: String, workspaceId: String) -> Int? {
        guard !Task.isCancelled else { return nil }
        return bindStreaming(agentId: agentId, workspaceId: workspaceId)
    }

    func isBlockHydrated(messageId: String, blockId: String) -> Bool {
        liveTranscript.isBlockHydrated(messageId: messageId, blockId: blockId)
    }
}

extension ConversationLiveTranscript {
    func isBlockHydrated(messageId: String, blockId: String) -> Bool {
        hydratedBlocks[Self.hydratedBlockKey(messageId: messageId, blockId: blockId)] != nil
    }
}

nonisolated extension SubscriptionPush {
    enum Payload {
        case collectionSnapshot([[String: Any]])
        case conversationSnapshot(rows: [[String: Any]], metadata: [String: Any])
        case delta(DeltaPayload)
    }

    var payload: Payload {
        if let delta { return .delta(delta) }
        let rows = snapshot ?? []
        if let snapshotMeta {
            return .conversationSnapshot(rows: rows, metadata: snapshotMeta)
        }
        return .collectionSnapshot(rows)
    }
}
