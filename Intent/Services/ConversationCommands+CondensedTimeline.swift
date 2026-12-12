import Foundation

extension ConversationCommands {
    private static let defaultCondensedPageLimit = 20
    private static let defaultCondensedGroupLimit = 50

    func fetchCondensedTimeline(
        agentId: String,
        workspaceId: String? = nil,
        limit: Int = defaultCondensedPageLimit,
        nextToken: String? = nil,
        aroundMessageId: String? = nil,
        aroundSeq: Int? = nil,
        includeInProgress: Bool = false
    ) async throws -> CondensedTimelinePage {
        var params: [String: Any] = [
            "agentId": agentId,
            "limit": limit
        ]
        if let workspaceId { params["workspaceId"] = workspaceId }
        if let nextToken { params["nextToken"] = nextToken }
        if let aroundMessageId { params["aroundMessageId"] = aroundMessageId }
        if let aroundSeq { params["aroundSeq"] = aroundSeq }
        if includeInProgress { params["includeInProgress"] = true }
        let result = try await connectionManager.request("agent.getCondensedTimeline", params: params)
        guard let response = result as? [String: Any],
              let page = CondensedTimelineParser.parsePage(response) else {
            throw URLError(.cannotParseResponse)
        }
        return page
    }

    func fetchCondensedGroupHeaders(
        agentId: String,
        startSeq: Int,
        endSeq: Int,
        workspaceId: String? = nil,
        limit: Int = defaultCondensedGroupLimit,
        nextToken: String? = nil,
        aroundMessageId: String? = nil,
        includeBookkeeping: Bool = false
    ) async throws -> CondensedGroupHeadersPage {
        var params: [String: Any] = [
            "agentId": agentId,
            "startSeq": startSeq,
            "endSeq": endSeq,
            "detail": "headers",
            "limit": limit
        ]
        if let workspaceId { params["workspaceId"] = workspaceId }
        if let nextToken { params["nextToken"] = nextToken }
        if let aroundMessageId { params["aroundMessageId"] = aroundMessageId }
        if includeBookkeeping { params["includeBookkeeping"] = true }
        let result = try await connectionManager.request("agent.getCondensedGroup", params: params)
        guard let response = result as? [String: Any],
              let page = CondensedTimelineParser.parseGroupHeadersPage(response) else {
            throw URLError(.cannotParseResponse)
        }
        return page
    }

    func fetchCondensedGroupMessages(
        agentId: String,
        startSeq: Int,
        endSeq: Int,
        workspaceId: String? = nil,
        limit: Int = defaultCondensedGroupLimit,
        nextToken: String? = nil
    ) async throws -> CondensedGroupMessagesPage {
        var params: [String: Any] = [
            "agentId": agentId,
            "startSeq": startSeq,
            "endSeq": endSeq,
            "detail": "messages",
            "limit": limit
        ]
        if let workspaceId { params["workspaceId"] = workspaceId }
        if let nextToken { params["nextToken"] = nextToken }
        let result = try await connectionManager.request("agent.getCondensedGroup", params: params)
        guard let response = result as? [String: Any],
              let page = CondensedTimelineParser.parseGroupMessagesPage(response) else {
            throw URLError(.cannotParseResponse)
        }
        return page
    }
}
