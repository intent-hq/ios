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
    var activeTimelineMode: ViewMode = .raw
    var state = CondensedTimelineReconciler.State()
    var groupHeadersByKey: [String: GroupHeadersState] = [:]
    var groupMessagesByKey: [String: GroupMessagesState] = [:]
    var expandedGroupKeys: Set<String> = []
    var expandedRangeKeys: Set<String> = []
    @ObservationIgnored var cacheGeneration = 0
    @ObservationIgnored var tailReturnTask: Task<Bool, Never>?
    @ObservationIgnored var tailReturnToken: UUID?
    @ObservationIgnored private var headerRequestTokens: [String: UUID] = [:]
    @ObservationIgnored private var messageRequestTokens: [String: UUID] = [:]

    var items: [CondensedTimelineItem] { state.items }
    var visibleItems: [CondensedTimelineItem] { state.items.filter(\.isVisibleInTranscript) }
    var hasOlder: Bool { state.hasOlder }
    var nextToken: String? { state.nextToken }
    var isDetached: Bool { state.prevToken != nil }
    var latestSettledEndSeq: Int? { state.latestSettledEndSeq }

    func resetData() {
        tailReturnTask?.cancel()
        tailReturnTask = nil
        tailReturnToken = nil
        activeTimelineMode = .raw
        state = CondensedTimelineReconciler.State()
        invalidateCaches(fromSeq: nil)
    }

    func invalidateCaches(fromSeq: Int?) {
        guard let fromSeq else {
            cacheGeneration &+= 1
            headerRequestTokens = [:]
            messageRequestTokens = [:]
            groupHeadersByKey = [:]
            groupMessagesByKey = [:]
            expandedGroupKeys = []
            expandedRangeKeys = []
            return
        }
        let staleHeaderKeys = groupHeadersByKey.keys.filter { Self.rangeEndSeq(forKey: $0) >= fromSeq }
        for key in staleHeaderKeys {
            groupHeadersByKey.removeValue(forKey: key)
            headerRequestTokens.removeValue(forKey: key)
        }
        expandedGroupKeys = expandedGroupKeys.filter { Self.rangeEndSeq(forKey: $0) < fromSeq }
        let staleMessageKeys = groupMessagesByKey.keys.filter { Self.rangeEndSeq(forKey: $0) >= fromSeq }
        for key in staleMessageKeys {
            groupMessagesByKey.removeValue(forKey: key)
            messageRequestTokens.removeValue(forKey: key)
        }
        expandedRangeKeys = expandedRangeKeys.filter { Self.rangeEndSeq(forKey: $0) < fromSeq }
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

    func retryGroupHeaders(
        _ item: CondensedUpdatesItem,
        agentId: String,
        workspaceId: String?,
        commands: ConversationCommands
    ) async {
        let key = item.rangeKey
        let existing = groupHeadersByKey[key]
        guard existing?.status != .loading else { return }
        expandedGroupKeys.insert(key)
        let request = GroupRangeRequest(
            agentId: agentId,
            workspaceId: workspaceId,
            startSeq: item.startSeq,
            endSeq: item.endSeq,
            rangeKey: key,
            nextToken: existing?.nextToken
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

    func retryRangeMessages(
        startSeq: Int,
        endSeq: Int,
        agentId: String,
        workspaceId: String?,
        commands: ConversationCommands
    ) async {
        let key = "\(startSeq)-\(endSeq)"
        let existing = groupMessagesByKey[key]
        guard existing?.status != .loading else { return }
        expandedRangeKeys.insert(key)
        let request = GroupRangeRequest(
            agentId: agentId,
            workspaceId: workspaceId,
            startSeq: startSeq,
            endSeq: endSeq,
            rangeKey: key,
            nextToken: existing?.nextToken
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
}

extension CondensedTimelineController {
    private func loadGroupHeaders(_ request: GroupRangeRequest, commands: ConversationCommands) async {
        let generation = cacheGeneration
        let token = UUID()
        headerRequestTokens[request.rangeKey] = token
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
            guard generation == cacheGeneration, headerRequestTokens[request.rangeKey] == token else { return }
            headerRequestTokens.removeValue(forKey: request.rangeKey)
            if Task.isCancelled {
                clearHeaderLoadingState(forKey: request.rangeKey)
                return
            }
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
            guard generation == cacheGeneration, headerRequestTokens[request.rangeKey] == token else { return }
            headerRequestTokens.removeValue(forKey: request.rangeKey)
            if Task.isCancelled || error is CancellationError {
                clearHeaderLoadingState(forKey: request.rangeKey)
                return
            }
            var failed = groupHeadersByKey[request.rangeKey] ?? GroupHeadersState()
            failed.status = .failed("Could not load updates. Tap to retry.")
            groupHeadersByKey[request.rangeKey] = failed
        }
    }

    private func loadGroupMessages(_ request: GroupRangeRequest, commands: ConversationCommands) async {
        let generation = cacheGeneration
        let token = UUID()
        messageRequestTokens[request.rangeKey] = token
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
            guard generation == cacheGeneration, messageRequestTokens[request.rangeKey] == token else { return }
            messageRequestTokens.removeValue(forKey: request.rangeKey)
            if Task.isCancelled {
                clearMessageLoadingState(forKey: request.rangeKey)
                return
            }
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
            guard generation == cacheGeneration, messageRequestTokens[request.rangeKey] == token else { return }
            messageRequestTokens.removeValue(forKey: request.rangeKey)
            if Task.isCancelled || error is CancellationError {
                clearMessageLoadingState(forKey: request.rangeKey)
                return
            }
            var failed = groupMessagesByKey[request.rangeKey] ?? GroupMessagesState()
            failed.status = .failed("Could not load messages. Tap to retry.")
            groupMessagesByKey[request.rangeKey] = failed
        }
    }

    private func clearHeaderLoadingState(forKey key: String) {
        guard var entry = groupHeadersByKey[key], entry.status == .loading else { return }
        if entry.sections.isEmpty {
            groupHeadersByKey.removeValue(forKey: key)
            expandedGroupKeys.remove(key)
        } else {
            entry.status = .idle
            groupHeadersByKey[key] = entry
        }
    }

    private func clearMessageLoadingState(forKey key: String) {
        guard var entry = groupMessagesByKey[key], entry.status == .loading else { return }
        if entry.messages.isEmpty {
            groupMessagesByKey.removeValue(forKey: key)
            expandedRangeKeys.remove(key)
        } else {
            entry.status = .idle
            groupMessagesByKey[key] = entry
        }
    }
}

extension CondensedTimelineController {
    func applyHydratedBlocks(_ hydratedBlocks: [String: ContentBlock]) {
        guard !hydratedBlocks.isEmpty else { return }
        for index in state.items.indices {
            if let patched = Self.patchItem(state.items[index], using: hydratedBlocks) {
                state.items[index] = patched
            }
        }
        for key in Array(groupMessagesByKey.keys) {
            guard var entry = groupMessagesByKey[key],
                  Self.patchMessages(&entry.messages, using: hydratedBlocks) else { continue }
            groupMessagesByKey[key] = entry
        }
    }

    private static func patchItem(
        _ item: CondensedTimelineItem,
        using hydratedBlocks: [String: ContentBlock]
    ) -> CondensedTimelineItem? {
        switch item {
        case .request(var request):
            return patchBlocks(in: &request.message, using: hydratedBlocks) ? .request(request) : nil
        case .reply(var reply):
            return patchMessages(&reply.messages, using: hydratedBlocks) ? .reply(reply) : nil
        case .updates(var updates):
            guard var live = updates.liveSection,
                  patchBlocks(in: &live.message, using: hydratedBlocks) else { return nil }
            updates.liveSection = live
            return .updates(updates)
        case .notice(let notice):
            var message = notice.message
            guard patchBlocks(in: &message, using: hydratedBlocks) else { return nil }
            return .notice(CondensedNoticeItem(
                id: notice.id,
                startSeq: notice.startSeq,
                endSeq: notice.endSeq,
                noticeKind: notice.noticeKind,
                message: message,
                failureRun: notice.failureRun
            ))
        }
    }

    private static func patchMessages(
        _ messages: inout [ConversationMessage],
        using hydratedBlocks: [String: ContentBlock]
    ) -> Bool {
        var changed = false
        for index in messages.indices where patchBlocks(in: &messages[index], using: hydratedBlocks) {
            changed = true
        }
        return changed
    }

    private static func rangeEndSeq(forKey key: String) -> Int {
        guard let dash = key.lastIndex(of: "-"),
              let endSeq = Int(key[key.index(after: dash)...]) else { return Int.max }
        return endSeq
    }

    private static func patchBlocks(
        in message: inout ConversationMessage,
        using hydratedBlocks: [String: ContentBlock]
    ) -> Bool {
        var blocks = message.contentBlocks
        guard !blocks.isEmpty else { return false }
        var changed = false
        for blockIndex in blocks.indices {
            let key = ConversationLiveTranscript.hydratedBlockKey(
                messageId: message.id,
                blockId: blocks[blockIndex].id
            )
            if let hydrated = hydratedBlocks[key], blocks[blockIndex] != hydrated {
                blocks[blockIndex] = hydrated
                changed = true
            }
        }
        if changed { message.contentBlocks = blocks }
        return changed
    }
}
