import Foundation

nonisolated struct CondensedOmittedRange: Equatable, Hashable, Sendable {
    let startSeq: Int
    let endSeq: Int
    let messageCount: Int

    var rangeKey: String { "\(startSeq)-\(endSeq)" }

    static func parse(_ value: Any?) -> Self? {
        guard let dict = value as? [String: Any],
              let startSeq = CondensedTimelineParser.int(dict["startSeq"]),
              let endSeq = CondensedTimelineParser.int(dict["endSeq"]),
              let messageCount = CondensedTimelineParser.int(dict["messageCount"]) else { return nil }
        return Self(startSeq: startSeq, endSeq: endSeq, messageCount: messageCount)
    }
}

nonisolated struct CondensedWorkSummary: Equatable, Sendable {
    let durationMs: Int?
    let toolCount: Int
    let thinkingCount: Int
    let messageCount: Int

    static func parse(_ value: Any?) -> Self? {
        guard let dict = value as? [String: Any] else { return nil }
        return Self(
            durationMs: CondensedTimelineParser.int(dict["durationMs"]),
            toolCount: CondensedTimelineParser.int(dict["toolCount"]) ?? 0,
            thinkingCount: CondensedTimelineParser.int(dict["thinkingCount"]) ?? 0,
            messageCount: CondensedTimelineParser.int(dict["messageCount"]) ?? 0
        )
    }
}

nonisolated struct CondensedSender: Equatable, Sendable {
    let kind: String
    let label: String
    let agentId: String?

    static func parse(_ value: Any?) -> Self? {
        guard let dict = value as? [String: Any],
              let kind = dict["kind"] as? String,
              let label = dict["label"] as? String else { return nil }
        return Self(kind: kind, label: label, agentId: dict["agentId"] as? String)
    }
}

nonisolated struct CondensedSenderSummary: Equatable, Sendable {
    let kind: String
    let label: String
    let agentId: String?
    let count: Int

    static func parse(_ dict: [String: Any]) -> Self? {
        guard let kind = dict["kind"] as? String,
              let label = dict["label"] as? String else { return nil }
        return Self(
            kind: kind,
            label: label,
            agentId: dict["agentId"] as? String,
            count: CondensedTimelineParser.int(dict["count"]) ?? 1
        )
    }
}

nonisolated struct CondensedUpdateHeader: Identifiable, Equatable, Sendable {
    let id: String
    let inputMessageId: String
    let startSeq: Int
    let endSeq: Int
    let kind: String
    let sender: CondensedSender
    let preview: String?
    let timestamp: String
    let hasFailure: Bool
    let hasReply: Bool
    let replySurfaced: Bool
    let isBookkeeping: Bool
    let messageCount: Int

    var rangeKey: String { "\(startSeq)-\(endSeq)" }

    static func parse(_ value: Any?) -> Self? {
        guard let dict = value as? [String: Any],
              let id = dict["id"] as? String,
              let inputMessageId = dict["inputMessageId"] as? String,
              let startSeq = CondensedTimelineParser.int(dict["startSeq"]),
              let endSeq = CondensedTimelineParser.int(dict["endSeq"]),
              let kind = dict["kind"] as? String,
              let sender = CondensedSender.parse(dict["sender"]) else { return nil }
        return Self(
            id: id,
            inputMessageId: inputMessageId,
            startSeq: startSeq,
            endSeq: endSeq,
            kind: kind,
            sender: sender,
            preview: dict["preview"] as? String,
            timestamp: (dict["timestamp"] as? String) ?? "",
            hasFailure: dict["hasFailure"] as? Bool ?? false,
            hasReply: dict["hasReply"] as? Bool ?? false,
            replySurfaced: dict["replySurfaced"] as? Bool ?? false,
            isBookkeeping: dict["isBookkeeping"] as? Bool ?? false,
            messageCount: CondensedTimelineParser.int(dict["messageCount"]) ?? 1
        )
    }
}

nonisolated struct CondensedLiveSection: Identifiable, Equatable {
    let id: String
    let inputMessageId: String
    let startSeq: Int
    let endSeq: Int
    let sender: CondensedSender
    var message: ConversationMessage

    static func parse(_ value: Any?) -> Self? {
        guard let dict = value as? [String: Any],
              let id = dict["id"] as? String,
              let inputMessageId = dict["inputMessageId"] as? String,
              let startSeq = CondensedTimelineParser.int(dict["startSeq"]),
              let endSeq = CondensedTimelineParser.int(dict["endSeq"]),
              let sender = CondensedSender.parse(dict["sender"]),
              let messageDict = dict["message"] as? [String: Any],
              let message = ConversationMessage.parseMessage(messageDict) else { return nil }
        return Self(
            id: id,
            inputMessageId: inputMessageId,
            startSeq: startSeq,
            endSeq: endSeq,
            sender: sender,
            message: message
        )
    }
}

nonisolated struct CondensedFailureRecord: Equatable, Sendable {
    let messageId: String
    let seq: Int
    let reason: String
    let timestamp: String
    let echoMessageId: String?

    static func parse(_ dict: [String: Any]) -> Self? {
        guard let messageId = dict["messageId"] as? String,
              let seq = CondensedTimelineParser.int(dict["seq"]) else { return nil }
        return Self(
            messageId: messageId,
            seq: seq,
            reason: (dict["reason"] as? String) ?? "",
            timestamp: (dict["timestamp"] as? String) ?? "",
            echoMessageId: dict["echoMessageId"] as? String
        )
    }
}

nonisolated struct CondensedFailureRun: Equatable, Sendable {
    let recordedFailureCount: Int
    let foldedEchoCount: Int
    let latestReason: String
    let latestTimestamp: String
    let records: [CondensedFailureRecord]
    let recordsTruncated: Bool

    static func parse(_ value: Any?) -> Self? {
        guard let dict = value as? [String: Any],
              let recordedFailureCount = CondensedTimelineParser.int(dict["recordedFailureCount"]) else { return nil }
        let rawRecords = (dict["records"] as? [[String: Any]]) ?? []
        return Self(
            recordedFailureCount: recordedFailureCount,
            foldedEchoCount: CondensedTimelineParser.int(dict["foldedEchoCount"]) ?? 0,
            latestReason: (dict["latestReason"] as? String) ?? "",
            latestTimestamp: (dict["latestTimestamp"] as? String) ?? "",
            records: rawRecords.compactMap(CondensedFailureRecord.parse),
            recordsTruncated: dict["recordsTruncated"] as? Bool ?? false
        )
    }
}

nonisolated struct CondensedRequestItem: Identifiable, Equatable {
    let id: String
    let startSeq: Int
    let endSeq: Int
    var message: ConversationMessage
    let fromAgent: Bool
}

nonisolated struct CondensedReplyItem: Identifiable, Equatable {
    let id: String
    let startSeq: Int
    let endSeq: Int
    let inputMessageId: String?
    let inputSeq: Int?
    var messages: [ConversationMessage]
    var isStreaming: Bool
    let surfacedFrom: String?
    let surfacedReason: String?
    let surfacedTrigger: CondensedUpdateHeader?
    let workSummary: CondensedWorkSummary?
    let omittedActivity: CondensedOmittedRange?
    let omittedMessages: CondensedOmittedRange?
}

nonisolated struct CondensedUpdatesItem: Identifiable, Equatable {
    let id: String
    let startSeq: Int
    let endSeq: Int
    let totalSectionCount: Int
    let visibleUpdateCount: Int
    let failureCount: Int
    let recentSenders: [CondensedSenderSummary]
    let otherSenderCount: Int
    let firstTimestamp: String
    let lastTimestamp: String
    let pendingInputMessageId: String?
    let surfacedSectionIds: [String]
    let surfacedTruncated: Bool
    let singleSection: CondensedUpdateHeader?
    var liveSection: CondensedLiveSection?
    let chunked: Bool

    var rangeKey: String { "\(startSeq)-\(endSeq)" }
}

nonisolated struct CondensedNoticeItem: Identifiable, Equatable {
    let id: String
    let startSeq: Int
    let endSeq: Int
    let noticeKind: String
    let message: ConversationMessage
    let failureRun: CondensedFailureRun?
}

nonisolated enum CondensedTimelineItem: Identifiable, Equatable {
    case notice(CondensedNoticeItem)
    case reply(CondensedReplyItem)
    case request(CondensedRequestItem)
    case updates(CondensedUpdatesItem)

    var id: String {
        switch self {
        case .notice(let item): item.id
        case .reply(let item): item.id
        case .request(let item): item.id
        case .updates(let item): item.id
        }
    }

    var startSeq: Int {
        switch self {
        case .notice(let item): item.startSeq
        case .reply(let item): item.startSeq
        case .request(let item): item.startSeq
        case .updates(let item): item.startSeq
        }
    }

    var endSeq: Int {
        switch self {
        case .notice(let item): item.endSeq
        case .reply(let item): item.endSeq
        case .request(let item): item.endSeq
        case .updates(let item): item.endSeq
        }
    }

    var isStreaming: Bool {
        switch self {
        case .reply(let item):
            item.isStreaming || item.messages.contains { $0.isStreaming }
        case .updates(let item):
            item.liveSection?.message.isStreaming == true
        case .request, .notice:
            false
        }
    }

    var isVisibleInTranscript: Bool {
        if case .updates(let item) = self {
            return item.visibleUpdateCount > 0 || item.liveSection != nil
        }
        return true
    }

    var allMessages: [ConversationMessage] {
        switch self {
        case .request(let item): [item.message]
        case .reply(let item): item.messages
        case .updates(let item): item.liveSection.map { [$0.message] } ?? []
        case .notice(let item): [item.message]
        }
    }

    var dividerAnchorCandidateIds: [String] {
        switch self {
        case .request(let item):
            [item.message.id]
        case .reply(let item):
            item.messages.map(\.id)
        case .updates(let item):
            Self.deduplicatedNonEmpty([
                item.singleSection?.inputMessageId,
                item.pendingInputMessageId,
                item.liveSection?.message.id
            ])
        case .notice(let item):
            Self.deduplicatedKeepingLast(
                (item.failureRun?.records.map(\.messageId) ?? []) + [item.message.id]
            )
        }
    }

    private static func deduplicatedNonEmpty(_ values: [String?]) -> [String] {
        var seen: Set<String> = []
        return values.compactMap { $0 }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func deduplicatedKeepingLast(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for value in values.reversed() where !value.isEmpty && seen.insert(value).inserted {
            result.append(value)
        }
        return result.reversed()
    }
}

nonisolated struct CondensedSeekTarget: Equatable, Sendable {
    let messageId: String
    let seq: Int
    let itemId: String
    let itemKind: String
    let sectionId: String?
    let sectionStartSeq: Int?
    let sectionEndSeq: Int?
    let foldedEchoOfMessageId: String?

    static func parse(_ value: Any?) -> Self? {
        guard let dict = value as? [String: Any],
              let messageId = dict["messageId"] as? String,
              let seq = CondensedTimelineParser.int(dict["seq"]),
              let itemId = dict["itemId"] as? String,
              let itemKind = dict["itemKind"] as? String else { return nil }
        return Self(
            messageId: messageId,
            seq: seq,
            itemId: itemId,
            itemKind: itemKind,
            sectionId: dict["sectionId"] as? String,
            sectionStartSeq: CondensedTimelineParser.int(dict["sectionStartSeq"]),
            sectionEndSeq: CondensedTimelineParser.int(dict["sectionEndSeq"]),
            foldedEchoOfMessageId: dict["foldedEchoOfMessageId"] as? String
        )
    }
}

nonisolated struct CondensedTimelinePage: Equatable {
    let items: [CondensedTimelineItem]
    let totalMessages: Int
    let hasOlder: Bool
    let nextToken: String?
    let prevToken: String?
    let turnInFlight: Bool
    let seekTarget: CondensedSeekTarget?
}

nonisolated struct CondensedGroupHeadersPage: Equatable, Sendable {
    let startSeq: Int
    let endSeq: Int
    let sections: [CondensedUpdateHeader]
    let totalSections: Int
    let nextToken: String?
    let prevToken: String?
}

nonisolated struct CondensedGroupMessagesPage: Equatable {
    let startSeq: Int
    let endSeq: Int
    let messages: [ConversationMessage]
    let nextToken: String?
    let truncated: Bool
}

nonisolated struct CondensedTimelineSnapshot: Equatable {
    let items: [CondensedTimelineItem]
    let totalMessages: Int
    let hasOlder: Bool
    let nextToken: String?
    let resumed: Bool
    let replaceFromSeq: Int?
    let isResponding: Bool
    let turnInFlight: Bool
    let deltaEncoding: String?
    let truncated: Bool
}

nonisolated struct CondensedTimelineDelta: Equatable {
    let replaceFromSeq: Int
    let items: [CondensedTimelineItem]
    let hasOlder: Bool
    let nextToken: String?
    let totalMessages: Int?
    let turnInFlight: Bool
}

nonisolated enum CondensedTimelineParser {
    static func int(_ value: Any?) -> Int? {
        guard let number = ConnectionPrincipal.number(value),
              number.isFinite,
              number.rounded(.down) == number else { return nil }
        return Int(number)
    }

    static func nonEmptyString(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }

    static func parseItem(_ dict: [String: Any]) -> CondensedTimelineItem? {
        guard let kind = dict["kind"] as? String,
              let id = dict["id"] as? String,
              let startSeq = int(dict["startSeq"]),
              let endSeq = int(dict["endSeq"]) else { return nil }
        switch kind {
        case "request":
            return parseRequest(dict, id: id, startSeq: startSeq, endSeq: endSeq)
        case "reply":
            return parseReply(dict, id: id, startSeq: startSeq, endSeq: endSeq)
        case "updates":
            return parseUpdates(dict, id: id, startSeq: startSeq, endSeq: endSeq)
        case "notice":
            return parseNotice(dict, id: id, startSeq: startSeq, endSeq: endSeq)
        default:
            return nil
        }
    }

    static func parseItems(_ rawItems: [[String: Any]]) -> [CondensedTimelineItem] {
        rawItems.compactMap(parseItem)
    }

    static func parseSnapshot(_ dict: [String: Any]) -> CondensedTimelineSnapshot? {
        guard let rawItems = dict["items"] as? [[String: Any]] else { return nil }
        let items = parseItems(rawItems)
        let nextToken = nonEmptyString(dict["nextToken"])
        return CondensedTimelineSnapshot(
            items: items,
            totalMessages: int(dict["totalMessages"]) ?? items.count,
            hasOlder: dict["hasOlder"] as? Bool ?? (nextToken != nil),
            nextToken: nextToken,
            resumed: dict["resumed"] as? Bool ?? false,
            replaceFromSeq: int(dict["replaceFromSeq"]),
            isResponding: dict["isResponding"] as? Bool ?? false,
            turnInFlight: dict["turnInFlight"] as? Bool ?? false,
            deltaEncoding: dict["deltaEncoding"] as? String,
            truncated: dict["truncated"] as? Bool ?? (nextToken != nil)
        )
    }

    static func parseTimelineDelta(_ dict: [String: Any]) -> CondensedTimelineDelta? {
        guard let replaceFromSeq = int(dict["replaceFromSeq"]),
              let rawItems = dict["items"] as? [[String: Any]] else { return nil }
        let nextToken = nonEmptyString(dict["nextToken"])
        return CondensedTimelineDelta(
            replaceFromSeq: replaceFromSeq,
            items: parseItems(rawItems),
            hasOlder: dict["hasOlder"] as? Bool ?? (nextToken != nil),
            nextToken: nextToken,
            totalMessages: int(dict["totalMessages"]),
            turnInFlight: dict["turnInFlight"] as? Bool ?? false
        )
    }

    static func parsePage(_ dict: [String: Any]) -> CondensedTimelinePage? {
        guard let rawItems = dict["items"] as? [[String: Any]] else { return nil }
        let items = parseItems(rawItems)
        let nextToken = nonEmptyString(dict["nextToken"])
        return CondensedTimelinePage(
            items: items,
            totalMessages: int(dict["totalMessages"]) ?? items.count,
            hasOlder: dict["hasOlder"] as? Bool ?? (nextToken != nil),
            nextToken: nextToken,
            prevToken: nonEmptyString(dict["prevToken"]),
            turnInFlight: dict["turnInFlight"] as? Bool ?? false,
            seekTarget: CondensedSeekTarget.parse(dict["seekTarget"] as? [String: Any])
        )
    }

    static func parseGroupHeadersPage(_ dict: [String: Any]) -> CondensedGroupHeadersPage? {
        guard let startSeq = int(dict["startSeq"]),
              let endSeq = int(dict["endSeq"]),
              let rawSections = dict["sections"] as? [[String: Any]] else { return nil }
        let sections = rawSections.compactMap { CondensedUpdateHeader.parse($0) }
        return CondensedGroupHeadersPage(
            startSeq: startSeq,
            endSeq: endSeq,
            sections: sections,
            totalSections: int(dict["totalSections"]) ?? sections.count,
            nextToken: nonEmptyString(dict["nextToken"]),
            prevToken: nonEmptyString(dict["prevToken"])
        )
    }

    static func parseGroupMessagesPage(_ dict: [String: Any]) -> CondensedGroupMessagesPage? {
        guard let startSeq = int(dict["startSeq"]),
              let endSeq = int(dict["endSeq"]),
              let rawMessages = dict["messages"] as? [[String: Any]] else { return nil }
        return CondensedGroupMessagesPage(
            startSeq: startSeq,
            endSeq: endSeq,
            messages: ConversationMessage.parseMessages(rawMessages),
            nextToken: nonEmptyString(dict["nextToken"]),
            truncated: dict["truncated"] as? Bool ?? false
        )
    }

    private static func parseRequest(_ dict: [String: Any], id: String, startSeq: Int, endSeq: Int) -> CondensedTimelineItem? {
        guard let messageDict = dict["message"] as? [String: Any],
              let message = ConversationMessage.parseMessage(messageDict) else { return nil }
        return .request(CondensedRequestItem(
            id: id,
            startSeq: startSeq,
            endSeq: endSeq,
            message: message,
            fromAgent: dict["fromAgent"] as? Bool ?? false
        ))
    }

    private static func parseReply(_ dict: [String: Any], id: String, startSeq: Int, endSeq: Int) -> CondensedTimelineItem? {
        let rawMessages = (dict["messages"] as? [[String: Any]]) ?? []
        let messages = ConversationMessage.parseMessages(rawMessages)
        return .reply(CondensedReplyItem(
            id: id,
            startSeq: startSeq,
            endSeq: endSeq,
            inputMessageId: dict["inputMessageId"] as? String,
            inputSeq: int(dict["inputSeq"]),
            messages: messages,
            isStreaming: dict["isStreaming"] as? Bool ?? false,
            surfacedFrom: dict["surfacedFrom"] as? String,
            surfacedReason: dict["surfacedReason"] as? String,
            surfacedTrigger: CondensedUpdateHeader.parse(dict["surfacedTrigger"] as? [String: Any]),
            workSummary: CondensedWorkSummary.parse(dict["workSummary"] as? [String: Any]),
            omittedActivity: CondensedOmittedRange.parse(dict["omittedActivity"] as? [String: Any]),
            omittedMessages: CondensedOmittedRange.parse(dict["omittedMessages"] as? [String: Any])
        ))
    }

    private static func parseUpdates(_ dict: [String: Any], id: String, startSeq: Int, endSeq: Int) -> CondensedTimelineItem? {
        let rawSenders = (dict["recentSenders"] as? [[String: Any]]) ?? []
        return .updates(CondensedUpdatesItem(
            id: id,
            startSeq: startSeq,
            endSeq: endSeq,
            totalSectionCount: int(dict["totalSectionCount"]) ?? 0,
            visibleUpdateCount: int(dict["visibleUpdateCount"]) ?? 0,
            failureCount: int(dict["failureCount"]) ?? 0,
            recentSenders: rawSenders.compactMap(CondensedSenderSummary.parse),
            otherSenderCount: int(dict["otherSenderCount"]) ?? 0,
            firstTimestamp: (dict["firstTimestamp"] as? String) ?? "",
            lastTimestamp: (dict["lastTimestamp"] as? String) ?? "",
            pendingInputMessageId: dict["pendingInputMessageId"] as? String,
            surfacedSectionIds: (dict["surfacedSectionIds"] as? [String]) ?? [],
            surfacedTruncated: dict["surfacedTruncated"] as? Bool ?? false,
            singleSection: CondensedUpdateHeader.parse(dict["singleSection"] as? [String: Any]),
            liveSection: CondensedLiveSection.parse(dict["liveSection"] as? [String: Any]),
            chunked: dict["chunked"] as? Bool ?? false
        ))
    }

    private static func parseNotice(_ dict: [String: Any], id: String, startSeq: Int, endSeq: Int) -> CondensedTimelineItem? {
        guard let messageDict = dict["message"] as? [String: Any],
              let message = ConversationMessage.parseMessage(messageDict) else { return nil }
        return .notice(CondensedNoticeItem(
            id: id,
            startSeq: startSeq,
            endSeq: endSeq,
            noticeKind: (dict["noticeKind"] as? String) ?? "other",
            message: message,
            failureRun: CondensedFailureRun.parse(dict["failureRun"] as? [String: Any])
        ))
    }
}
