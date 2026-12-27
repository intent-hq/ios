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
        usesCondensedTimeline ? !condensed.visibleItems.isEmpty : !messages.isEmpty
    }

    var condensedItems: [CondensedTimelineItem] {
        condensed.items
    }

    var visibleCondensedItems: [CondensedTimelineItem] {
        condensed.visibleItems
    }

    var isCondensedDetached: Bool {
        usesCondensedTimeline && condensed.isDetached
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
        guard usesCondensedTimeline, !condensed.isDetached else { return }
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
        let wasDetached = condensed.state.prevToken != nil && !condensed.state.items.isEmpty
        if wasDetached {
            CondensedTimelineReconciler.applySnapshot(snapshot, to: &condensed.state)
            totalMessageCount = condensed.state.totalMessages
            isStreaming = snapshot.isResponding || snapshot.turnInFlight
            isLoading = false
            accepted = true
            resumeSnapshotWaiters()
            return
        }
        let isResumedSplice = snapshot.resumed && condensed.state.prevToken == nil && !condensed.state.items.isEmpty
        condensed.invalidateCaches(fromSeq: isResumedSplice ? snapshot.replaceFromSeq : nil)
        CondensedTimelineReconciler.applySnapshot(snapshot, to: &condensed.state)
        syncCondensedProjection(
            discardingHydratedTextIn: isResumedSplice
                ? snapshot.items.flatMap(\.allMessages)
                : condensed.state.flattenedMessages
        )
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
        syncCondensedProjection(discardingHydratedTextIn: delta.items.flatMap(\.allMessages))
        let hasInFlight = condensed.state.items.contains { $0.isStreaming }
        isStreaming = hasInFlight || delta.turnInFlight
        if !isStreaming { streamingUpdateCount = 0 }
        onAuthoritativeMessages?(messages, true)
        onTranscriptReplaced?()
    }

    func applyCondensedLiveDelta(_ delta: SubscriptionPush.DeltaPayload) {
        liveStateVersion &+= 1
        guard condensed.state.prevToken == nil else { return }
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
        syncCondensedProjection(discardingHydratedTextIn: [])
        if !entities.isEmpty || !delta.removedIds.isEmpty {
            emptySnapshotRecoveryAttempts = 0
        }
        if outcome.sawSteer {
            isStreaming = true
            streamingUpdateCount += 1
        } else if outcome.terminal {
            isStreaming = condensed.state.items.contains { $0.isStreaming }
            if !isStreaming { streamingUpdateCount = 0 }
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

    func returnToCondensedTail(using commands: ConversationCommands) async -> Bool {
        guard usesCondensedTimeline, let agentId else { return false }
        if let inFlight = condensed.tailReturnTask {
            return await inFlight.value
        }
        let expectedBinding = bindingGeneration
        let expectedWorkspaceId = workspaceId
        let token = UUID()
        condensed.tailReturnToken = token
        let task = Task<Bool, Never> { @MainActor [weak self] in
            guard let self else { return false }
            defer {
                if condensed.tailReturnToken == token {
                    condensed.tailReturnTask = nil
                    condensed.tailReturnToken = nil
                }
            }
            do {
                let page = try await commands.fetchCondensedTimeline(
                    agentId: agentId,
                    workspaceId: expectedWorkspaceId,
                    nextToken: nil,
                    includeInProgress: true
                )
                guard !Task.isCancelled, bindingGeneration == expectedBinding else { return false }
                invalidateOlderMessagesLoad()
                condensed.invalidateCaches(fromSeq: nil)
                CondensedTimelineReconciler.applyTailPage(page, to: &condensed.state)
                syncCondensedProjection(discardingHydratedTextIn: condensed.state.flattenedMessages)
                let hasInFlight = condensed.state.items.contains { $0.isStreaming }
                isStreaming = hasInFlight || page.turnInFlight
                onAuthoritativeMessages?(messages, true)
                onTranscriptReplaced?()
                return true
            } catch {
                AppLog.conversation.warning("[ConversationStore] Return to condensed tail failed: \(error)")
                return false
            }
        }
        condensed.tailReturnTask = task
        return await task.value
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
        if CondensedTimelineReconciler.willPrependOlderPage(
            page,
            expectedToken: cursor,
            capturedEpoch: capturedEpoch,
            state: condensed.state
        ) {
            beforePrepend?()
        }
        guard CondensedTimelineReconciler.prependOlderPage(
            page,
            expectedToken: cursor,
            capturedEpoch: capturedEpoch,
            to: &condensed.state
        ) != nil else {
            return "rejected"
        }
        syncCondensedProjection(discardingHydratedTextIn: [])
        onTranscriptReplaced?()
        return "accepted"
    }

    func syncCondensedProjection(discardingHydratedTextIn incomingMessages: [ConversationMessage] = []) {
        messages = condensed.state.flattenedMessages
        if !incomingMessages.isEmpty {
            discardHydratedText(in: incomingMessages)
        }
        remergeHydratedBlocks()
        olderMessagesCursor = condensed.state.nextToken
        isTruncated = condensed.state.hasOlder
        totalMessageCount = condensed.state.totalMessages
    }
}
