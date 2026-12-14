import CryptoKit
import Foundation
@testable import Intent
import Testing

struct CondensedTimelineTests {
    private static let casesPath = "condensed-timeline/v1/cases.json"
    private static let lockPath = "condensed-timeline.lock.json"
    private static let expectedFixtureCaseCount = 16

    private func fixtureData(_ path: String) throws -> Data {
        try Data(contentsOf: TestSourceInputs.url(for: "IntentTests/Fixtures").appendingPathComponent(path))
    }

    @Test func copyMatchesItsLock() throws {
        let lock = try #require(JSONSerialization.jsonObject(with: fixtureData(Self.lockPath)) as? [String: Any])
        #expect(lock["sourceRepository"] as? String == "intent-hq/intent")
        #expect(lock["sourcePath"] as? String == "docs/protocol/fixtures/condensed-timeline/v1")
        let digest = SHA256.hash(data: try fixtureData(Self.casesPath)).map { String(format: "%02x", $0) }.joined()
        #expect(lock["casesSha256"] as? String == digest)
    }

    @Test func allContractFixtureCasesLoadAndValidateExpectedItems() throws {
        let doc = try #require(JSONSerialization.jsonObject(with: fixtureData(Self.casesPath)) as? [String: Any])
        #expect(doc["fixtureFormatVersion"] as? Int == 1)
        let rows = try #require(doc["cases"] as? [[String: Any]])
        #expect(rows.count == Self.expectedFixtureCaseCount)
        let ids = Set(rows.compactMap { $0["id"] as? String })
        #expect(ids.contains("oversized-authored-reply-omits-prefix"))
        #expect(ids.contains("oversized-timeline-delta-resets-tail-window"))
        #expect(ids.contains("partial-initial-page-fitting-delta-reconciles-cursor"))
        for row in rows {
            let expect = try #require(row["expect"] as? [String: Any])
            let expectedItems = try #require(expect["items"] as? [[String: Any]])
            #expect(!expectedItems.isEmpty)
            for item in expectedItems {
                let kind = try #require(item["kind"] as? String)
                #expect(["request", "reply", "updates", "notice"].contains(kind))
                #expect(CondensedTimelineParser.int(item["startSeq"]) != nil)
                #expect(CondensedTimelineParser.int(item["endSeq"]) != nil)
            }
        }
    }

    @Test func parserRejectsBooleansAndDecodesInProgressMessages() throws {
        #expect(CondensedTimelineParser.int(true) == nil)
        #expect(CondensedTimelineParser.int(false) == nil)
        #expect(CondensedTimelineParser.int(42) == 42)
        let raw: [String: Any] = [
            "id": "m-live",
            "role": "assistant",
            "timestamp": "2026-12-12T00:00:00Z",
            "inProgress": true,
            "contentBlocks": [["type": "text", "text": "Working"]]
        ]
        let decoded = try #require(ConversationMessage.parseMessage(raw))
        #expect(decoded.isStreaming)
    }

    @Test func condensedTimelineCapabilityRequiresExactVersionOne() {
        let supported: [String: Any] = [
            "server": [
                "protocolVersion": ProtocolFixtures.currentProtocolVersion,
                "capabilities": ["condensedTimeline": 1]
            ]
        ]
        #expect(ConnectionCapabilities(hello: supported).supportsCondensedTimeline)
        let invalid: [Any] = [0, 2, "1", true, false, 1.5, NSNull()]
        for value in invalid {
            let hello: [String: Any] = [
                "server": [
                    "protocolVersion": ProtocolFixtures.currentProtocolVersion,
                    "capabilities": ["condensedTimeline": value]
                ]
            ]
            #expect(!ConnectionCapabilities(hello: hello).supportsCondensedTimeline)
        }
        #expect(!ConnectionCapabilities.unknown.supportsCondensedTimeline)
    }

    @Test func subscriptionPushParsesCondensedSnapshot() throws {
        let snapshotParams: [String: Any] = [
            "subscriptionId": "sub-1",
            "kind": "snapshot",
            "seq": 0,
            "snapshot": [
                "timeline": "condensed",
                "classifierVersion": 1,
                "totalMessages": 4,
                "hasOlder": true,
                "nextToken": "tok-old",
                "turnInFlight": false,
                "deltaEncoding": "incremental",
                "items": [
                    [
                        "kind": "request",
                        "id": "req-1",
                        "startSeq": 1,
                        "endSeq": 1,
                        "fromAgent": false,
                        "message": [
                            "id": "m-1",
                            "role": "user",
                            "timestamp": "2026-12-12T00:00:00Z",
                            "contentBlocks": [["type": "text", "text": "Hello"]]
                        ]
                    ]
                ]
            ]
        ]
        let snapshotPush = try #require(SubscriptionPush.parse(method: "subscription.push", params: snapshotParams))
        #expect(snapshotPush.kind == .snapshot)
        let condensed = try #require(snapshotPush.condensedSnapshot)
        #expect(condensed.items.count == 1)
        #expect(condensed.hasOlder)
        #expect(condensed.nextToken == "tok-old")
    }

    @Test func subscriptionPushParsesTimelineDelta() throws {
        let deltaParams: [String: Any] = [
            "subscriptionId": "sub-1",
            "kind": "timeline_delta",
            "seq": 1,
            "timelineDelta": [
                "replaceFromSeq": 1,
                "hasOlder": true,
                "nextToken": "tok-reconciled",
                "totalMessages": 5,
                "turnInFlight": false,
                "items": [
                    [
                        "kind": "reply",
                        "id": "rep-2",
                        "startSeq": 2,
                        "endSeq": 2,
                        "messages": [
                            [
                                "id": "m-2",
                                "role": "assistant",
                                "timestamp": "2026-12-12T00:00:01Z",
                                "contentBlocks": [["type": "text", "text": "Done"]]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let deltaPush = try #require(SubscriptionPush.parse(method: "subscription.push", params: deltaParams))
        #expect(deltaPush.kind == .timelineDelta)
        let parsedDelta = try #require(deltaPush.timelineDelta)
        #expect(parsedDelta.replaceFromSeq == 1)
        #expect(parsedDelta.nextToken == "tok-reconciled")
        #expect(parsedDelta.items.count == 1)
    }

    @Test func timelineDeltaPreservesOlderCursorWhenOlderItemsRemain() {
        var state = Self.makeSeededState()
        let epochAfterSnapshot = state.discardEpoch
        let tailDelta = CondensedTimelineDelta(
            replaceFromSeq: 11,
            items: [Self.makeReplyItem(id: "rep-11", seq: 11), Self.makeReplyItem(id: "rep-12", seq: 12)],
            hasOlder: true,
            nextToken: "tok-before-11",
            totalMessages: 13,
            turnInFlight: false
        )
        #expect(CondensedTimelineReconciler.applyTimelineDelta(tailDelta, to: &state))
        #expect(state.items.map(\.id) == ["req-10", "rep-11", "rep-12"])
        #expect(state.nextToken == "tok-before-10")
        #expect(state.discardEpoch == epochAfterSnapshot)
    }

    @Test func timelineDeltaAdoptsCursorAndRejectsStaleOlderPageWhenReplacingOldest() {
        var state = Self.makeSeededState()
        let staleEpoch = state.discardEpoch
        let expandingDelta = CondensedTimelineDelta(
            replaceFromSeq: 8,
            items: [Self.makeRequestItem(id: "req-8", seq: 8), Self.makeReplyItem(id: "rep-12", seq: 12)],
            hasOlder: true,
            nextToken: "tok-before-8",
            totalMessages: 13,
            turnInFlight: false
        )
        #expect(CondensedTimelineReconciler.applyTimelineDelta(expandingDelta, to: &state))
        #expect(state.items.map(\.id) == ["req-8", "rep-12"])
        #expect(state.nextToken == "tok-before-8")
        #expect(state.discardEpoch != staleEpoch)

        let stalePage = CondensedTimelinePage(
            items: [Self.makeRequestItem(id: "req-9", seq: 9)],
            totalMessages: 12,
            hasOlder: false,
            nextToken: nil,
            prevToken: nil,
            turnInFlight: false,
            seekTarget: nil
        )
        let staleResult = CondensedTimelineReconciler.prependOlderPage(
            stalePage,
            expectedToken: "tok-before-10",
            capturedEpoch: staleEpoch,
            to: &state
        )
        #expect(staleResult == nil)
        #expect(state.items.map(\.id) == ["req-8", "rep-12"])
    }

    @Test func resetSnapshotClearsPriorWindowAndBumpsEpoch() {
        var state = Self.makeSeededState()
        let firstEpoch = state.discardEpoch
        let reset = CondensedTimelineSnapshot(
            items: [Self.makeReplyItem(id: "rep-9", seq: 9)],
            totalMessages: 10,
            hasOlder: true,
            nextToken: "tok-before-9",
            resumed: false,
            replaceFromSeq: nil,
            isResponding: false,
            turnInFlight: false,
            deltaEncoding: "incremental",
            truncated: true
        )
        CondensedTimelineReconciler.applySnapshot(reset, to: &state)
        #expect(state.items.map(\.id) == ["rep-9"])
        #expect(state.hasOlder)
        #expect(state.nextToken == "tok-before-9")
        #expect(state.discardEpoch != firstEpoch)
    }

    @Test func liveTextDeltaAppendsIncrementallyOntoStreamingReply() throws {
        var state = CondensedTimelineReconciler.State()
        state.items = [Self.makeReplyItem(id: "rep-1", seq: 1, text: "Hello", streaming: true)]
        let entityDict: [String: Any] = [
            "messageId": "msg-rep-1",
            "role": "assistant",
            "streamingComplete": false,
            "block": [
                "id": "blk-1",
                "type": "text",
                "textDelta": " world"
            ]
        ]
        let entity = try #require(SubscriptionPush.ChatBlockEntity(entity: entityDict))
        let outcome = CondensedTimelineReconciler.applyLiveBlocks(
            [entity],
            removedIds: [],
            incrementalDeltas: true,
            to: &state,
            fallbackTimestamp: "2026-12-12T00:00:00Z"
        )
        #expect(outcome.applied)
        #expect(!outcome.terminal)
        guard case .reply(let reply) = state.items.first else {
            Issue.record("Expected reply item")
            return
        }
        #expect(reply.messages.first?.contentBlocks.first?.resolvedText == "Hello world")
    }
}

private extension CondensedTimelineTests {
    static let seedRequestSeq = 10
    static let seedReplySeq = 11
    static let seedTotalMessages = 12

    static func makeSeededState() -> CondensedTimelineReconciler.State {
        var state = CondensedTimelineReconciler.State()
        let initial = CondensedTimelineSnapshot(
            items: [
                makeRequestItem(id: "req-10", seq: seedRequestSeq),
                makeReplyItem(id: "rep-11", seq: seedReplySeq)
            ],
            totalMessages: seedTotalMessages,
            hasOlder: true,
            nextToken: "tok-before-10",
            resumed: false,
            replaceFromSeq: nil,
            isResponding: false,
            turnInFlight: false,
            deltaEncoding: "incremental",
            truncated: true
        )
        CondensedTimelineReconciler.applySnapshot(initial, to: &state)
        return state
    }

    static func makeRequestItem(id: String, seq: Int) -> CondensedTimelineItem {
        .request(CondensedRequestItem(
            id: id,
            startSeq: seq,
            endSeq: seq,
            message: ConversationMessage(
                id: "msg-\(id)",
                role: .user,
                contentBlocks: [ContentBlock(id: "blk-\(id)", type: .text, text: "Prompt \(seq)")],
                timestamp: "2026-12-12T00:00:00Z"
            ),
            fromAgent: false
        ))
    }

    static func makeReplyItem(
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
}

struct CondensedTimelineSubscriptionTests {
    private static let defaultCondensedLimit = 20
    private static let defaultRawLimit = 50

    @Test @MainActor func subscribesCondensedByDefaultWhenSupportedAndTogglesToRaw() async {
        let connection = FakeConnectionManager()
        connection.capabilities = ConnectionCapabilities(
            protocolVersion: ProtocolFixtures.currentProtocolVersion,
            scriptMonitorsVersion: nil,
            scriptActiveListsVersion: nil,
            condensedTimelineVersion: 1
        )
        connection.responseMap["chat.subscribe"] = ["subscriptionId": "sub-condensed-1"]
        let transcript = ConversationLiveTranscript(connectionManager: connection)
        await transcript.subscribe(agentId: "agent-1", workspaceId: "ws-1")

        let firstParams = connection.paramsForMethod("chat.subscribe").first
        #expect(firstParams?["timeline"] as? String == "condensed")
        #expect(firstParams?["limit"] as? Int == Self.defaultCondensedLimit)

        await transcript.setCondensedTimelineEnabled(false)
        let secondParams = connection.paramsForMethod("chat.subscribe").last
        #expect(secondParams?["timeline"] == nil)
        #expect(secondParams?["limit"] as? Int == Self.defaultRawLimit)
        #expect(secondParams?["replaceGroup"] as? String == "ios-chat-agent-1")
    }

    @Test @MainActor func fallsBackToRawSubscriptionWhenCapabilityIsAbsent() async {
        let connection = FakeConnectionManager()
        connection.capabilities = .unknown
        connection.responseMap["chat.subscribe"] = ["subscriptionId": "sub-raw-1"]
        let transcript = ConversationLiveTranscript(connectionManager: connection)
        await transcript.subscribe(agentId: "agent-1", workspaceId: "ws-1")

        let params = connection.paramsForMethod("chat.subscribe").first
        #expect(params?["timeline"] == nil)
        #expect(params?["limit"] as? Int == Self.defaultRawLimit)
        #expect(!transcript.usesCondensedTimeline)
    }

    @Test @MainActor func lazyGroupExpansionLoadsHeadersThenSectionMessages() async {
        let connection = FakeConnectionManager()
        let commands = ConversationCommands(connectionManager: connection)
        let controller = CondensedTimelineController()
        let updates = Self.sampleUpdatesItem()
        connection.responseQueueMap["agent.getCondensedGroup"] = Self.sampleGroupResponses()

        await controller.toggleGroup(updates, agentId: "agent-1", workspaceId: "ws-1", commands: commands)
        let headers = controller.groupHeadersByKey[updates.rangeKey]?.sections ?? []
        #expect(headers.count == 1)
        #expect(headers.first?.id == "sec-10")

        if let header = headers.first {
            await controller.toggleRangeMessages(
                startSeq: header.startSeq,
                endSeq: header.endSeq,
                agentId: "agent-1",
                workspaceId: "ws-1",
                commands: commands
            )
            let loadedMessages = controller.groupMessagesByKey[header.rangeKey]?.messages ?? []
            #expect(loadedMessages.count == 1)
            #expect(loadedMessages.first?.id == "m-11")
        }
    }

    @Test @MainActor func retryRecoversFailedGroupHeadersWithoutCollapsing() async {
        let connection = FakeConnectionManager()
        let commands = ConversationCommands(connectionManager: connection)
        let controller = CondensedTimelineController()
        let updates = Self.sampleUpdatesItem()
        connection.errorMap["agent.getCondensedGroup"] = URLError(.networkConnectionLost)

        await controller.toggleGroup(updates, agentId: "agent-1", workspaceId: "ws-1", commands: commands)
        #expect(controller.expandedGroupKeys.contains(updates.rangeKey))
        if case .failed = controller.groupHeadersByKey[updates.rangeKey]?.status {
        } else {
            Issue.record("Expected failed status after network error")
        }

        connection.errorMap.removeValue(forKey: "agent.getCondensedGroup")
        connection.responseQueueMap["agent.getCondensedGroup"] = [Self.sampleGroupResponses()[0]]
        await controller.retryGroupHeaders(updates, agentId: "agent-1", workspaceId: "ws-1", commands: commands)
        #expect(controller.expandedGroupKeys.contains(updates.rangeKey))
        #expect(controller.groupHeadersByKey[updates.rangeKey]?.status == .idle)
        #expect(controller.groupHeadersByKey[updates.rangeKey]?.sections.count == 1)
    }

    @Test @MainActor func agentSwitchResetsCondensedStateAndDoesNotLeakSinceSeq() async {
        let connection = FakeConnectionManager()
        connection.capabilities = ConnectionCapabilities(
            protocolVersion: ProtocolFixtures.currentProtocolVersion,
            scriptMonitorsVersion: nil,
            scriptActiveListsVersion: nil,
            condensedTimelineVersion: 1
        )
        connection.responseMap["chat.subscribe"] = ["subscriptionId": "sub-switch"]
        let transcript = ConversationLiveTranscript(connectionManager: connection)
        await transcript.subscribe(agentId: "agent-a", workspaceId: "ws-1")
        transcript.condensed.state.items = [
            .updates(Self.sampleUpdatesItem())
        ]
        await transcript.subscribe(agentId: "agent-b", workspaceId: "ws-1")
        let secondParams = connection.paramsForMethod("chat.subscribe").last
        #expect(secondParams?["sinceSeq"] == nil)
        #expect(transcript.condensedItems.isEmpty)
    }

    private static func sampleUpdatesItem() -> CondensedUpdatesItem {
        CondensedUpdatesItem(
            id: "updates-10-15",
            startSeq: 10,
            endSeq: 15,
            totalSectionCount: 2,
            visibleUpdateCount: 2,
            failureCount: 0,
            recentSenders: [CondensedSenderSummary(kind: "agent", label: "Worker", agentId: "a-2", count: 2)],
            otherSenderCount: 0,
            firstTimestamp: "2026-12-12T00:00:00Z",
            lastTimestamp: "2026-12-12T00:01:00Z",
            pendingInputMessageId: nil,
            surfacedSectionIds: [],
            surfacedTruncated: false,
            singleSection: nil,
            liveSection: nil,
            chunked: false
        )
    }

    private static func sampleGroupResponses() -> [Any] {
        [
            [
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
            ],
            [
                "agentId": "agent-1",
                "startSeq": 10,
                "endSeq": 12,
                "truncated": false,
                "messages": [
                    [
                        "id": "m-11",
                        "role": "assistant",
                        "timestamp": "2026-12-12T00:00:10Z",
                        "contentBlocks": [["type": "text", "text": "All green"]]
                    ]
                ]
            ]
        ]
    }
}
