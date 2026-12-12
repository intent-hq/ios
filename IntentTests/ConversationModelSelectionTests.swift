import Foundation
@testable import Intent
import Testing

@MainActor
struct ConversationModelSelectionTests {
    private struct Fixture {
        let selection: ConversationModelSelection
        let viewModel: ConversationViewModel
        let fake: FakeConnectionManager
    }

    enum CatalogWithoutReasoning: CaseIterable {
        case empty
        case failed
        case missingModel
        case noEfforts
    }

    private func fixture() async -> Fixture {
        let fake = FakeConnectionManager()
        fake.responseMap["agent.get"] = ["agent": ["provider": "codex", "model": "shared-model", "reasoningEffort": "high"]]
        fake.responseMap["providers.catalog"] = [
            "providers": [
                ["id": "codex", "visible": true, "canBeDisabled": true],
                ["id": "claude-code", "visible": true, "canBeDisabled": true]
            ]
        ]
        fake.responseMap["settings.get"] = ["path": "providers.enabled", "value": ["codex": true, "claude-code": true]]
        fake.responseMap["host.providerAuthStatus"] = ["providers": [["id": "codex", "authenticated": true], ["id": "claude-code", "authenticated": true]]]
        fake.responseMap["models.list"] = ["models": [["id": "shared-model", "name": "Shared Model", "effortLevels": ["low", "high"]]]]
        fake.responseMap["agent.setModel"] = ["success": true]
        fake.responseMap["agent.update"] = ["success": true]
        let viewModel = ConversationViewModel(
            agentId: "test-agent",
            workspaceId: "test-workspace",
            agentName: "Test",
            connection: fake,
            uploadService: AttachmentUploadService(connection: fake),
            optionsStore: CreationOptionsStore(connectionManager: fake)
        )
        let selection = ConversationModelSelection(viewModel: viewModel)
        await selection.load()
        await selection.loadModels()
        return Fixture(selection: selection, viewModel: viewModel, fake: fake)
    }

    @Test func openingKeepsCurrentSettingsWithoutWriting() async {
        let fixture = await fixture()
        #expect(fixture.selection.providerID == "codex")
        #expect(fixture.selection.modelID == "shared-model")
        #expect(fixture.selection.reasoningEffort == "high")
        #expect(!fixture.selection.canSave)
        #expect(!fixture.fake.didCallMethod("agent.setModel"))
        #expect(!fixture.fake.didCallMethod("agent.update"))
    }

    @Test func providerChangeWaitsForSaveAndConfirmationAndClearsReasoning() async throws {
        let fixture = await fixture()
        fixture.viewModel.messageText = "Keep my draft"
        fixture.selection.selectProvider(ProviderInfo(id: "claude-code"))
        await fixture.selection.loadModels()
        #expect(fixture.selection.modelID == nil)
        #expect(fixture.selection.reasoningEffort == nil)
        #expect(!fixture.fake.didCallMethod("agent.setModel"))
        fixture.fake.pendingMethods = ["agent.setModel"]
        let save = Task { await fixture.selection.save() }
        try await waitUntil("model save") { fixture.fake.didCallMethod("agent.setModel") }
        #expect(fixture.viewModel.currentProviderId == "codex")
        #expect(fixture.viewModel.currentModelId == "shared-model")
        #expect(await fixture.selection.save() == false)
        fixture.fake.resolvePending("agent.setModel", with: ["success": true])
        #expect(await save.value)
        #expect(fixture.viewModel.currentProviderId == "claude-code")
        #expect(fixture.viewModel.currentModelId == "default")
        #expect(fixture.viewModel.currentReasoningEffort == nil)
        #expect(fixture.viewModel.messageText == "Keep my draft")
        let params = try #require(fixture.fake.paramsForMethod("agent.setModel").first)
        #expect(params["providerId"] as? String == "claude-code")
        #expect(params["modelId"] as? String == "default")
        let changes = try #require(fixture.fake.paramsForMethod("agent.update").first?["changes"] as? [String: Any])
        #expect(changes["reasoningEffort"] is NSNull)
    }

    @Test func sameModelIDOnDifferentProviderStillSwitchesProvider() async {
        let fixture = await fixture()
        fixture.selection.selectProvider(ProviderInfo(id: "claude-code"))
        await fixture.selection.loadModels()
        fixture.selection.selectModel(fixture.selection.models.first)
        fixture.selection.reasoningEffort = "low"
        #expect(await fixture.selection.save())
        #expect(fixture.fake.paramsForMethod("agent.setModel").first?["providerId"] as? String == "claude-code")
        #expect(fixture.viewModel.currentModelId == "shared-model")
        #expect(fixture.viewModel.currentReasoningEffort == "low")
    }

    @Test(arguments: CatalogWithoutReasoning.allCases)
    func restoringAutoDoesNotRequireCatalogReasoningOptions(_ catalog: CatalogWithoutReasoning) async throws {
        let fixture = await fixture()
        fixture.selection.options.invalidate()
        switch catalog {
        case .empty:
            fixture.fake.responseMap["models.list"] = ["models": []]
        case .failed:
            fixture.fake.errorMap["models.list"] = CocoaError(.fileReadUnknown)
        case .missingModel:
            fixture.fake.responseMap["models.list"] = ["models": [["id": "other-model", "name": "Other Model"]]]
        case .noEfforts:
            fixture.fake.responseMap["models.list"] = ["models": [["id": "shared-model", "name": "Shared Model"]]]
        }
        await fixture.selection.load()
        await fixture.selection.loadModels()
        #expect(fixture.selection.reasoningLevels.isEmpty)
        #expect(fixture.selection.reasoningEffort == "high")
        fixture.selection.reasoningEffort = nil
        #expect(await fixture.selection.save())
        #expect(fixture.viewModel.currentReasoningEffort == nil)
        #expect(fixture.viewModel.currentProviderId == "codex")
        #expect(fixture.viewModel.currentModelId == "shared-model")
        #expect(!fixture.fake.didCallMethod("agent.setModel"))
        let changes = try #require(fixture.fake.paramsForMethod("agent.update").first?["changes"] as? [String: Any])
        #expect(changes["reasoningEffort"] is NSNull)
    }

    @Test func failedProviderChangeKeepsDraftSettingsForRetry() async {
        let fixture = await fixture()
        fixture.selection.selectProvider(ProviderInfo(id: "claude-code"))
        await fixture.selection.loadModels()
        fixture.fake.errorMap["agent.setModel"] = CocoaError(.fileReadUnknown)
        #expect(await fixture.selection.save() == false)
        #expect(fixture.viewModel.currentProviderId == "codex")
        #expect(fixture.selection.providerID == "claude-code")
        #expect(fixture.selection.errorMessage != nil)
        #expect(!fixture.fake.didCallMethod("agent.update"))
        fixture.fake.errorMap["agent.setModel"] = nil
        #expect(await fixture.selection.save())
    }

    @Test func failedReasoningSaveRetriesOnlyTheUnsavedChoice() async {
        let fixture = await fixture()
        fixture.selection.selectProvider(ProviderInfo(id: "claude-code"))
        await fixture.selection.loadModels()
        fixture.fake.errorMap["agent.update"] = CocoaError(.fileReadUnknown)
        #expect(await fixture.selection.save() == false)
        #expect(fixture.viewModel.currentProviderId == "claude-code")
        #expect(fixture.viewModel.currentReasoningEffort == "high")
        #expect(fixture.selection.errorMessage?.contains("Provider and model were saved") == true)
        #expect(fixture.selection.canSave)
        fixture.fake.errorMap["agent.update"] = nil
        #expect(await fixture.selection.save())
        #expect(fixture.fake.paramsForMethod("agent.setModel").count == 1)
        #expect(fixture.fake.paramsForMethod("agent.update").count == 2)
    }

    @Test func disabledCurrentProviderCanChangeModelButNewSignedOutProviderCannotBeSelected() async {
        let fixture = await fixture()
        fixture.fake.responseMap["settings.get"] = ["path": "providers.enabled", "value": ["codex": false, "claude-code": true]]
        fixture.fake.responseMap["host.providerAuthStatus"] = ["providers": [["id": "claude-code", "authenticated": false]]]
        await fixture.selection.load()
        #expect(fixture.selection.provider?.isSelectable == true)
        fixture.selection.selectProvider(ProviderInfo(id: "claude-code", authenticated: .signedOut))
        #expect(fixture.selection.providerID == "codex")
        fixture.selection.selectModel(nil)
        #expect(fixture.selection.canSave)
    }

    @Test func providerLoadFailureKeepsTheDraftButBlocksSaveUntilRetry() async {
        let fixture = await fixture()
        fixture.selection.selectProvider(ProviderInfo(id: "claude-code"))
        await fixture.selection.loadModels()
        fixture.fake.errorMap["providers.catalog"] = CocoaError(.fileReadUnknown)
        await fixture.selection.load()
        #expect(fixture.selection.providerID == "claude-code")
        #expect(!fixture.selection.canSave)
        fixture.fake.errorMap["providers.catalog"] = nil
        await fixture.selection.load()
        #expect(fixture.selection.canSave)
    }

    @Test func reconnectDuringSaveDoesNotPublishOldConfirmationOrWriteReasoning() async throws {
        let fixture = await fixture()
        fixture.selection.selectProvider(ProviderInfo(id: "claude-code"))
        await fixture.selection.loadModels()
        fixture.fake.pendingMethods = ["agent.setModel"]
        let save = Task { await fixture.selection.save() }
        try await waitUntil("model save") { fixture.fake.didCallMethod("agent.setModel") }
        fixture.selection.options.invalidate()
        fixture.fake.resolvePending("agent.setModel", with: ["success": true])
        #expect(await save.value == false)
        #expect(fixture.viewModel.currentProviderId == "codex")
        #expect(!fixture.fake.didCallMethod("agent.update"))
    }

    @Test func lateCatalogFromPreviousProviderDoesNotReplaceSelection() async throws {
        let fixture = await fixture()
        fixture.fake.requestLog = []
        fixture.fake.pendingMethods = ["models.list"]
        let oldLoad = Task { await fixture.selection.loadModels() }
        try await waitUntil("old provider catalog") { fixture.fake.didCallMethod("models.list") }
        fixture.selection.selectProvider(ProviderInfo(id: "claude-code"))
        let newLoad = Task { await fixture.selection.loadModels() }
        try await waitUntil("new provider catalog") { fixture.fake.paramsForMethod("models.list").count == 2 }
        fixture.fake.resolvePending("models.list", with: ["models": [["id": "old-model", "name": "Old Model"]]])
        await oldLoad.value
        #expect(fixture.selection.providerID == "claude-code")
        #expect(fixture.selection.isLoadingModels)
        fixture.fake.resolvePending("models.list", with: ["models": [["id": "new-model", "name": "New Model"]]])
        await newLoad.value
        #expect(fixture.selection.models.map(\.id) == ["new-model"])
    }
}

extension ConversationModelSelectionTests {
    private func profileFixture(agentProvider: String, profiles: [[String: Any]]) async -> Fixture {
        let fake = FakeConnectionManager()
        fake.responseMap["agent.get"] = ["agent": ["provider": agentProvider, "model": "shared-model"]]
        fake.responseMap["providers.catalog"] = [
            "providers": [
                ["id": "codex", "displayName": "Codex", "visible": true, "canBeDisabled": true, "supportsProfiles": true]
            ],
            "profiles": profiles
        ]
        fake.responseMap["settings.get"] = ["path": "providers.enabled", "value": ["codex": true]]
        fake.responseMap["host.providerAuthStatus"] = [
            "providers": [
                ["id": "codex", "authenticated": true],
                ["id": "codex@p1", "authenticated": true],
                ["id": "codex@p2", "authenticated": true]
            ]
        ]
        fake.responseMap["models.list"] = ["models": [["id": "shared-model", "name": "Shared Model"]]]
        fake.responseMap["agent.setModel"] = ["success": true]
        let viewModel = ConversationViewModel(
            agentId: "test-agent",
            workspaceId: "test-workspace",
            agentName: "Test",
            connection: fake,
            uploadService: AttachmentUploadService(connection: fake),
            optionsStore: CreationOptionsStore(connectionManager: fake)
        )
        let selection = ConversationModelSelection(viewModel: viewModel)
        await selection.load()
        await selection.loadModels()
        return Fixture(selection: selection, viewModel: viewModel, fake: fake)
    }

    @Test func profileSelectionPreservesOrderAndSwitchesBetweenSameBaseAccounts() async throws {
        let fixture = await profileFixture(
            agentProvider: "codex@p1",
            profiles: [
                ["id": "p1", "providerRef": "codex@p1", "baseProviderId": "codex", "name": "Work"],
                ["id": "p2", "providerRef": "codex@p2", "baseProviderId": "codex", "name": "Personal"]
            ]
        )
        #expect(fixture.selection.providers.map(\.id) == ["codex", "codex@p1", "codex@p2"])
        #expect(fixture.selection.providers.map(\.displayName) == ["Codex · Default", "Codex · Work", "Codex · Personal"])
        #expect(fixture.selection.provider?.displayName == "Codex · Work")

        let personal = try #require(fixture.selection.providers.first { $0.id == "codex@p2" })
        fixture.selection.selectProvider(personal)
        await fixture.selection.loadModels()
        fixture.selection.selectModel(fixture.selection.models.first)
        #expect(fixture.selection.canSave)
        #expect(await fixture.selection.save())
        #expect(fixture.fake.paramsForMethod("models.list").last?["providerId"] as? String == "codex@p2")
        #expect(fixture.fake.paramsForMethod("agent.setModel").first?["providerId"] as? String == "codex@p2")
        #expect(fixture.viewModel.currentProviderId == "codex@p2")
    }

    @Test func removedProfileShowsReadablePlaceholderAndAllowsSwitchingToActiveProfile() async throws {
        let fixture = await profileFixture(
            agentProvider: "codex@removed",
            profiles: [
                ["id": "p1", "providerRef": "codex@p1", "baseProviderId": "codex", "name": "Work"]
            ]
        )
        #expect(fixture.selection.provider?.displayName == "Codex · Removed profile")
        let work = try #require(fixture.selection.providers.first { $0.id == "codex@p1" })
        fixture.selection.selectProvider(work)
        await fixture.selection.loadModels()
        #expect(await fixture.selection.save())
        #expect(fixture.fake.paramsForMethod("agent.setModel").first?["providerId"] as? String == "codex@p1")
    }
}
