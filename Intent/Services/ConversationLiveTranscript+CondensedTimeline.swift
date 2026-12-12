import Foundation

extension ConversationLiveTranscript {
    var supportsCondensedTimeline: Bool {
        connectionManager.capabilities.supportsCondensedTimeline
    }

    var isCondensedTimelineEnabled: Bool {
        condensed.viewMode == .condensed
    }

    var shouldSubscribeCondensed: Bool {
        supportsCondensedTimeline && isCondensedTimelineEnabled
    }

    var usesCondensedTimeline: Bool {
        condensed.activeTimelineMode == .condensed
    }

    var hasTranscriptContent: Bool {
        usesCondensedTimeline ? !condensed.items.isEmpty : !messages.isEmpty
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

    func appendOptimisticMessage(_ message: ConversationMessage) {
        messages.removeAll { $0.id == message.id }
        messages.append(message)
        guard usesCondensedTimeline else { return }
        let liveId = "live-\(message.id)"
        condensed.state.items.removeAll { item in
            if case .request(let request) = item {
                return request.id == liveId || request.message.id == message.id
            }
            return false
        }
        let nextSeq = (condensed.state.latestEndSeq ?? -1) + 1
        condensed.state.items.append(.request(CondensedRequestItem(
            id: liveId,
            startSeq: nextSeq,
            endSeq: nextSeq,
            message: message,
            fromAgent: false
        )))
    }

    func removeOptimisticMessage(id messageId: String) {
        messages.removeAll { $0.id == messageId }
        guard usesCondensedTimeline else { return }
        let liveId = "live-\(messageId)"
        condensed.state.items.removeAll { item in
            if case .request(let request) = item {
                return request.id == liveId || request.message.id == messageId
            }
            return false
        }
    }

    func applyCondensedSnapshot(_ push: SubscriptionPush, snapshot: CondensedTimelineSnapshot) {
        let interval = ConversationTrace.begin("ChatSnapshotApply", "\(traceContext) seq=\(push.seq)")
        var accepted = false
        defer { ConversationTrace.end("ChatSnapshotApply", interval, "\(traceContext) accepted=\(accepted)") }
        if snapshot.items.isEmpty {
            guard shouldAcceptSnapshot([], resumed: snapshot.resumed) else { return }
        } else {
            emptySnapshotRecoveryAttempts = 0
        }
        chatChannel = .live
        condensed.activeTimelineMode = .condensed
        incrementalDeltas = snapshot.deltaEncoding == "incremental"
        snapshotPending = false
        chatExpectedSeq = push.seq + 1
        liveStateVersion &+= 1
        resetBackoff()
        invalidateOlderMessagesLoad()
        let isResumedSplice = snapshot.resumed && condensed.state.prevToken == nil && !condensed.state.items.isEmpty
        condensed.invalidateCaches(fromSeq: isResumedSplice ? snapshot.replaceFromSeq : nil)
        CondensedTimelineReconciler.applySnapshot(snapshot, to: &condensed.state)
        syncCondensedProjection(discardingHydratedText: true)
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
        condensed.invalidateCaches(fromSeq: delta.replaceFromSeq)
        syncCondensedProjection(discardingHydratedText: true)
        let hasInFlight = condensed.state.items.contains { $0.isStreaming }
        isStreaming = hasInFlight || delta.turnInFlight
        if !isStreaming { streamingUpdateCount = 0 }
        onAuthoritativeMessages?(messages, true)
        onTranscriptReplaced?()
    }

    func applyCondensedLiveDelta(_ delta: SubscriptionPush.DeltaPayload) {
        liveStateVersion &+= 1
        let entities = delta.chatBlocks ?? SubscriptionPush.ChatBlockEntity.decodeAll(delta.added + delta.updated)
        for entity in entities where entity.textDelta == nil || incrementalDeltas {
            discardHydratedText(entity.block, messageId: entity.messageId)
        }
        let outcome = CondensedTimelineReconciler.applyLiveBlocks(
            entities,
            removedIds: delta.removedIds,
            incrementalDeltas: incrementalDeltas,
            to: &condensed.state,
            fallbackTimestamp: currentTimestampString()
        )
        syncCondensedProjection(discardingHydratedText: false)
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
        syncCondensedProjection(discardingHydratedText: false)
        onTranscriptReplaced?()
        return "accepted"
    }

    func syncCondensedProjection(discardingHydratedText: Bool) {
        messages = condensed.state.flattenedMessages
        if discardingHydratedText {
            discardHydratedText(in: messages)
        }
        remergeHydratedBlocks()
        olderMessagesCursor = condensed.state.nextToken
        isTruncated = condensed.state.hasOlder
        totalMessageCount = condensed.state.totalMessages
    }
}
