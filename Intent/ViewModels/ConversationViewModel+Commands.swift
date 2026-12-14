import Foundation

extension ConversationViewModel {
    var messages: [ConversationMessage] { store.messages }

    var filteredMessages: [ConversationMessage] {
        store.liveTranscript.visibleMessages
    }
    var supportsCondensedTimeline: Bool { store.supportsCondensedTimeline }
    var isCondensedTimelineEnabled: Bool { store.isCondensedTimelineEnabled }
    var usesCondensedTimeline: Bool { store.usesCondensedTimeline }
    var condensedItems: [CondensedTimelineItem] { store.condensedItems }
    var visibleCondensedItems: [CondensedTimelineItem] { store.visibleCondensedItems }
    var isCondensedDetached: Bool { store.isCondensedDetached }
    var condensedController: CondensedTimelineController { store.condensedController }
    var hasTranscriptContent: Bool {
        usesCondensedTimeline ? !visibleCondensedItems.isEmpty : !filteredMessages.isEmpty
    }
    var transcriptRowIDs: [String] {
        usesCondensedTimeline ? visibleCondensedItems.map(\.id) : filteredMessages.map(\.id)
    }
    var filteredMessageIDs: Set<String> {
        usesCondensedTimeline ? Set(visibleCondensedItems.map(\.id)) : store.liveTranscript.messageIDs
    }
    var newMessagesDividerRowId: String? {
        guard let anchor = newMessagesDividerAnchorId else { return nil }
        guard usesCondensedTimeline else { return anchor }
        let items = visibleCondensedItems
        guard let index = items.firstIndex(where: { item in
            item.id == anchor || item.dividerAnchorCandidateIds.contains(anchor)
        }), index < items.count - 1 else {
            return nil
        }
        return items[index].id
    }
    var tailMessageForViewportClaim: ConversationMessage? {
        guard usesCondensedTimeline else { return filteredMessages.last }
        if case .request(let request) = visibleCondensedItems.last {
            return request.message
        }
        return nil
    }
    var isStreaming: Bool { store.isStreaming }
    var isLoading: Bool { store.isLoading }
    var showsLoadingState: Bool {
        !agentNotFound && !hasTranscriptContent && (isLoading || !store.liveTranscript.chatSeeded)
    }
    var loadingStage: ConversationLiveTranscript.LoadingStage { store.loadingStage }

    func returnToCondensedTail() async -> Bool {
        await store.returnToCondensedTail()
    }

    func setCondensedTimelineEnabled(_ enabled: Bool) async {
        await store.setCondensedTimelineEnabled(enabled)
    }

    func toggleCondensedGroup(_ item: CondensedUpdatesItem) async {
        await store.toggleCondensedGroup(item)
    }

    func retryCondensedGroupHeaders(_ item: CondensedUpdatesItem) async {
        await store.retryCondensedGroupHeaders(item)
    }

    func loadMoreCondensedGroupHeaders(_ item: CondensedUpdatesItem) async {
        await store.loadMoreCondensedGroupHeaders(item)
    }

    func toggleCondensedRange(startSeq: Int, endSeq: Int) async {
        await store.toggleCondensedRange(startSeq: startSeq, endSeq: endSeq)
    }

    func retryCondensedRange(startSeq: Int, endSeq: Int) async {
        await store.retryCondensedRange(startSeq: startSeq, endSeq: endSeq)
    }

    func loadMoreCondensedRange(startSeq: Int, endSeq: Int) async {
        await store.loadMoreCondensedRange(startSeq: startSeq, endSeq: endSeq)
    }

    func retryNow() async {
        await store.retryNow()
    }

    var queuedMessages: [QueuedMessage] {
        store.queuedMessages.filter { $0.isUserMessage }
    }

    func teardownLiveStores() {
        optionsStore.releaseCatalogs(consumer: conversationConsumer)
        liveStoreActivationGeneration &+= 1
        activeLiveStoreActivation = nil
        loadTask?.cancel()
        loadTask = nil
        if let detailConsumer { agentDetails.release(agentId: agentId, consumer: detailConsumer) }
        detailConsumer = nil
        if let streamingObserverId { store.streamingObservers[streamingObserverId] = nil }
        streamingObserverId = nil
        store.entryObservers[conversationConsumer] = nil
        store.releaseConversation(conversationConsumer)
        hookStore.deactivate()
        monitoredPrStore.deactivate()
        deactivateScriptMonitors()
    }

    func cancelWait() async {
        await store.cancelSubscriptions(agentId: agentId, workspaceId: workspaceId)
    }

    func sendSuggestedPrompt(_ prompt: String) async {
        do {
            try await store.sendMessage(agentId: agentId, content: prompt, workspaceId: workspaceId)
        } catch {
            AppLog.conversation.error("[ConversationViewModel] Send suggested prompt failed: \(error)")
        }
    }

    func stopStreaming() async {
        await store.stopStreaming(agentId: agentId)
    }

    // MARK: - Queue management

    func editQueuedMessage(messageId: String, content: String) async {
        do {
            try await store.editQueuedMessage(agentId: agentId, messageId: messageId, content: content)
        } catch {
            AppLog.conversation.error("[ConversationViewModel] Edit queued message failed: \(error)")
        }
    }

    func removeQueuedMessage(messageId: String) async {
        do {
            try await store.removeQueuedMessage(agentId: agentId, messageId: messageId)
        } catch {
            AppLog.conversation.error("[ConversationViewModel] Remove queued message failed: \(error)")
        }
    }

    func sendQueuedMessageNow(messageId: String) async {
        do {
            try await store.sendQueuedMessageNow(agentId: agentId, messageId: messageId, workspaceId: workspaceId)
        } catch {
            AppLog.conversation.error("[ConversationViewModel] Send now failed: \(error)")
        }
    }

    var modelProviderId: String? { currentProviderId ?? optionsStore.defaultModelProvider }

    // swiftlint:disable:next discouraged_optional_collection
    var selectableModels: [ModelInfo]? {
        if let providerId = modelProviderId {
            return optionsStore.models(for: providerId)
        }
        return nil
    }

    var currentModelDisplayName: String? {
        guard let modelId = currentModelId else { return nil }
        if modelId == "default" { return String(localized: "Provider default") }
        return Self.modelDisplayName(
            modelId: modelId,
            provider: modelProviderId,
            catalog: selectableModels ?? []
        )
    }

    static func modelDisplayName(
        modelId: String,
        provider: String?,
        catalog: [ModelInfo]
    ) -> String {
        catalog.first { model in
            model.id == modelId && (provider == nil || model.provider == provider)
        }?.name ?? modelId
    }

    struct ModelCatalogKey: Equatable {
        let providerId: String?
        let isCached: Bool
        let loadGeneration: Int
    }

    var modelCatalogKey: ModelCatalogKey {
        ModelCatalogKey(
            providerId: modelProviderId,
            isCached: modelProviderId.map { optionsStore.models(for: $0) != nil } ?? false,
            loadGeneration: optionsStore.loadGeneration
        )
    }

    func loadModelCatalogIfNeeded() async {
        await loadModelCatalog(refresh: false)
    }

    func refreshSelectableModels() async {
        await loadModelCatalog(refresh: true)
    }

    private func loadModelCatalog(refresh: Bool) async {
        guard !Task.isCancelled else { return }
        modelCatalogLoadFailed = false
        let activation = liveStoreActivationGeneration
        let generation = optionsStore.loadGeneration
        if modelMetadataGeneration != generation, modelMetadataGeneration != nil || currentProviderId == nil {
            await fetchCurrentModel(refresh: modelMetadataEpoch == agentDetails.connectionEpoch)
            guard generation == optionsStore.loadGeneration, activation == liveStoreActivationGeneration,
                  !Task.isCancelled else { return }
            guard modelMetadataGeneration == generation else {
                currentModelId = nil
                currentProviderId = nil
                optionsStore.selectModelProvider(nil, consumer: conversationConsumer)
                modelCatalogLoadFailed = true
                return
            }
        }
        guard activation == liveStoreActivationGeneration, !Task.isCancelled else { return }
        optionsStore.useDefaultModelProvider(currentProviderId == nil, consumer: conversationConsumer)
        if currentProviderId == nil {
            await optionsStore.defaultModelProviderCatalog.ensure(force: refresh, consumer: conversationConsumer)
        }
        guard generation == optionsStore.loadGeneration, activation == liveStoreActivationGeneration,
              !Task.isCancelled else { return }
        optionsStore.selectModelProvider(modelProviderId, consumer: conversationConsumer)
        guard let providerId = modelProviderId else {
            modelCatalogLoadFailed = true
            return
        }
        await loadProviderCatalog(providerId, refresh: refresh)
    }

    private func loadProviderCatalog(_ providerId: String, refresh: Bool) async {
        modelCatalogLoadFailed = false
        let activation = liveStoreActivationGeneration
        let generation = optionsStore.loadGeneration
        if refresh {
            await optionsStore.loadModelsIfNeeded(providerId: providerId, force: true, consumer: conversationConsumer)
        } else {
            await optionsStore.ensureModels(providerId: providerId, consumer: conversationConsumer)
        }
        guard generation == optionsStore.loadGeneration, activation == liveStoreActivationGeneration,
              modelProviderId == providerId, !Task.isCancelled else { return }
        modelCatalogLoadFailed = optionsStore.modelCatalog(for: providerId).loadFailed
    }

    func setModel(_ modelId: String, providerId: String? = nil) async throws {
        let generation = optionsStore.loadGeneration
        let activation = liveStoreActivationGeneration
        try await store.setModel(agentId: agentId, modelId: modelId, workspaceId: workspaceId, providerId: providerId)
        guard generation == optionsStore.loadGeneration, activation == liveStoreActivationGeneration,
              !Task.isCancelled else { throw CancellationError() }
        currentModelId = modelId
        if let providerId { currentProviderId = providerId }
    }

    func saveModelSelection(providerID: String, modelID: String, reasoningEffort: String?) async throws {
        let generation = optionsStore.loadGeneration
        let activation = liveStoreActivationGeneration
        let changedModel = modelID != (currentModelId ?? "default") || providerID != modelProviderId
        if changedModel { try await setModel(modelID, providerId: providerID) }
        guard reasoningEffort != currentReasoningEffort else { return }
        do {
            try await store.setReasoningEffort(agentId: agentId, workspaceId: workspaceId, effort: reasoningEffort)
            guard generation == optionsStore.loadGeneration, activation == liveStoreActivationGeneration,
                  !Task.isCancelled else { throw CancellationError() }
            currentReasoningEffort = reasoningEffort
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if changedModel {
                throw NSError(domain: "ModelSelection", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Provider and model were saved, but reasoning could not be saved. Try Save again."
                ])
            }
            throw error
        }
    }

    typealias ImagePlacementError = ConversationAttachmentPipeline.ImagePlacementError
    typealias FilePlacementError = ConversationAttachmentPipeline.FilePlacementError
}
