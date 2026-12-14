import Foundation

extension ConversationStore {
    var supportsCondensedTimeline: Bool {
        liveTranscript.supportsCondensedTimeline
    }

    var isCondensedTimelineEnabled: Bool {
        liveTranscript.isCondensedTimelineEnabled
    }

    var usesCondensedTimeline: Bool {
        liveTranscript.usesCondensedTimeline
    }

    var condensedItems: [CondensedTimelineItem] {
        liveTranscript.condensedItems
    }

    var visibleCondensedItems: [CondensedTimelineItem] {
        liveTranscript.visibleCondensedItems
    }

    var isCondensedDetached: Bool {
        liveTranscript.isCondensedDetached
    }

    var dividerCandidateMessageIds: [String] {
        usesCondensedTimeline
            ? visibleCondensedItems.flatMap(\.dividerAnchorCandidateIds)
            : messages.map(\.id)
    }

    var galleryMessages: [ConversationMessage] {
        guard usesCondensedTimeline else { return messages }
        let expanded = condensedController.expandedRangeKeys.sorted().flatMap { key in
            condensedController.groupMessagesByKey[key]?.messages ?? []
        }
        return messages + expanded
    }

    var condensedController: CondensedTimelineController {
        liveTranscript.condensed
    }

    func returnToCondensedTail() async -> Bool {
        await liveTranscript.returnToCondensedTail(using: commands)
    }

    func setCondensedTimelineEnabled(_ enabled: Bool) async {
        await liveTranscript.setCondensedTimelineEnabled(enabled)
    }

    func toggleCondensedGroup(_ item: CondensedUpdatesItem) async {
        guard let agentId = liveTranscript.agentId ?? agentId else { return }
        await liveTranscript.condensed.toggleGroup(
            item,
            agentId: agentId,
            workspaceId: liveTranscript.workspaceId ?? workspaceId,
            commands: commands
        )
    }

    func retryCondensedGroupHeaders(_ item: CondensedUpdatesItem) async {
        guard let agentId = liveTranscript.agentId ?? agentId else { return }
        await liveTranscript.condensed.retryGroupHeaders(
            item,
            agentId: agentId,
            workspaceId: liveTranscript.workspaceId ?? workspaceId,
            commands: commands
        )
    }

    func loadMoreCondensedGroupHeaders(_ item: CondensedUpdatesItem) async {
        guard let agentId = liveTranscript.agentId ?? agentId else { return }
        await liveTranscript.condensed.loadMoreGroupHeaders(
            item,
            agentId: agentId,
            workspaceId: liveTranscript.workspaceId ?? workspaceId,
            commands: commands
        )
    }

    func toggleCondensedRange(startSeq: Int, endSeq: Int) async {
        guard let agentId = liveTranscript.agentId ?? agentId else { return }
        await liveTranscript.condensed.toggleRangeMessages(
            startSeq: startSeq,
            endSeq: endSeq,
            agentId: agentId,
            workspaceId: liveTranscript.workspaceId ?? workspaceId,
            commands: commands
        )
        liveTranscript.remergeHydratedBlocks()
    }

    func retryCondensedRange(startSeq: Int, endSeq: Int) async {
        guard let agentId = liveTranscript.agentId ?? agentId else { return }
        await liveTranscript.condensed.retryRangeMessages(
            startSeq: startSeq,
            endSeq: endSeq,
            agentId: agentId,
            workspaceId: liveTranscript.workspaceId ?? workspaceId,
            commands: commands
        )
        liveTranscript.remergeHydratedBlocks()
    }

    func loadMoreCondensedRange(startSeq: Int, endSeq: Int) async {
        guard let agentId = liveTranscript.agentId ?? agentId else { return }
        await liveTranscript.condensed.loadMoreRangeMessages(
            startSeq: startSeq,
            endSeq: endSeq,
            agentId: agentId,
            workspaceId: liveTranscript.workspaceId ?? workspaceId,
            commands: commands
        )
        liveTranscript.remergeHydratedBlocks()
    }
}
