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
        var ordered: [ConversationMessage] = []
        var seen: Set<String> = []
        for item in visibleCondensedItems {
            appendUniqueGalleryMessages(for: item, into: &ordered, seen: &seen)
        }
        return ordered
    }

    private func appendUniqueGalleryMessages(
        for item: CondensedTimelineItem,
        into ordered: inout [ConversationMessage],
        seen: inout Set<String>
    ) {
        switch item {
        case .request(let request):
            appendUniqueGalleryMessages([request.message], into: &ordered, seen: &seen)
        case .notice(let notice):
            appendUniqueGalleryMessages([notice.message], into: &ordered, seen: &seen)
        case .reply(let reply):
            appendExpandedRangeMessages(for: reply.omittedMessages, into: &ordered, seen: &seen)
            appendExpandedRangeMessages(for: reply.omittedActivity, into: &ordered, seen: &seen)
            appendUniqueGalleryMessages(reply.messages, into: &ordered, seen: &seen)
        case .updates(let updates):
            if condensedController.expandedGroupKeys.contains(updates.rangeKey),
               let headers = condensedController.groupHeadersByKey[updates.rangeKey]?.sections {
                for section in headers where condensedController.expandedRangeKeys.contains(section.rangeKey) {
                    appendUniqueGalleryMessages(
                        condensedController.groupMessagesByKey[section.rangeKey]?.messages ?? [],
                        into: &ordered,
                        seen: &seen
                    )
                }
            }
            if let live = updates.liveSection {
                appendUniqueGalleryMessages([live.message], into: &ordered, seen: &seen)
            }
        }
    }

    private func appendExpandedRangeMessages(
        for range: CondensedOmittedRange?,
        into ordered: inout [ConversationMessage],
        seen: inout Set<String>
    ) {
        guard let range, condensedController.expandedRangeKeys.contains(range.rangeKey) else { return }
        appendUniqueGalleryMessages(
            condensedController.groupMessagesByKey[range.rangeKey]?.messages ?? [],
            into: &ordered,
            seen: &seen
        )
    }

    private func appendUniqueGalleryMessages(
        _ incoming: [ConversationMessage],
        into ordered: inout [ConversationMessage],
        seen: inout Set<String>
    ) {
        for message in incoming where seen.insert(message.id).inserted {
            ordered.append(message)
        }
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
