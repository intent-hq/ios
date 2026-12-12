import Foundation

extension ConversationLiveTranscript {
    var supportsCondensedTimeline: Bool {
        connectionManager.capabilities.supportsCondensedTimeline
    }

    var isCondensedTimelineEnabled: Bool {
        condensed.viewMode == .condensed
    }

    var usesCondensedTimeline: Bool {
        supportsCondensedTimeline && isCondensedTimelineEnabled
    }

    var condensedItems: [CondensedTimelineItem] {
        condensed.items
    }

    func setCondensedTimelineEnabled(_ enabled: Bool) async {
        let target: CondensedTimelineController.ViewMode = enabled ? .condensed : .raw
        guard condensed.viewMode != target else { return }
        condensed.viewMode = target
        guard supportsCondensedTimeline, let agentId else { return }
        condensed.resetData()
        resetOlderHistory()
        messages = []
        await subscribe(agentId: agentId, workspaceId: workspaceId)
    }

    func applyCondensedSnapshot(_ push: SubscriptionPush, snapshot: CondensedTimelineSnapshot) {
        let interval = ConversationTrace.begin("ChatSnapshotApply", "\(traceContext) seq=\(push.seq)")
        var accepted = false
        defer { ConversationTrace.end("ChatSnapshotApply", interval, "\(traceContext) accepted=\(accepted)") }
        let flattened = snapshot.items.flatMap(\.allMessages)
        let snapshotHasContent = !snapshot.items.isEmpty
        if !snapshotHasContent {
            guard shouldAcceptSnapshot([], resumed: snapshot.resumed) else { return }
        } else {
            emptySnapshotRecoveryAttempts = 0
        }
        _ = flattened
        chatChannel = .live
        incrementalDeltas = snapshot.deltaEncoding == "incremental"
        snapshotPending = false
        chatExpectedSeq = push.seq + 1
        liveStateVersion &+= 1
        resetBackoff()
        invalidateOlderMessagesLoad()
        CondensedTimelineReconciler.applySnapshot(snapshot, to: &condensed.state)
        syncCondensedProjection()
        let hasInFlight = condensed.state.items.contains { $0.isStreaming }
        isStreaming = hasInFlight || snapshot.isResponding || snapshot.turnInFlight
        isLoading = false
        accepted = true
        resumeSnapshotWaiters()
        onAuthoritativeMessages?(messages, true)
        onTranscriptReplaced?()
    }

    func applyCondensedTimelineDelta(_ delta: CondensedTimelineDelta) {
        liveStateVersion &+= 1
        guard CondensedTimelineReconciler.applyTimelineDelta(delta, to: &condensed.state) else { return }
        syncCondensedProjection()
        let hasInFlight = condensed.state.items.contains { $0.isStreaming }
        isStreaming = hasInFlight || delta.turnInFlight
        if !isStreaming { streamingUpdateCount = 0 }
        onAuthoritativeMessages?(messages, true)
        onTranscriptReplaced?()
    }

    func applyCondensedLiveDelta(_ delta: SubscriptionPush.DeltaPayload) {
        liveStateVersion &+= 1
        let entities = delta.chatBlocks ?? SubscriptionPush.ChatBlockEntity.decodeAll(delta.added + delta.updated)
        let outcome = CondensedTimelineReconciler.applyLiveBlocks(
            entities,
            removedIds: delta.removedIds,
            incrementalDeltas: incrementalDeltas,
            to: &condensed.state,
            fallbackTimestamp: currentTimestampString()
        )
        syncCondensedProjection()
        if !entities.isEmpty || !delta.removedIds.isEmpty {
            emptySnapshotRecoveryAttempts = 0
        }
        if outcome.terminal {
            isStreaming = false
            streamingUpdateCount = 0
        } else if outcome.applied {
            isStreaming = true
            streamingUpdateCount += 1
        }
        onAuthoritativeMessages?(
            messages.filter { outcome.touchedUserMessageIds.contains($0.id) && $0.role == .user },
            outcome.applied || outcome.terminal
        )
        onTranscriptReplaced?()
    }

    func loadOlderCondensedMessages(
        using commands: ConversationCommands,
        agentId: String,
        cursor: String,
        generation: Int,
        beforePrepend: (() -> Void)?
    ) async throws -> String {
        let capturedEpoch = condensed.state.discardEpoch
        let page = try await commands.fetchCondensedTimeline(
            agentId: agentId,
            workspaceId: workspaceId,
            nextToken: cursor
        )
        guard !Task.isCancelled, generation == olderHistoryGeneration else { return "rejected" }
        guard let inserted = CondensedTimelineReconciler.prependOlderPage(
            page,
            expectedToken: cursor,
            capturedEpoch: capturedEpoch,
            to: &condensed.state
        ) else {
            return "rejected"
        }
        if inserted > 0 { beforePrepend?() }
        syncCondensedProjection()
        onTranscriptReplaced?()
        return "accepted"
    }

    func syncCondensedProjection() {
        messages = condensed.state.flattenedMessages
        discardHydratedText(in: messages)
        remergeHydratedBlocks()
        olderMessagesCursor = condensed.state.nextToken
        isTruncated = condensed.state.hasOlder
        totalMessageCount = condensed.state.totalMessages
    }
}
