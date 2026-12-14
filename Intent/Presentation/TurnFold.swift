import Foundation

struct TurnFold: Equatable {
    let hidden: Set<Int>
    let duration: TimeInterval?

    var label: String {
        guard let duration else { return String(localized: "Worked") }
        let elapsed = Duration.seconds(max(1, duration.rounded()))
        let text = elapsed.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
        return String(localized: "Worked for \(text)")
    }

    static func derive(
        _ rows: [RenderBlock],
        isStreaming: Bool,
        metadata: [String: AnyCodable],
        fallbackDuration: TimeInterval? = nil
    ) -> Self? {
        guard !isStreaming, metadata["interrupted"]?.boolValue != .value(true) else { return nil }
        var replyStart = rows.count
        var reachedWork = false
        for index in rows.indices.reversed() {
            let row = rows[index]
            if row.isBlankText { continue }
            if row.isWork {
                reachedWork = true
                break
            }
            replyStart = index
        }
        guard reachedWork, rows[replyStart...].contains(where: \.hasText) else { return nil }
        let hidden = Set(rows.indices.prefix(replyStart).filter { !rows[$0].isProposal })
        guard !hidden.isEmpty else { return nil }
        return Self(hidden: hidden, duration: turnDuration(metadata) ?? fallbackDuration)
    }

    private static let millisecondsPerSecond: TimeInterval = 1000

    static func deriveCondensedReply(_ reply: CondensedReplyItem) -> Self? {
        guard !reply.isStreaming, reply.messages.count > 1 else { return nil }
        let hasActiveOrInterrupted = reply.messages.contains { message in
            message.isStreaming || message.metadata["interrupted"]?.boolValue == .value(true)
        }
        guard !hasActiveOrInterrupted else { return nil }
        let messages = reply.messages
        let lastNonBlankIndex = messages.lastIndex { !$0.isBlankTextOnly } ?? (messages.count - 1)
        var replyStart = messages.count
        var reachedWork = false
        for index in messages.indices.reversed() {
            let message = messages[index]
            if message.isBlankTextOnly { continue }
            if message.containsWorkActivity, index < lastNonBlankIndex || !message.hasVisibleText {
                reachedWork = true
                break
            }
            replyStart = index
        }
        let hasSummaryWork = (reply.workSummary?.toolCount ?? 0) > 0
            || (reply.workSummary?.thinkingCount ?? 0) > 0
            || reply.omittedActivity != nil
        if !reachedWork, hasSummaryWork,
           let lastTextIndex = messages.lastIndex(where: \.hasVisibleText),
           lastTextIndex > 0 {
            replyStart = lastTextIndex
            reachedWork = true
        }
        guard reachedWork, replyStart < messages.count,
              messages[replyStart...].contains(where: \.hasVisibleText) else { return nil }
        let hidden = Set(messages.indices.prefix(replyStart).filter { index in
            !messages[index].contentBlocks.contains(where: \.isProposal)
        })
        guard !hidden.isEmpty else { return nil }
        let summaryDuration = reply.workSummary?.durationMs.map { TimeInterval($0) / Self.millisecondsPerSecond }
        let metadataDuration = messages.reversed().compactMap { turnDuration($0.metadata) }.first
        return Self(hidden: hidden, duration: summaryDuration ?? metadataDuration)
    }

    private static func turnDuration(_ metadata: [String: AnyCodable]) -> TimeInterval? {
        guard let start = ISO8601DateFormatter.lenientDate(from: metadata["turnStartedAt"]?.stringValue),
              let end = ISO8601DateFormatter.lenientDate(from: metadata["turnEndedAt"]?.stringValue),
              end >= start else { return nil }
        return end.timeIntervalSince(start)
    }
}

private extension RenderBlock {
    var isWork: Bool {
        switch self {
        case .group: true
        case .contentBlock(let block): block.isToolActivity
        }
    }

    var textContent: String? {
        guard case .contentBlock(let block) = self, block.type == .text else { return nil }
        return block.resolvedText ?? ""
    }

    var isBlankText: Bool {
        textContent.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
    }

    var hasText: Bool {
        textContent.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
    }

    var isProposal: Bool {
        switch self {
        case .contentBlock(let block): block.isProposal
        case .group(let group): group.children.contains(where: \.isProposal)
        }
    }
}

extension ContentBlock {
    var isProposal: Bool { ActionProposal.parse(self) != nil }
}

private extension ConversationMessage {
    var hasVisibleText: Bool {
        contentBlocks.contains { block in
            guard block.type == .text else { return false }
            let text = block.resolvedText ?? ""
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var isBlankTextOnly: Bool {
        !contentBlocks.isEmpty && contentBlocks.allSatisfy { block in
            guard block.type == .text else { return false }
            let text = block.resolvedText ?? ""
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var containsWorkActivity: Bool {
        contentBlocks.contains { $0.isToolActivity || $0.type == .toolResult }
    }
}
