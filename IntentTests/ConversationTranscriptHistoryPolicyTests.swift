import Foundation
@testable import Intent
import Testing

struct ConversationTranscriptHistoryPolicyTests {
    @Test(arguments: [false, true])
    func prependPreservesViewportInsteadOfFollowingOrRearming(hasInitiallyScrolled: Bool) {
        let old = ["assistant", "user"]
        let prepended = ["earlier"] + old
        #expect(ConversationTranscriptScrollPolicy.messageCountChangeDecision(
            from: old.count,
            to: prepended.count,
            hasInitiallyScrolled: hasInitiallyScrolled,
            isPrepend: ConversationTranscriptScrollPolicy.isHistoryPrepend(from: old, to: prepended)
        ) == .preserveViewport)
    }

    @Test(arguments: [["assistant", "user", "reply"], ["earlier", "assistant", "user", "reply"], ["replacement", "user"]])
    func liveTailChangesAreNotHistoryPrepends(newIDs: [String]) {
        #expect(!ConversationTranscriptScrollPolicy.isHistoryPrepend(from: ["assistant", "user"], to: newIDs))
    }

    struct EagerTailCase: Sendable {
        let pinned: String?
        let count: Int
        let expected: Int
    }

    @Test(arguments: [
        EagerTailCase(pinned: nil, count: 20, expected: 12),
        EagerTailCase(pinned: "m8", count: 22, expected: 14),
        EagerTailCase(pinned: "m8", count: 60, expected: 12),
        EagerTailCase(pinned: "m15", count: 20, expected: 12),
        EagerTailCase(pinned: "gone", count: 22, expected: 12)
    ])
    func eagerTailKeepsItsPinnedFirstRowWithinTheMaximum(_ tail: EagerTailCase) {
        let ids = (0..<tail.count).map { "m\($0)" }
        #expect(ConversationTranscriptScrollPolicy.eagerTailCount(
            messageIDs: ids, pinnedFirstID: tail.pinned, limit: 12, maximum: 48
        ) == tail.expected)
    }

    @Test func firstSnapshotRemainsAnEntryScroll() {
        let messages = ["first"]
        #expect(ConversationTranscriptScrollPolicy.messageCountChangeDecision(
            from: 0,
            to: messages.count,
            hasInitiallyScrolled: false,
            isPrepend: ConversationTranscriptScrollPolicy.isHistoryPrepend(from: [], to: messages)
        ) == .runEntryScroll)
    }

    @Test func historyWaitsForUserEntryAndDoesNotAutomaticallyRetry() {
        #expect(shouldLoad())
        #expect(!shouldLoad(isNearTop: false))
        #expect(!shouldLoad(hasInitiallyScrolled: false))
        #expect(!shouldLoad(hasUserScrolled: false))
        #expect(!shouldLoad(isFollowing: true))
        #expect(!shouldLoad(hasOlderMessages: false))
        #expect(!shouldLoad(isLoading: true))
        #expect(!shouldLoad(hasError: true))
    }

    @Test(arguments: [CGFloat(400), 800])
    func historyPrefetchScalesWithViewportAndIncludesTheTopInset(height: CGFloat) {
        let topInset: CGFloat = 64
        #expect(ConversationTranscriptScrollPolicy.isNearHistoryTop(contentOffsetY: height * 2, topInset: topInset, viewportHeight: height))
        #expect(ConversationTranscriptScrollPolicy.isNearHistoryTop(contentOffsetY: height * 3 - topInset, topInset: topInset, viewportHeight: height))
        #expect(!ConversationTranscriptScrollPolicy.isNearHistoryTop(contentOffsetY: height * 3 - topInset + 1, topInset: topInset, viewportHeight: height))
        #expect(ConversationTranscriptScrollPolicy.isNearHistoryTop(contentOffsetY: -topInset - 1, topInset: topInset, viewportHeight: height))
    }

    @Test func unavailableHistoryGeometryDoesNotPrefetch() {
        #expect(!ConversationTranscriptScrollPolicy.isNearHistoryTop(contentOffsetY: 0, topInset: 0, viewportHeight: 0))
        #expect(!ConversationTranscriptScrollPolicy.isNearHistoryTop(contentOffsetY: 0, topInset: 0, viewportHeight: .infinity))
        #expect(!ConversationTranscriptScrollPolicy.isNearHistoryTop(contentOffsetY: .nan, topInset: 0, viewportHeight: 600))
        #expect(!ConversationTranscriptScrollPolicy.isNearHistoryTop(contentOffsetY: 0, topInset: .nan, viewportHeight: 600))
    }

    @Test(arguments: [
        ["type": "hook_wake", "hookId": "hook-1", "hookName": "Wait for CI"],
        ["type": "script_monitor_wake", "source": "system"],
        ["type": "pr_monitor_wake", "repo": "intent-hq/ios"],
        ["type": "event_notification"],
        ["type": "agent_message", "fromAgentId": "agent-2"],
        ["type": "chief_message", "fromAgentId": "agent-3"],
        ["fromAgentId": "agent-2"],
        ["source": "system"]
    ])
    func automatedUserRowsDoNotClaimTheViewportWhenAppended(metadata: [String: String]) {
        let fields = metadata.mapValues { AnyCodable($0) }
        #expect(!appendClaimsViewport(last: userMessage(metadata: fields)))
        #expect(!appendClaimsViewport(last: userMessage(blockMetadata: fields)))
    }

    @Test func messagesFromThePersonClaimTheViewportWhenAppended() {
        #expect(appendClaimsViewport(last: userMessage()))
        #expect(appendClaimsViewport(last: userMessage(metadata: ["userAppMessageId": AnyCodable("uam-1")])))
        #expect(appendClaimsViewport(last: userMessage(metadata: [
            "type": AnyCodable("question_answers"),
            "answeredQuestionsMessageId": AnyCodable("qm-1")
        ])))
    }

    @Test func onlyANewTailRowFromThePersonClaimsTheViewport() {
        let old = ["assistant", "user"]
        #expect(!appendClaimsViewport(last: ConversationMessage(id: "reply", role: .assistant), from: old, to: old + ["reply"]))
        #expect(!appendClaimsViewport(last: userMessage(), from: old, to: ["earlier"] + old))
        #expect(!appendClaimsViewport(last: userMessage(), from: old, to: ["assistant", "sent"]))
        #expect(!appendClaimsViewport(last: userMessage(), from: old, to: ["assistant"]))
        #expect(!appendClaimsViewport(last: nil, from: old, to: old + ["sent"]))
    }

    private func appendClaimsViewport(
        last: ConversationMessage?,
        from oldIDs: [String] = ["assistant"],
        to newIDs: [String] = ["assistant", "sent"]
    ) -> Bool {
        ConversationTranscriptScrollPolicy.appendClaimsViewport(from: oldIDs, to: newIDs, last: last)
    }

    private func userMessage(
        metadata: [String: AnyCodable] = [:],
        blockMetadata: [String: AnyCodable] = [:]
    ) -> ConversationMessage {
        ConversationMessage(
            id: "sent",
            role: .user,
            contentBlocks: [ContentBlock(type: .text, text: "Run it again", messageMetadata: blockMetadata)],
            metadata: metadata
        )
    }

    private func shouldLoad(
        isNearTop: Bool = true,
        hasInitiallyScrolled: Bool = true,
        hasUserScrolled: Bool = true,
        isFollowing: Bool = false,
        hasOlderMessages: Bool = true,
        isLoading: Bool = false,
        hasError: Bool = false
    ) -> Bool {
        ConversationTranscriptScrollPolicy.shouldLoadOlderMessages(
            isNearTop: isNearTop,
            hasInitiallyScrolled: hasInitiallyScrolled,
            hasUserScrolled: hasUserScrolled,
            isFollowing: isFollowing,
            canRequestPage: hasOlderMessages && !isLoading && !hasError
        )
    }
}
