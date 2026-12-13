import SwiftUI

struct WorkspaceCreationProposalView: View {
    let proposal: ActionProposal
    let creation: WorkspaceCreationProposal
    let store: ProposalActionStore
    let messageId: String
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(BackendSession.self) private var session
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var edits: WorkspaceProposalEdits
    @State private var confirmingDismiss = false
    @State private var activeCreationAction: CreationAction?

    private enum CreationAction: String {
        case create = "Create"
        case retry = "Retry"
    }

    private enum Layout {
        static let spacing: CGFloat = 16
        static let minimumPromptLines = 4
        static let maximumPromptLines = 10
        static let maximumRepositoryOptions = 12
    }

    init(proposal: ActionProposal, creation: WorkspaceCreationProposal, store: ProposalActionStore, messageId: String) {
        self.proposal = proposal
        self.creation = creation
        self.store = store
        self.messageId = messageId
        _edits = State(initialValue: store.submittedEdits(proposal, messageId: messageId) ?? creation.edits)
    }

    private var githubStore: GitHubRepoStore { session.githubRepoStore }
    private var optionsStore: CreationOptionsStore { session.creationOptionsStore }
    private var workspace: Workspace? { store.createdWorkspaces[store.receiptKey(proposal, messageId: messageId)] }
    private var hasAttempt: Bool { store.hasCreationAttempt(proposal, messageId: messageId) }
    private var actionTitle: String { (activeCreationAction ?? (hasAttempt ? .retry : .create)).rawValue }

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.spacing) {
            statusContent
            if let workspace {
                Button("Open workspace") {
                    coordinator.onSelectWorkspace(workspace.id)
                }
                .buttonStyle(IntentButtonStyle(variant: .secondary, passesThroughCopyMenu: true))
                .accessibilityIdentifier("proposal.openWorkspace")
            }
        }
        .confirmationDialog("Dismiss this proposal?", isPresented: $confirmingDismiss, titleVisibility: .visible) {
            Button("Dismiss proposal", role: .destructive) {
                Task { await store.dismiss(proposal, messageId: messageId) }
            }
            .disabledWhileReadOnly()
        } message: {
            Text("The agent will be told that you dismissed it.")
        }
    }

    @ViewBuilder
    private var statusContent: some View {
        if store.isPending(proposal, messageId: messageId) {
            reviewFields
            ForEach(proposal.preview.warnings, id: \.self) { warning in
                Text(warning).font(.callout)
            }
            if let error = store.errors[proposal.id] {
                Text(error).foregroundStyle(Theme.destructive(for: colorScheme))
                    .accessibilityIdentifier("proposal.error")
            }
            actions
        } else if let outcome = store.resolutions[proposal.id] {
            Text(outcome == "applied" ? "Workspace created" : "Dismissed")
                .accessibilityIdentifier("proposal.outcome")
            if outcome == "dismissed", workspace != nil {
                Text("The workspace was created before the proposal was dismissed.")
            }
        } else if let error = store.loadError {
            Text(error)
            Button("Retry") {
                Task { await store.refresh() }
            }
            .buttonStyle(IntentButtonStyle(variant: .secondary, passesThroughCopyMenu: true))
        } else {
            Text("Waiting for confirmation availability…")
        }
    }

    private var reviewFields: some View {
        VStack(alignment: .leading, spacing: CreateWorkspaceFormStyle.rowSpacing) {
            titleField
            promptCard
            WorkspaceProposalSourceMenu(
                repositories: repositoryOptions,
                branches: branchOptions,
                selectedRepository: repositoryBinding,
                selectedBranch: Binding(get: { edits.baseRef ?? "" }, set: { edits.baseRef = $0.isEmpty ? nil : $0 })
            )
            agentHeading
                .padding(.top, CreateWorkspaceFormStyle.agentSectionSpacing - CreateWorkspaceFormStyle.rowSpacing)
                .padding(.bottom, CreateWorkspaceFormStyle.controlPadding - CreateWorkspaceFormStyle.rowSpacing * 2)
            AgentOptionField("Specialist") { specialistPicker }
            AgentModelFields(
                providers: providerOptions.providers,
                isLoadingProviders: providerOptions.isLoading,
                providerGuidance: providerOptions.guidance,
                selectedProvider: selectedProvider,
                models: models,
                selectedModel: modelBinding,
                daemonDefaultLabel: CreationSelectionPolicy.defaultModelLabel(
                    provider: selectedProvider, specialist: selectedSpecialist, models: models
                ),
                reasoningLevels: CreationSelectionPolicy.workspaceReasoningLevels(
                    provider: selectedProvider, model: modelBinding.wrappedValue, models: models
                ),
                selectedReasoningEffort: $edits.reasoningEffort,
                isLoadingModels: selectedProvider != nil && edits.provider.flatMap(optionsStore.models(for:)) == nil,
                onSelectProvider: selectProvider,
                onRetryProviders: { Task { await providerOptions.load() } }
            )
        }
        .foregroundStyle(CreateWorkspaceFormStyle.foreground(for: colorScheme))
        .disabled(store.isBusy || hasAttempt)
        .task {
            async let repositories: Void = githubStore.loadIfNeeded()
            async let providers: Void = loadProviders()
            await optionsStore.ensureSpecialists()
            await repositories
            await providers
        }
        .task(id: selectedRepository) { await loadBranches() }
        .task(id: edits.provider) {
            guard let provider = edits.provider else { return }
            await optionsStore.ensureModels(providerId: provider)
        }
    }

    private var promptCard: some View {
        TextField("", text: $edits.initialPrompt, prompt: placeholder("What should we work on?"), axis: .vertical)
            .lineLimit(Layout.minimumPromptLines...Layout.maximumPromptLines)
            .interFont(Constants.Typography.bodyS)
            .textFieldStyle(.plain)
            .padding(CreateWorkspaceFormStyle.controlPadding)
            .background(CreateWorkspaceFormStyle.card(for: colorScheme), in: .rect(cornerRadius: CreateWorkspaceFormStyle.cornerRadius))
            .accessibilityLabel("Instructions")
            .accessibilityIdentifier("proposal.initialPrompt")
    }

    private var titleField: some View {
        TextField("", text: $edits.title, prompt: placeholder("Workspace title"))
            .interFont(Constants.Typography.bodyS)
            .textFieldStyle(.plain)
            .padding(.horizontal, CreateWorkspaceFormStyle.controlPadding)
            .padding(.vertical, CreateWorkspaceFormStyle.controlVerticalPadding)
            .frame(minHeight: CreateWorkspaceFormStyle.controlHeight)
            .background(CreateWorkspaceFormStyle.card(for: colorScheme), in: .rect(cornerRadius: CreateWorkspaceFormStyle.cornerRadius))
            .accessibilityLabel("Workspace title")
            .accessibilityIdentifier("proposal.workspaceTitle")
    }

    private func placeholder(_ text: LocalizedStringKey) -> Text {
        Text(text).foregroundStyle(CreateWorkspaceFormStyle.secondary(for: colorScheme, contrast: contrast))
    }

    private var agentHeading: some View {
        Text("Agent")
            .interFont(Constants.Typography.eyebrow)
            .textCase(.uppercase)
            .tracking(CreateWorkspaceFormStyle.agentHeadingTracking)
            .dynamicTypeSize(.large...)
            .foregroundStyle(CreateWorkspaceFormStyle.secondary(for: colorScheme, contrast: contrast))
            .accessibilityAddTraits(.isHeader)
    }

    private var specialistPicker: some View {
        Menu {
            Picker("Specialist", selection: Binding(get: { edits.specialist ?? "" }, set: { edits.specialist = $0.isEmpty ? nil : $0 })) {
                if creation.specialist == nil { Text("None").tag("") }
                ForEach(specialistOptions, id: \.self) { Text(specialistName($0)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            CreateWorkspaceChoiceLabel(title: specialistName(edits.specialist))
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityLabel("Specialist")
        .accessibilityValue(specialistName(edits.specialist))
        .accessibilityIdentifier("proposal.specialist")
    }

    private var providerOptions: WorkspaceProviderOptions { optionsStore.workspaceProviderOptions }
    private var selectedProvider: ProviderInfo? { providerOptions.providers.first { $0.id == edits.provider } }
    private var selectedSpecialist: SpecialistInfo? { optionsStore.specialists.first { $0.id == edits.specialist } }
    private var models: [ModelInfo] { edits.provider.flatMap(optionsStore.models(for:)) ?? [] }

    private var modelBinding: Binding<ModelInfo?> {
        Binding(get: { models.first { $0.id == edits.model } }, set: { model in
            edits.model = model?.id
            edits.reasoningEffort = CreationSelectionPolicy.reconciledReasoningEffort(
                current: edits.reasoningEffort, effortLevels: model?.effortLevels ?? []
            )
        })
    }

    private func selectProvider(_ provider: ProviderInfo) {
        guard provider.isSelectable, provider.id != edits.provider else { return }
        edits.provider = provider.id
        edits.model = nil
        edits.reasoningEffort = nil
    }

    private func loadProviders() async {
        if case .loaded = providerOptions.state { return }
        await providerOptions.load()
    }

    private var repositoryBinding: Binding<String> {
        Binding(get: { edits.githubRepository ?? proposedRepository }, set: { repository in
            guard repository != (edits.githubRepository ?? proposedRepository) else { return }
            let isProposed = repository == proposedRepository
            edits.githubRepository = isProposed ? nil : repository
            edits.baseRef = isProposed ? creation.branch : nil
        })
    }

    private var proposedRepository: String { creation.githubFullName ?? creation.repository }
    private var selectedRepository: String? { edits.githubRepository ?? creation.githubFullName }

    private var repositoryOptions: [String] {
        var seen = Set<String>()
        let proposed = [proposedRepository, edits.githubRepository].compactMap { $0 }
        let known = (githubStore.recentRepos + githubStore.ownRepos).map(\.fullName)
        return Array((proposed + known).filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(Layout.maximumRepositoryOptions))
    }

    private var branchOptions: [String] {
        var seen = Set<String>()
        let loaded = selectedRepository.flatMap(Self.ownerAndName).flatMap { githubStore.branchState(owner: $0.owner, repo: $0.name).displayed?.branches } ?? []
        return ([edits.baseRef, selectedRepository == creation.githubFullName ? creation.branch : nil].compactMap { $0 } + loaded)
            .filter { seen.insert($0).inserted }
    }

    private var specialistOptions: [String] {
        var ids = CreationSelectionPolicy.workspacePickerSpecialists(optionsStore.specialists).map(\.id)
        for case let id? in [creation.specialist, edits.specialist] where !ids.contains(id) { ids.insert(id, at: 0) }
        return ids
    }

    private func specialistName(_ id: String?) -> String {
        guard let id else { return String(localized: "None") }
        return optionsStore.specialists.first { $0.id == id }?.name ?? id
    }

    private func loadBranches() async {
        guard let repository = selectedRepository.flatMap(Self.ownerAndName) else { return }
        _ = try? await githubStore.loadBranchListing(owner: repository.owner, repo: repository.name)
    }

    private static func ownerAndName(_ fullName: String) -> (owner: String, name: String)? {
        let parts = fullName.split(separator: "/").map(String.init)
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }

    private var actions: some View {
        HStack {
            if !hasAttempt || activeCreationAction == .create {
                CreateWorkspaceNavigationButton(
                    control: .close, identifier: "proposal.dismiss", accessibilityTitle: "Not Now", passesThroughCopyMenu: true
                ) {
                    confirmingDismiss = true
                }
                .requiresLiveConnection()
            }
            Spacer(minLength: 0)
            CreateWorkspaceSubmitButton(
                isCreating: activeCreationAction != nil,
                isDisabled: !store.canCreateWorkspace || store.isBusy,
                title: LocalizedStringKey(actionTitle),
                identifier: "proposal.apply",
                passesThroughCopyMenu: true
            ) {
                guard activeCreationAction == nil else { return }
                activeCreationAction = hasAttempt ? .retry : .create
                Task {
                    defer { activeCreationAction = nil }
                    await store.createWorkspace(proposal, messageId: messageId, edits: edits)
                }
            }
            .requiresLiveConnection()
        }
        .padding(.top, CreateWorkspaceFormStyle.rowSpacing)
        .disabled(store.isBusy || activeCreationAction != nil)
    }
}
