import Foundation

extension ConversationLiveTranscript {
    func loadOlderMessages(using commands: ConversationCommands, beforePrepend: (() -> Void)? = nil) async {
        guard !Task.isCancelled, !isLoadingOlderMessages,
              let agentId, let cursor = olderMessagesCursor else { return }
        let generation = olderHistoryGeneration
        isLoadingOlderMessages = true
        olderMessagesError = nil
        let interval = ConversationTrace.begin("OlderMessagesFetch", "\(traceContext) historyGeneration=\(generation)")
        var outcome = "failed"
        defer {
            ConversationTrace.end("OlderMessagesFetch", interval, "\(traceContext) historyGeneration=\(generation) outcome=\(outcome)")
            if generation == olderHistoryGeneration { isLoadingOlderMessages = false }
        }
        do {
            if usesCondensedTimeline {
                outcome = try await loadOlderCondensedMessages(
                    using: commands,
                    agentId: agentId,
                    cursor: cursor,
                    generation: generation,
                    beforePrepend: beforePrepend
                )
                return
            }
            let page = try await commands.fetchOlderMessages(
                agentId: agentId, workspaceId: workspaceId, nextToken: cursor
            )
            traceEvent("OlderMessagesResponse", "historyGeneration=\(generation) messages=\(page.messages.count) hasNext=\(page.nextToken != nil)")
            guard !Task.isCancelled, generation == olderHistoryGeneration else {
                outcome = "rejected"
                traceEvent("OlderMessagesRejected", "reason=cancelled_or_superseded historyGeneration=\(generation)")
                return
            }
            var residentIds = Set(messages.map(\.id))
            let older = page.messages.filter { residentIds.insert($0.id).inserted }
            if !older.isEmpty { beforePrepend?() }
            messages.insert(contentsOf: older, at: 0)
            remergeHydratedBlocks()
            olderMessagesCursor = page.nextToken
            isTruncated = hasOlderMessages
            outcome = "accepted"
            traceEvent("OlderMessagesAccepted", "received=\(page.messages.count) inserted=\(older.count) resident=\(messages.count)")
            onTranscriptReplaced?()
        } catch {
            traceEvent("OlderMessagesFailed", "historyGeneration=\(generation) cancelled=\(Task.isCancelled)")
            guard !Task.isCancelled, generation == olderHistoryGeneration else { return }
            olderMessagesError = "Could not load older messages. Please try again."
        }
    }

    func resetOlderHistory() {
        invalidateOlderMessagesLoad()
        olderMessagesCursor = nil
        olderHistorySeeded = false
    }

    func invalidateOlderMessagesLoad() {
        olderHistoryGeneration &+= 1
        isLoadingOlderMessages = false
        olderMessagesError = nil
    }

    func replaceHistory(with incoming: [ConversationMessage], metadata: [String: Any]) {
        invalidateOlderMessagesLoad()
        if olderHistorySeeded, metadata["resumed"] as? Bool == true {
            let replacements = Dictionary(incoming.map { ($0.id, $0) }) { _, last in last }
            var seen = Set(messages.map(\.id))
            messages = messages.map { replacements[$0.id] ?? $0 }
                + incoming.filter { seen.insert($0.id).inserted }
        } else if olderHistorySeeded, let firstId = incoming.first?.id,
                  let overlap = messages.firstIndex(where: { $0.id == firstId }), overlap > 0 {
            let incomingIds = Set(incoming.map(\.id))
            messages = messages[..<overlap].filter { !incomingIds.contains($0.id) } + incoming
        } else {
            messages = incoming
            olderMessagesCursor = metadata["nextToken"] as? String
            isTruncated = metadata["truncated"] as? Bool ?? false
        }
        olderHistorySeeded = true
    }
}
