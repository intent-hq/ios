import Foundation

nonisolated enum IntentAppLink: Equatable {
    case agent(workspaceId: String?, agentId: String, messageId: String?)
    case workspace(id: String)

    private static let workspaceSegmentCount = 2
    private static let shortAgentSegmentCount = 2
    private static let qualifiedAgentSegmentCount = 3
    private static let shortMessageSegmentCount = 4
    private static let qualifiedMessageSegmentCount = 5
    private static let qualifiedAgentIdIndex = 2
    private static let shortMessageKindIndex = 2
    private static let shortMessageIdIndex = 3
    private static let qualifiedMessageKindIndex = 3
    private static let qualifiedMessageIdIndex = 4
    private static let nonAgentWorkspaceIds: Set<String> = ["file", "new"]
    private static let reservedWorkspaceIds: Set<String> = ["__chief__", "new"]

    static func parse(_ url: URL) -> Self? {
        guard url.scheme?.lowercased() == "intent",
              url.host?.lowercased() == "local",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        let rawPath = components.percentEncodedPath
        guard rawPath.hasPrefix("/") else { return nil }
        var rawSegments = rawPath.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        if rawSegments.count > 1, rawSegments.last?.isEmpty == true {
            rawSegments.removeLast()
        }
        var segments: [String] = []
        segments.reserveCapacity(rawSegments.count)
        for raw in rawSegments {
            guard let decoded = Self.decodeSegment(raw) else { return nil }
            segments.append(decoded)
        }
        return Self.parse(segments: segments)
    }

    private static func parse(segments: [String]) -> Self? {
        if segments.count == Self.workspaceSegmentCount, segments[0] == "workspace" {
            let workspaceId = segments[1]
            guard !Self.reservedWorkspaceIds.contains(workspaceId) else { return nil }
            return .workspace(id: workspaceId)
        }
        if segments.count == Self.shortAgentSegmentCount, segments[0] == "agent" {
            return .agent(workspaceId: nil, agentId: segments[1], messageId: nil)
        }
        if segments.count == Self.qualifiedAgentSegmentCount, segments[1] == "agent" {
            guard !Self.nonAgentWorkspaceIds.contains(segments[0]) else { return nil }
            return .agent(
                workspaceId: segments[0],
                agentId: segments[Self.qualifiedAgentIdIndex],
                messageId: nil
            )
        }
        if segments.count == Self.shortMessageSegmentCount,
           segments[0] == "agent",
           segments[Self.shortMessageKindIndex] == "message" {
            return .agent(
                workspaceId: nil,
                agentId: segments[1],
                messageId: segments[Self.shortMessageIdIndex]
            )
        }
        if segments.count == Self.qualifiedMessageSegmentCount,
           segments[1] == "agent",
           segments[Self.qualifiedMessageKindIndex] == "message" {
            guard !Self.nonAgentWorkspaceIds.contains(segments[0]) else { return nil }
            return .agent(
                workspaceId: segments[0],
                agentId: segments[Self.qualifiedAgentIdIndex],
                messageId: segments[Self.qualifiedMessageIdIndex]
            )
        }
        return nil
    }

    private static func decodeSegment(_ raw: Substring) -> String? {
        guard let decoded = String(raw).removingPercentEncoding,
              !decoded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              decoded != ".",
              decoded != "..",
              !decoded.contains("/"),
              !decoded.contains("\\")
        else { return nil }
        return decoded
    }
}
