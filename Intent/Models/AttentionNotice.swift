import Foundation

enum AttentionNoticeKind: String {
    case blockerReport = "blocker-report"
    case discussionRequest = "discussion-request"
    case turnFailure = "turn-failure"
}

struct AttentionNotice: Equatable {
    let kind: AttentionNoticeKind
    let reason: String
}

extension ConversationMessage {
    func echoesUsageLimit(of notice: ConversationMessage, summary: TurnFailureSummary) -> Bool {
        guard role == .assistant || role == .error,
              turnNumber == nil || notice.turnNumber == nil || turnNumber == notice.turnNumber,
              toolCalls.isEmpty, toolResults.isEmpty, error == nil,
              !contentBlocks.isEmpty, contentBlocks.allSatisfy({ $0.type == .text }),
              let message = summary.message, message != summary.category.fallbackMessage else {
            return false
        }
        let text = joinedTextContent
        return !text.isEmpty && (text == message || text == summary.rawDetails)
    }

    var attentionNotice: AttentionNotice? {
        guard role == .system,
              let kindValue = contentBlocks.first?.resolvedMetadata["kind"]?.value as? String,
              let kind = AttentionNoticeKind(rawValue: kindValue) else {
            return nil
        }
        return AttentionNotice(kind: kind, reason: joinedTextContent)
    }

    var joinedTextContent: String {
        contentBlocks
            .filter { $0.type == .text }
            .compactMap { $0.resolvedText }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
