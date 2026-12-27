import Foundation

nonisolated enum CondensedTimelineReconciler {
    struct State: Equatable {
        var items: [CondensedTimelineItem] = []
        var hasOlder = false
        var nextToken: String?
        var prevToken: String?
        var totalMessages = 0
        var discardEpoch = 0

        var latestEndSeq: Int? {
            items.map(\.endSeq).max()
        }

        var latestSettledEndSeq: Int? {
            items
                .filter { !$0.isStreaming && !$0.id.hasPrefix("live-") }
                .map(\.endSeq)
                .max()
        }

        var flattenedMessages: [ConversationMessage] {
            items.flatMap(\.allMessages)
        }
    }

    struct LiveBlockOutcome: Equatable {
        let applied: Bool
        let terminal: Bool
        let sawSteer: Bool
        let touchedUserMessageIds: Set<String>
    }

    static func applySnapshot(
        _ snapshot: CondensedTimelineSnapshot,
        to state: inout State
    ) {
        if state.prevToken != nil, !state.items.isEmpty {
            state.totalMessages = max(state.totalMessages, snapshot.totalMessages)
            return
        }
        if snapshot.resumed, state.prevToken == nil,
           let replaceFromSeq = snapshot.replaceFromSeq, !state.items.isEmpty {
            let syntheticDelta = CondensedTimelineDelta(
                replaceFromSeq: replaceFromSeq,
                items: snapshot.items,
                hasOlder: snapshot.hasOlder,
                nextToken: snapshot.nextToken,
                totalMessages: snapshot.totalMessages,
                turnInFlight: snapshot.turnInFlight
            )
            _ = applyTimelineDelta(syntheticDelta, to: &state)
            return
        }
        state.items = snapshot.items
        state.hasOlder = snapshot.hasOlder
        state.nextToken = snapshot.nextToken
        state.prevToken = nil
        state.totalMessages = snapshot.totalMessages
        state.discardEpoch &+= 1
    }

    @discardableResult
    static func applyTimelineDelta(_ delta: CondensedTimelineDelta, to state: inout State) -> Bool {
        guard state.prevToken == nil else { return false }
        let incomingIds = Set(delta.items.map(\.id))
        let retainedPrefix = state.items.filter { item in
            !item.id.hasPrefix("live-") && item.startSeq < delta.replaceFromSeq && !incomingIds.contains(item.id)
        }
        state.items = retainedPrefix + delta.items
        if retainedPrefix.isEmpty {
            state.hasOlder = delta.hasOlder
            state.nextToken = delta.nextToken
            state.discardEpoch &+= 1
        }
        if let totalMessages = delta.totalMessages {
            state.totalMessages = totalMessages
        }
        return true
    }

    static func willPrependOlderPage(
        _ page: CondensedTimelinePage,
        expectedToken: String,
        capturedEpoch: Int,
        state: State
    ) -> Bool {
        guard capturedEpoch == state.discardEpoch, state.nextToken == expectedToken else { return false }
        let oldestStartSeq = state.items.first?.startSeq
        let residentIds = Set(state.items.map(\.id))
        return page.items.contains { item in
            if let oldestStartSeq, item.startSeq >= oldestStartSeq { return false }
            return !residentIds.contains(item.id)
        }
    }

    static func applyTailPage(_ page: CondensedTimelinePage, to state: inout State) {
        state.items = page.items
        state.hasOlder = page.hasOlder
        state.nextToken = page.nextToken
        state.prevToken = page.prevToken
        state.totalMessages = max(state.totalMessages, page.totalMessages)
        state.discardEpoch &+= 1
    }

    static func prependOlderPage(
        _ page: CondensedTimelinePage,
        expectedToken: String,
        capturedEpoch: Int,
        to state: inout State
    ) -> Int? {
        guard capturedEpoch == state.discardEpoch, state.nextToken == expectedToken else { return nil }
        let oldestStartSeq = state.items.first?.startSeq
        var residentIds = Set(state.items.map(\.id))
        let older = page.items.filter { item in
            if let oldestStartSeq, item.startSeq >= oldestStartSeq { return false }
            return residentIds.insert(item.id).inserted
        }
        state.items.insert(contentsOf: older, at: 0)
        state.hasOlder = page.hasOlder
        state.nextToken = page.nextToken
        state.totalMessages = max(state.totalMessages, page.totalMessages)
        return older.count
    }

    static func applyLiveBlocks(
        _ entities: [SubscriptionPush.ChatBlockEntity],
        removedIds: [String],
        incrementalDeltas: Bool,
        to state: inout State,
        fallbackTimestamp: String
    ) -> LiveBlockOutcome {
        guard state.prevToken == nil else {
            return LiveBlockOutcome(applied: false, terminal: false, sawSteer: false, touchedUserMessageIds: [])
        }
        var sawUpsert = false
        var sawTerminal = false
        var sawSteer = false
        var touchedUserIds: Set<String> = []
        let filtered = entities.filter { $0.textDelta == nil || incrementalDeltas }
        for entity in filtered {
            let result = upsertLiveEntity(entity, into: &state, fallbackTimestamp: fallbackTimestamp)
            sawUpsert = sawUpsert || result.applied
            sawTerminal = sawTerminal || result.terminal
            if entity.role == .user {
                touchedUserIds.insert(entity.messageId)
                if entity.metadata["delivery"]?.stringValue == "steer" { sawSteer = true }
            }
        }
        if !removedIds.isEmpty {
            removeBlocks(Set(removedIds), from: &state)
        }
        return LiveBlockOutcome(applied: sawUpsert, terminal: sawTerminal, sawSteer: sawSteer, touchedUserMessageIds: touchedUserIds)
    }

    private static func upsertLiveEntity(
        _ entity: SubscriptionPush.ChatBlockEntity,
        into state: inout State,
        fallbackTimestamp: String
    ) -> (applied: Bool, terminal: Bool) {
        for index in state.items.indices.reversed() {
            switch state.items[index] {
            case .reply(var reply):
                if let msgIdx = reply.messages.firstIndex(where: { $0.id == entity.messageId }) {
                    applyEntity(entity, to: &reply.messages[msgIdx])
                    reply.isStreaming = reply.messages.contains { $0.isStreaming }
                    state.items[index] = .reply(reply)
                    return (reply.messages[msgIdx].role == .assistant, reply.messages[msgIdx].role == .assistant && entity.streamingComplete)
                }
            case .updates(var updates):
                if var live = updates.liveSection, live.message.id == entity.messageId {
                    applyEntity(entity, to: &live.message)
                    updates.liveSection = live
                    state.items[index] = .updates(updates)
                    return (true, entity.streamingComplete)
                }
            case .request(var request):
                if request.message.id == entity.messageId {
                    applyEntity(entity, to: &request.message)
                    state.items[index] = .request(request)
                    return (false, false)
                }
            case .notice:
                continue
            }
        }
        return appendLiveEntity(entity, into: &state, fallbackTimestamp: fallbackTimestamp)
    }

    private static func appendLiveEntity(
        _ entity: SubscriptionPush.ChatBlockEntity,
        into state: inout State,
        fallbackTimestamp: String
    ) -> (applied: Bool, terminal: Bool) {
        var newMessage = ConversationMessage(
            id: entity.messageId,
            role: entity.role,
            contentBlocks: [],
            timestamp: entity.timestamp ?? fallbackTimestamp,
            streamingState: entity.streamingComplete ? .complete : .streaming
        )
        applyEntity(entity, to: &newMessage)
        let nextSeq = (state.latestEndSeq ?? -1) + 1
        if entity.role == .user {
            state.items.append(.request(CondensedRequestItem(
                id: "live-\(entity.messageId)",
                startSeq: nextSeq,
                endSeq: nextSeq,
                message: newMessage,
                fromAgent: false
            )))
            return (false, false)
        }
        if case .reply(var tailReply) = state.items.last, tailReply.isStreaming {
            tailReply.messages.append(newMessage)
            tailReply.isStreaming = tailReply.messages.contains { $0.isStreaming }
            state.items[state.items.count - 1] = .reply(tailReply)
            return (entity.role == .assistant, entity.role == .assistant && entity.streamingComplete)
        }
        state.items.append(.reply(CondensedReplyItem(
            id: "live-\(entity.messageId)",
            startSeq: nextSeq,
            endSeq: nextSeq,
            inputMessageId: nil,
            inputSeq: nil,
            messages: [newMessage],
            isStreaming: !entity.streamingComplete,
            surfacedFrom: nil,
            surfacedReason: nil,
            surfacedTrigger: nil,
            workSummary: nil,
            omittedActivity: nil,
            omittedMessages: nil
        )))
        return (entity.role == .assistant, entity.role == .assistant && entity.streamingComplete)
    }

    private static func applyEntity(_ entity: SubscriptionPush.ChatBlockEntity, to message: inout ConversationMessage) {
        if let timestamp = entity.timestamp, !timestamp.isEmpty { message.timestamp = timestamp }
        if let appMessageId = entity.appMessageId { message.appMessageId = appMessageId }
        if !entity.metadata.isEmpty, entity.metadata != message.metadata { message.metadata = entity.metadata }
        var block = entity.block
        var blocks = message.contentBlocks
        if let fragment = entity.textDelta {
            let prior = blocks.first { $0.id == block.id }
            block.text = (prior?.resolvedText ?? "") + fragment
        }
        if let index = blocks.firstIndex(where: { $0.id == block.id }) {
            blocks[index] = mergedToolUseBlock(prior: blocks[index], incoming: block)
        } else {
            blocks.append(block)
        }
        message.contentBlocks = blocks
        message.isStreaming = !entity.streamingComplete
    }

    private static func mergedToolUseBlock(prior: ContentBlock, incoming: ContentBlock) -> ContentBlock {
        guard incoming.type == .toolUse,
              prior.type == .toolUse,
              incoming.toolCallId != nil,
              incoming.toolCallId == prior.toolCallId,
              (incoming.resolvedName ?? "").isEmpty else { return incoming }
        var merged = incoming
        merged.name = prior.resolvedName
        merged.input = prior.input
        var metadata = merged.metadata
        if let toolKind = prior.metadata["toolKind"] { metadata["toolKind"] = toolKind }
        merged.metadata = metadata
        return merged
    }

    private static func removeBlocks(_ removedIds: Set<String>, from state: inout State) {
        for index in state.items.indices {
            switch state.items[index] {
            case .reply(var reply):
                for msgIdx in reply.messages.indices {
                    reply.messages[msgIdx].contentBlocks.removeAll { removedIds.contains($0.id) }
                }
                state.items[index] = .reply(reply)
            case .updates(var updates):
                if var live = updates.liveSection {
                    live.message.contentBlocks.removeAll { removedIds.contains($0.id) }
                    updates.liveSection = live
                    state.items[index] = .updates(updates)
                }
            case .request, .notice:
                continue
            }
        }
    }
}
