import Foundation
@testable import Intent
import Testing

private enum CondensedAuditFixtures {
    static func requestItem(id: String, seq: Int) -> CondensedTimelineItem {
        .request(CondensedRequestItem(
            id: id,
            startSeq: seq,
            endSeq: seq,
            message: ConversationMessage(
                id: "msg-\(id)",
                role: .user,
                contentBlocks: [ContentBlock(id: "blk-\(id)", type: .text, text: "Prompt")],
                timestamp: "2026-12-12T00:00:00Z"
            ),
            fromAgent: false
        ))
    }

    static func replyItem(
        id: String,
        seq: Int,
        text: String = "Reply",
        streaming: Bool = false
    ) -> CondensedTimelineItem {
        .reply(CondensedReplyItem(
            id: id,
            startSeq: seq,
            endSeq: seq,
            inputMessageId: nil,
            inputSeq: nil,
            messages: [
                ConversationMessage(
                    id: "msg-\(id)",
                    role: .assistant,
                    contentBlocks: [ContentBlock(id: "blk-1", type: .text, text: text)],
                    timestamp: "2026-12-12T00:00:00Z",
                    streamingState: streaming ? .streaming : .complete
                )
            ],
            isStreaming: streaming,
            surfacedFrom: nil,
            surfacedReason: nil,
            surfacedTrigger: nil,
            workSummary: nil,
            omittedActivity: nil,
            omittedMessages: nil
        ))
    }

    static func updatesItem(
        id: String = "updates-10-15",
        startSeq: Int = 10,
        endSeq: Int = 15,
        visibleCount: Int = 2,
        single: CondensedUpdateHeader? = nil
    ) -> CondensedUpdatesItem {
        CondensedUpdatesItem(
            id: id,
            startSeq: startSeq,
            endSeq: endSeq,
            totalSectionCount: max(1, visibleCount),
            visibleUpdateCount: visibleCount,
            failureCount: 0,
            recentSenders: [CondensedSenderSummary(kind: "agent", label: "Worker", agentId: "a-2", count: visibleCount)],
            otherSenderCount: 0,
            firstTimestamp: "2026-12-12T00:00:05Z",
            lastTimestamp: "2026-12-12T00:00:06Z",
            pendingInputMessageId: nil,
            surfacedSectionIds: [],
            surfacedTruncated: false,
            singleSection: single,
            liveSection: nil,
            chunked: false
        )
    }

    static func sectionHeader(
        id: String = "sec-10",
        inputMessageId: String = "m-10",
        startSeq: Int = 10,
        endSeq: Int = 12
    ) -> CondensedUpdateHeader {
        CondensedUpdateHeader(
            id: id,
            inputMessageId: inputMessageId,
            startSeq: startSeq,
            endSeq: endSeq,
            kind: "agent",
            sender: CondensedSender(kind: "agent", label: "Worker", agentId: "a-2"),
            preview: "Done",
            timestamp: "2026-12-12T00:00:05Z",
            hasFailure: false,
            hasReply: true,
            replySurfaced: false,
            isBookkeeping: false,
            messageCount: 2
        )
    }

    static func imageMessage(id: String, blockId: String, attachmentId: String) -> ConversationMessage {
        ConversationMessage(
            id: id,
            role: .assistant,
            contentBlocks: [ContentBlock(id: blockId, type: .image, attachmentId: attachmentId)],
            timestamp: "2026-12-12T00:00:10Z"
        )
    }
}

struct CondensedTimelineAuditReconcilerTests {
    @Test func tailDeltaDropsSyntheticLiveItemsAndAdoptsCursor() {
        var state = CondensedTimelineReconciler.State()
        state.items = [
            .request(CondensedRequestItem(
                id: "live-u1",
                startSeq: 0,
                endSeq: 0,
                message: ConversationMessage(
                    id: "u1",
                    role: .user,
                    contentBlocks: [ContentBlock(id: "b1", type: .text, text: "Hello")],
                    timestamp: "2026-12-12T00:00:00Z"
                ),
                fromAgent: false
            ))
        ]
        let delta = CondensedTimelineDelta(
            replaceFromSeq: 5,
            items: [CondensedAuditFixtures.requestItem(id: "req-5", seq: 5)],
            hasOlder: true,
            nextToken: "tok-before-5",
            totalMessages: 6,
            turnInFlight: false
        )
        #expect(CondensedTimelineReconciler.applyTimelineDelta(delta, to: &state))
        #expect(state.items.map(\.id) == ["req-5"])
        #expect(state.hasOlder)
        #expect(state.nextToken == "tok-before-5")
    }

    @Test func appendLiveEntityPreservesStreamingWhenEarlierMessageStillStreams() throws {
        var state = CondensedTimelineReconciler.State()
        state.items = [CondensedAuditFixtures.replyItem(id: "rep-1", seq: 1, text: "Working", streaming: true)]
        let entityDict: [String: Any] = [
            "messageId": "msg-rep-2",
            "role": "assistant",
            "streamingComplete": true,
            "block": ["id": "blk-2", "type": "text", "text": "Side note"]
        ]
        let entity = try #require(SubscriptionPush.ChatBlockEntity(entity: entityDict))
        _ = CondensedTimelineReconciler.applyLiveBlocks(
            [entity],
            removedIds: [],
            incrementalDeltas: true,
            to: &state,
            fallbackTimestamp: "2026-12-12T00:00:00Z"
        )
        guard case .reply(let reply) = state.items.first else {
            Issue.record("Expected reply item")
            return
        }
        #expect(reply.messages.count == 2)
        #expect(reply.isStreaming)
    }

    @Test func detachedWindowPreservesItemsOnReconnectAndAppliesTailPage() {
        var state = CondensedTimelineReconciler.State(
            items: [
                CondensedAuditFixtures.requestItem(id: "req-10", seq: 10),
                CondensedAuditFixtures.replyItem(id: "rep-11", seq: 11)
            ],
            hasOlder: true,
            nextToken: "tok-before-10",
            prevToken: "tok-after-11",
            totalMessages: 12,
            discardEpoch: 1
        )
        let reconnectSnapshot = CondensedTimelineSnapshot(
            items: [CondensedAuditFixtures.replyItem(id: "rep-99", seq: 99)],
            totalMessages: 100,
            hasOlder: true,
            nextToken: "tok-before-99",
            resumed: false,
            replaceFromSeq: nil,
            isResponding: false,
            turnInFlight: false,
            deltaEncoding: "incremental",
            truncated: true
        )
        CondensedTimelineReconciler.applySnapshot(reconnectSnapshot, to: &state)
        #expect(state.items.map(\.id) == ["req-10", "rep-11"])
        #expect(state.prevToken == "tok-after-11")
        #expect(state.totalMessages == 100)

        let tailPage = CondensedTimelinePage(
            items: [CondensedAuditFixtures.replyItem(id: "rep-99", seq: 99)],
            totalMessages: 100,
            hasOlder: true,
            nextToken: "tok-before-99",
            prevToken: nil,
            turnInFlight: false,
            seekTarget: nil
        )
        CondensedTimelineReconciler.applyTailPage(tailPage, to: &state)
        #expect(state.items.map(\.id) == ["rep-99"])
        #expect(state.prevToken == nil)
    }

    @Test func detachedWindowScrollPolicyGuardsFollow() {
        #expect(ConversationTranscriptScrollPolicy.scrolledAwayTransition(
            current: false,
            geometryAway: false,
            isInteracting: false,
            isEndRealized: true,
            isDetached: true
        ))
        #expect(!ConversationTranscriptScrollPolicy.shouldFollowToBottom(
            hasInitiallyScrolled: true,
            userIsScrolledAway: false,
            isDetached: true
        ))
    }

    @Test func bookkeepingUpdatesAreHiddenFromTranscript() {
        let bookkeeping = CondensedTimelineItem.updates(
            CondensedAuditFixtures.updatesItem(id: "upd-hidden", startSeq: 5, endSeq: 6, visibleCount: 0)
        )
        #expect(!bookkeeping.isVisibleInTranscript)
        let visible = CondensedTimelineItem.updates(
            CondensedAuditFixtures.updatesItem(id: "upd-vis", startSeq: 5, endSeq: 6, visibleCount: 1)
        )
        #expect(visible.isVisibleInTranscript)
    }

    @Test func dividerCandidatesIncludeSingleUpdatesAndKeepFailureOrder() {
        let header = CondensedAuditFixtures.sectionHeader(id: "sec-5", inputMessageId: "m-5", startSeq: 5, endSeq: 6)
        let updateItem = CondensedTimelineItem.updates(
            CondensedAuditFixtures.updatesItem(id: "upd-5", startSeq: 5, endSeq: 6, visibleCount: 1, single: header)
        )
        let notice = CondensedTimelineItem.notice(CondensedNoticeItem(
            id: "notice-7",
            startSeq: 7,
            endSeq: 8,
            noticeKind: "turn-failure",
            message: ConversationMessage(
                id: "m-8",
                role: .error,
                contentBlocks: [],
                timestamp: "2026-12-12T00:00:08Z",
                error: "Timeout"
            ),
            failureRun: CondensedFailureRun(
                recordedFailureCount: 2,
                foldedEchoCount: 0,
                latestReason: "Timeout",
                latestTimestamp: "2026-12-12T00:00:08Z",
                records: [
                    CondensedFailureRecord(
                        messageId: "m-7",
                        seq: 7,
                        reason: "Timeout",
                        timestamp: "2026-12-12T00:00:07Z",
                        echoMessageId: nil
                    )
                ],
                recordsTruncated: false
            )
        ))
        let candidates = [updateItem, notice, CondensedAuditFixtures.replyItem(id: "rep-9", seq: 9)]
            .flatMap(\.dividerAnchorCandidateIds)
        #expect(NewMessagesDivider.resolveAnchor(messageIds: candidates, lastSeenMessageId: "m-5") == "m-5")
        #expect(NewMessagesDivider.resolveAnchor(messageIds: candidates, lastSeenMessageId: "m-7") == "m-7")
        #expect(notice.dividerAnchorCandidateIds == ["m-7", "m-8"])
        #expect(NewMessagesDivider.resolveAnchor(
            messageIds: [updateItem, notice].flatMap(\.dividerAnchorCandidateIds),
            lastSeenMessageId: "m-8"
        ) == nil)
    }

    @Test func multiMessageReplyTurnFoldHonorsWorkSummaryAndTrailingBlank() {
        let toolMsg = ConversationMessage(
            id: "m-tool",
            role: .assistant,
            contentBlocks: [ContentBlock(id: "t1", type: .toolUse, name: "Read", toolUseId: "tc-1")],
            timestamp: "2026-12-12T00:00:01Z"
        )
        let finalMsg = ConversationMessage(
            id: "m-final",
            role: .assistant,
            contentBlocks: [ContentBlock(id: "txt", type: .text, text: "All done.")],
            timestamp: "2026-12-12T00:00:12Z"
        )
        let blankMsg = ConversationMessage(
            id: "m-blank",
            role: .assistant,
            contentBlocks: [ContentBlock(id: "blank", type: .text, text: "   ")],
            timestamp: "2026-12-12T00:00:13Z"
        )
        let reply = CondensedReplyItem(
            id: "rep-1",
            startSeq: 1,
            endSeq: 3,
            inputMessageId: nil,
            inputSeq: nil,
            messages: [toolMsg, finalMsg, blankMsg],
            isStreaming: false,
            surfacedFrom: nil,
            surfacedReason: nil,
            surfacedTrigger: nil,
            workSummary: CondensedWorkSummary(durationMs: 11_000, toolCount: 1, thinkingCount: 0, messageCount: 3),
            omittedActivity: nil,
            omittedMessages: nil
        )
        let fold = TurnFold.deriveCondensedReply(reply)
        #expect(fold?.hidden == Set([0]))
        #expect(fold?.duration == 11)
    }
}

struct CondensedTimelineAuditBehaviorTests {
    @Test @MainActor func rangeCacheInvalidationDoesNotStrandOlderInFlightGroupLoad() async throws {
        let connection = FakeConnectionManager()
        let commands = ConversationCommands(connectionManager: connection)
        let controller = CondensedTimelineController()
        let updates = CondensedAuditFixtures.updatesItem()
        connection.pendingMethods.insert("agent.getCondensedGroup")

        let loadTask = Task {
            await controller.toggleGroup(updates, agentId: "agent-1", workspaceId: "ws-1", commands: commands)
        }
        try await connection.waitForPendingRequests("agent.getCondensedGroup")
        controller.invalidateCaches(fromSeq: 20)
        connection.resolvePending("agent.getCondensedGroup", with: [
            "agentId": "agent-1",
            "startSeq": 10,
            "endSeq": 15,
            "totalSections": 2,
            "sections": [
                [
                    "id": "sec-10",
                    "inputMessageId": "m-10",
                    "startSeq": 10,
                    "endSeq": 12,
                    "kind": "agent",
                    "sender": ["kind": "agent", "label": "Worker", "agentId": "a-2"],
                    "preview": "Finished checks",
                    "timestamp": "2026-12-12T00:00:00Z",
                    "hasFailure": false,
                    "hasReply": true,
                    "replySurfaced": false,
                    "isBookkeeping": false,
                    "messageCount": 3
                ]
            ]
        ])
        await loadTask.value

        #expect(controller.groupHeadersByKey[updates.rangeKey]?.status == .idle)
        #expect(controller.groupHeadersByKey[updates.rangeKey]?.sections.count == 1)
    }

    @Test @MainActor func cancelledInitialGroupLoadCollapsesExpansion() async throws {
        let connection = FakeConnectionManager()
        let commands = ConversationCommands(connectionManager: connection)
        let controller = CondensedTimelineController()
        let updates = CondensedAuditFixtures.updatesItem()
        connection.pendingMethods.insert("agent.getCondensedGroup")

        let loadTask = Task {
            await controller.toggleGroup(updates, agentId: "agent-1", workspaceId: "ws-1", commands: commands)
        }
        try await connection.waitForPendingRequests("agent.getCondensedGroup")
        loadTask.cancel()
        await loadTask.value

        #expect(!controller.expandedGroupKeys.contains(updates.rangeKey))
        #expect(controller.groupHeadersByKey[updates.rangeKey] == nil)
    }

    @Test @MainActor func detachedSubscribeOmitsSinceSeqAndIgnoresLiveDelta() async {
        let connection = FakeConnectionManager()
        connection.capabilities = ConnectionCapabilities(
            protocolVersion: ProtocolFixtures.currentProtocolVersion,
            scriptMonitorsVersion: nil,
            scriptActiveListsVersion: nil,
            condensedTimelineVersion: 1
        )
        connection.responseMap["chat.subscribe"] = ["subscriptionId": "sub-detached"]
        let transcript = ConversationLiveTranscript(connectionManager: connection)
        transcript.agentId = "agent-1"
        transcript.workspaceId = "ws-1"
        transcript.condensed.activeTimelineMode = .condensed
        transcript.condensed.state.items = [.updates(CondensedAuditFixtures.updatesItem())]
        transcript.condensed.state.prevToken = "tok-after-15"

        await transcript.subscribe(agentId: "agent-1", workspaceId: "ws-1")
        let params = connection.paramsForMethod("chat.subscribe").last
        #expect(params?["sinceSeq"] == nil)
        #expect(transcript.condensed.state.prevToken == "tok-after-15")

        var replaced = false
        transcript.onTranscriptReplaced = { replaced = true }
        let addedEntity: [String: Any] = [
            "messageId": "m-live",
            "role": "assistant",
            "streamingComplete": false,
            "block": ["id": "b-live", "type": "text", "text": "Streaming"]
        ]
        let livePayload = SubscriptionPush.DeltaPayload(added: [addedEntity], updated: [], removedIds: [])
        transcript.applyCondensedLiveDelta(livePayload)
        #expect(!replaced)
        #expect(transcript.condensed.state.items.count == 1)
    }

    @Test @MainActor func galleryMessagesFollowsVisibleExpandedCondensedOrder() {
        let connection = FakeConnectionManager()
        let store = ConversationStore(connectionManager: connection)
        let updates = CondensedAuditFixtures.updatesItem()
        let section = CondensedAuditFixtures.sectionHeader()
        let reply = CondensedReplyItem(
            id: "rep-20",
            startSeq: 20,
            endSeq: 20,
            inputMessageId: nil,
            inputSeq: nil,
            messages: [CondensedAuditFixtures.imageMessage(id: "m-reply-img", blockId: "img-2", attachmentId: "att-2")],
            isStreaming: false,
            surfacedFrom: nil,
            surfacedReason: nil,
            surfacedTrigger: nil,
            workSummary: nil,
            omittedActivity: nil,
            omittedMessages: nil
        )
        store.liveTranscript.condensed.activeTimelineMode = .condensed
        store.liveTranscript.condensed.state.items = [.updates(updates), .reply(reply)]
        store.liveTranscript.syncCondensedProjection()
        store.liveTranscript.condensed.expandedGroupKeys.insert(updates.rangeKey)
        store.liveTranscript.condensed.groupHeadersByKey[updates.rangeKey] = CondensedTimelineController.GroupHeadersState(
            sections: [section],
            totalSections: 1,
            nextToken: nil,
            status: .idle
        )
        store.liveTranscript.condensed.expandedRangeKeys.insert(section.rangeKey)
        store.liveTranscript.condensed.groupMessagesByKey[section.rangeKey] = CondensedTimelineController.GroupMessagesState(
            messages: [CondensedAuditFixtures.imageMessage(id: "m-group-img", blockId: "img-1", attachmentId: "att-1")],
            nextToken: nil,
            status: .idle
        )
        let expandedGallery = ConversationImageGallery(store: store, workspaceId: "ws-1")
        #expect(expandedGallery.items.map(\.id) == ["img-1", "img-2"])

        store.liveTranscript.condensed.expandedGroupKeys.remove(updates.rangeKey)
        let collapsedGallery = ConversationImageGallery(store: store, workspaceId: "ws-1")
        #expect(collapsedGallery.items.map(\.id) == ["img-2"])
    }

    @Test @MainActor func returnToCondensedTailCoalescesConcurrentCalls() async throws {
        let connection = FakeConnectionManager()
        let commands = ConversationCommands(connectionManager: connection)
        let transcript = ConversationLiveTranscript(connectionManager: connection)
        transcript.agentId = "agent-1"
        transcript.workspaceId = "ws-1"
        transcript.condensed.activeTimelineMode = .condensed
        transcript.condensed.state.items = [CondensedAuditFixtures.requestItem(id: "req-10", seq: 10)]
        transcript.condensed.state.prevToken = "tok-after-10"
        connection.pendingMethods.insert("agent.getCondensedTimeline")

        async let first = transcript.returnToCondensedTail(using: commands)
        async let second = transcript.returnToCondensedTail(using: commands)
        try await connection.waitForPendingRequests("agent.getCondensedTimeline")
        connection.resolvePending("agent.getCondensedTimeline", with: [
            "items": [
                [
                    "kind": "reply",
                    "id": "rep-99",
                    "startSeq": 99,
                    "endSeq": 99,
                    "isStreaming": false,
                    "messages": [
                        [
                            "id": "msg-rep-99",
                            "role": "assistant",
                            "timestamp": "2026-12-12T00:01:00Z",
                            "contentBlocks": [["id": "blk-99", "type": "text", "text": "Latest"]]
                        ]
                    ]
                ]
            ],
            "totalMessages": 100,
            "hasOlder": true,
            "nextToken": "tok-before-99",
            "turnInFlight": false
        ])
        let results = await [first, second]
        #expect(results == [true, true])
        #expect(connection.paramsForMethod("agent.getCondensedTimeline").count == 1)
        #expect(transcript.condensed.state.prevToken == nil)
        #expect(transcript.condensed.state.items.map(\.id) == ["rep-99"])
    }

    @Test @MainActor func disclosureChildStatesIsolateSiblingMessages() {
        let store = TranscriptDisclosureStore()
        let itemState = store.state(for: "rep-1")
        let first = itemState.child(for: "m-1")
        let second = itemState.child(for: "m-2")
        first.values[.turnFold] = true
        #expect(first.values[.turnFold] == true)
        #expect(second.values[.turnFold] == nil)
        store.retainMessages(withIDs: Set(["other"]))
        #expect(store.state(for: "rep-1").child(for: "m-1").values[.turnFold] == nil)
    }
}
