import Foundation
import Observation

@MainActor
@Observable
final class CondensedTimelineController {
    enum ViewMode: Equatable {
        case condensed
        case raw
    }

    enum LoadStatus: Equatable {
        case failed(String)
        case idle
        case loading
    }

    struct GroupHeadersState: Equatable {
        var sections: [CondensedUpdateHeader] = []
        var totalSections = 0
        var nextToken: String?
        var status: LoadStatus = .idle
    }

    struct GroupMessagesState: Equatable {
        var messages: [ConversationMessage] = []
        var nextToken: String?
        var status: LoadStatus = .idle
    }

    private struct GroupRangeRequest {
        let agentId: String
        let workspaceId: String?
        let startSeq: Int
        let endSeq: Int
        let rangeKey: String
        let nextToken: String?
    }

    var viewMode: ViewMode = .condensed
    var state = CondensedTimelineReconciler.State()
    var groupHeadersByKey: [String: GroupHeadersState] = [:]
    var groupMessagesByKey: [String: GroupMessagesState] = [:]
    var expandedGroupKeys: Set<String> = []
    var expandedRangeKeys: Set<String> = []
    @ObservationIgnored var cacheGeneration = 0

    var items: [CondensedTimelineItem] { state.items }
    var hasOlder: Bool { state.hasOlder }
    var nextToken: String? { state.nextToken }
    var latestEndSeq: Int? { state.latestEndSeq }

    func resetData() {
        cacheGeneration &+= 1
        state = CondensedTimelineReconciler.State()
        groupHeadersByKey = [:]
        groupMessagesByKey = [:]
        expandedGroupKeys = []
        expandedRangeKeys = []
    }

    func toggleGroup(
        _ item: CondensedUpdatesItem,
        agentId: String,
        workspaceId: String?,
        commands: ConversationCommands
    ) async {
        let key = item.rangeKey
        if expandedGroupKeys.contains(key) {
            expandedGroupKeys.remove(key)
            return
        }
        expandedGroupKeys.insert(key)
        if let existing = groupHeadersByKey[key], !existing.sections.isEmpty || existing.status == .loading {
            return
        }
        if let single = item.singleSection, item.visibleUpdateCount == 1 {
            groupHeadersByKey[key] = GroupHeadersState(
                sections: [single],
                totalSections: 1,
                nextToken: nil,
                status: .idle
            )
            return
        }
        let request = GroupRangeRequest(
            agentId: agentId,
            workspaceId: workspaceId,
            startSeq: item.startSeq,
            endSeq: item.endSeq,
            rangeKey: key,
            nextToken: nil
        )
        await loadGroupHeaders(request, commands: commands)
    }

    func loadMoreGroupHeaders(
        _ item: CondensedUpdatesItem,
        agentId: String,
        workspaceId: String?,
        commands: ConversationCommands
    ) async {
        let key = item.rangeKey
        guard let existing = groupHeadersByKey[key],
              existing.status != .loading,
              let token = existing.nextToken else { return }
        let request = GroupRangeRequest(
            agentId: agentId,
            workspaceId: workspaceId,
            startSeq: item.startSeq,
            endSeq: item.endSeq,
            rangeKey: key,
            nextToken: token
        )
        await loadGroupHeaders(request, commands: commands)
    }

    func toggleRangeMessages(
        startSeq: Int,
        endSeq: Int,
        agentId: String,
        workspaceId: String?,
        commands: ConversationCommands
    ) async {
        let key = "\(startSeq)-\(endSeq)"
        if expandedRangeKeys.contains(key) {
            expandedRangeKeys.remove(key)
            return
        }
        expandedRangeKeys.insert(key)
        if let existing = groupMessagesByKey[key], !existing.messages.isEmpty || existing.status == .loading {
            return
        }
        let request = GroupRangeRequest(
            agentId: agentId,
            workspaceId: workspaceId,
            startSeq: startSeq,
            endSeq: endSeq,
            rangeKey: key,
            nextToken: nil
        )
        await loadGroupMessages(request, commands: commands)
    }

    func loadMoreRangeMessages(
        startSeq: Int,
        endSeq: Int,
        agentId: String,
        workspaceId: String?,
        commands: ConversationCommands
    ) async {
        let key = "\(startSeq)-\(endSeq)"
        guard let existing = groupMessagesByKey[key],
              existing.status != .loading,
              let token = existing.nextToken else { return }
        let request = GroupRangeRequest(
            agentId: agentId,
            workspaceId: workspaceId,
            startSeq: startSeq,
            endSeq: endSeq,
            rangeKey: key,
            nextToken: token
        )
        await loadGroupMessages(request, commands: commands)
    }

    private func loadGroupHeaders(_ request: GroupRangeRequest, commands: ConversationCommands) async {
        let generation = cacheGeneration
        var current = groupHeadersByKey[request.rangeKey] ?? GroupHeadersState()
        current.status = .loading
        groupHeadersByKey[request.rangeKey] = current
        do {
            let page = try await commands.fetchCondensedGroupHeaders(
                agentId: request.agentId,
                startSeq: request.startSeq,
                endSeq: request.endSeq,
                workspaceId: request.workspaceId,
                nextToken: request.nextToken
            )
            guard generation == cacheGeneration, !Task.isCancelled else { return }
            var updated = groupHeadersByKey[request.rangeKey] ?? GroupHeadersState()
            if request.nextToken == nil {
                updated.sections = page.sections
            } else {
                var seen = Set(updated.sections.map(\.id))
                updated.sections.append(contentsOf: page.sections.filter { seen.insert($0.id).inserted })
            }
            updated.totalSections = page.totalSections
            updated.nextToken = page.nextToken
            updated.status = .idle
            groupHeadersByKey[request.rangeKey] = updated
        } catch {
            guard generation == cacheGeneration, !Task.isCancelled else { return }
            var failed = groupHeadersByKey[request.rangeKey] ?? GroupHeadersState()
            failed.status = .failed("Could not load updates. Tap to retry.")
            groupHeadersByKey[request.rangeKey] = failed
        }
    }

    private func loadGroupMessages(_ request: GroupRangeRequest, commands: ConversationCommands) async {
        let generation = cacheGeneration
        var current = groupMessagesByKey[request.rangeKey] ?? GroupMessagesState()
        current.status = .loading
        groupMessagesByKey[request.rangeKey] = current
        do {
            let page = try await commands.fetchCondensedGroupMessages(
                agentId: request.agentId,
                startSeq: request.startSeq,
                endSeq: request.endSeq,
                workspaceId: request.workspaceId,
                nextToken: request.nextToken
            )
            guard generation == cacheGeneration, !Task.isCancelled else { return }
            var updated = groupMessagesByKey[request.rangeKey] ?? GroupMessagesState()
            if request.nextToken == nil {
                updated.messages = page.messages
            } else {
                var seen = Set(updated.messages.map(\.id))
                updated.messages.append(contentsOf: page.messages.filter { seen.insert($0.id).inserted })
            }
            updated.nextToken = page.nextToken
            updated.status = .idle
            groupMessagesByKey[request.rangeKey] = updated
        } catch {
            guard generation == cacheGeneration, !Task.isCancelled else { return }
            var failed = groupMessagesByKey[request.rangeKey] ?? GroupMessagesState()
            failed.status = .failed("Could not load messages. Tap to retry.")
            groupMessagesByKey[request.rangeKey] = failed
        }
    }
}
