#if os(iOS)
import Foundation

enum AgentActivityContent {
    struct Entry {
        let connectionId: UUID
        let workspace: Workspace
    }

    struct Result {
        let state: AgentActivityAttributes.ContentState
        let runningKeys: Set<String>
    }

    static let maxRows = 3

    static func make(from entries: [Entry], now: Date) -> Result {
        let rows: [AgentActivityRow] = entries.compactMap { entry in
            let workspace = entry.workspace
            guard hasRunningAgents(workspace) else { return nil }
            let activeAgents = workspace.agentSummaryAgents.filter { $0.isStreaming || $0.isResponding }
            let unmutedActive = activeAgents.filter { !$0.notificationsMuted }
            if !activeAgents.isEmpty, unmutedActive.isEmpty { return nil }
            let agent = unmutedActive.first { $0.isTopLevel } ?? unmutedActive.first
            return AgentActivityRow(
                connectionId: entry.connectionId,
                workspaceId: workspace.id,
                title: workspace.title,
                detail: workspace.statusMessage.flatMap { $0.isEmpty ? nil : $0 },
                agentId: agent?.id,
                agentName: agent?.name
            )
        }
        return Result(
            state: AgentActivityAttributes.ContentState(
                rows: Array(rows.prefix(maxRows)),
                runningCount: rows.count,
                updatedAt: now.timeIntervalSince1970
            ),
            runningKeys: Set(rows.map(\.id))
        )
    }
}
#endif
