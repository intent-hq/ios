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

    var condensedController: CondensedTimelineController {
        liveTranscript.condensed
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
