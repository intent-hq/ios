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
        metadata: [String: AnyCodable]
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
        return Self(hidden: hidden, duration: turnDuration(metadata))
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
