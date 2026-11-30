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
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var edits: WorkspaceProposalEdits
    @State private var confirmingDismiss = false
    @State private var activeCreationAction: CreationAction?

    private enum CreationAction: String {
        case create = "Create"
        case retry = "Retry"
    }

    private enum Layout {
        static let spacing: CGFloat = 16
        static let minimumPromptLines = 3
        static let maximumPromptLines = 10
        static let maximumRepositoryOptions = 12
    }

    private typealias Design = Constants.Conversation.Design

    private static let defaultBranchTitle = "Repository default"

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
        VStack(spacing: 0) {
            WorkspaceProposalFieldRow(label: "Title") {
                TextField("Name automatically", text: $edits.title, axis: .vertical)
                    .accessibilityLabel("Workspace title")
                    .accessibilityIdentifier("proposal.workspaceTitle")
            }
            fieldDivider
            repositoryRow
            fieldDivider
            branchRow
            fieldDivider
            specialistRow
            fieldDivider
            TextField("What should the agent work on?", text: $edits.initialPrompt, axis: .vertical)
                .lineLimit(Layout.minimumPromptLines...Layout.maximumPromptLines)
                .padding(.horizontal, WorkspaceProposalFieldStyle.horizontalPadding)
                .padding(.vertical, WorkspaceProposalFieldStyle.verticalPadding)
                .accessibilityLabel("Instructions")
                .accessibilityIdentifier("proposal.initialPrompt")
        }
        .textFieldStyle(.plain)
        .foregroundStyle(Design.Palette.foreground(for: colorScheme))
        .background(Design.Palette.raisedSurface(for: colorScheme), in: .rect(cornerRadius: WorkspaceProposalFieldStyle.cornerRadius))
        .disabled(store.isBusy || hasAttempt)
        .task {
            async let repositories: Void = githubStore.loadIfNeeded()
            await optionsStore.ensureSpecialists()
            await repositories
        }
        .task(id: selectedRepository) { await loadBranches() }
    }

    private var fieldDivider: some View {
        Rectangle()
            .fill(Design.Palette.border(for: colorScheme, contrast: contrast))
            .frame(height: 1 / displayScale)
            .padding(.leading, WorkspaceProposalFieldStyle.horizontalPadding)
    }

    private var repositoryRow: some View {
        let current = edits.githubRepository ?? proposedRepository
        return WorkspaceProposalMenuRow(
            label: "Repository",
            value: current,
            options: repositoryOptions,
            identifier: "proposal.repository"
        ) { repository in
            WorkspaceProposalMenuChoice(title: repository, isSelected: repository == current) {
                guard repository != current else { return }
                let isProposed = repository == proposedRepository
                edits.githubRepository = isProposed ? nil : repository
                edits.baseRef = isProposed ? creation.branch : nil
            }
        }
    }

    private var branchRow: some View {
        WorkspaceProposalMenuRow(
            label: "Branch",
            value: edits.baseRef ?? Self.defaultBranchTitle,
            options: branchOptions,
            identifier: "proposal.baseBranch"
        ) { branch in
            WorkspaceProposalMenuChoice(title: branch ?? Self.defaultBranchTitle, isSelected: branch == edits.baseRef) {
                edits.baseRef = branch
            }
        }
    }

    private var specialistRow: some View {
        WorkspaceProposalMenuRow(
            label: "Specialist",
            value: specialistName(edits.specialist),
            options: specialistOptions,
            identifier: "proposal.specialist"
        ) { specialist in
            WorkspaceProposalMenuChoice(title: specialistName(specialist), isSelected: specialist == edits.specialist) {
                edits.specialist = specialist
            }
        }
    }

    private var proposedRepository: String { creation.githubFullName ?? creation.repository }
    private var selectedRepository: String? { edits.githubRepository ?? creation.githubFullName }

    private var repositoryOptions: [String] {
        var seen = Set<String>()
        let proposed = [proposedRepository, edits.githubRepository].compactMap { $0 }
        let known = (githubStore.recentRepos + githubStore.ownRepos).map(\.fullName)
        return Array((proposed + known).filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(Layout.maximumRepositoryOptions))
    }

    private var branchOptions: [String?] {
        var seen = Set<String>()
        let loaded = selectedRepository.flatMap(Self.ownerAndName).flatMap { githubStore.branchState(owner: $0.owner, repo: $0.name).displayed?.branches } ?? []
        let named = ([edits.baseRef, selectedRepository == creation.githubFullName ? creation.branch : nil].compactMap { $0 } + loaded)
            .filter { seen.insert($0).inserted }
        return [nil] + named.map(Optional.some)
    }

    private var specialistOptions: [String?] {
        var ids = CreationSelectionPolicy.workspacePickerSpecialists(optionsStore.specialists).map(\.id)
        for case let id? in [creation.specialist, edits.specialist] where !ids.contains(id) { ids.insert(id, at: 0) }
        return creation.specialist == nil ? [nil] + ids.map(Optional.some) : ids.map(Optional.some)
    }

    private func specialistName(_ id: String?) -> String {
        guard let id else { return "Default" }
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
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return layout {
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if !hasAttempt || activeCreationAction == .create {
                Button("Not Now") {
                    confirmingDismiss = true
                }
                .buttonStyle(IntentButtonStyle(variant: .secondary, passesThroughCopyMenu: true))
                .requiresLiveConnection()
                .accessibilityIdentifier("proposal.dismiss")
            }
            Button {
                guard activeCreationAction == nil else { return }
                activeCreationAction = hasAttempt ? .retry : .create
                Task {
                    defer { activeCreationAction = nil }
                    await store.createWorkspace(proposal, messageId: messageId, edits: edits)
                }
            } label: {
                Text(actionTitle)
                    .opacity(activeCreationAction == nil ? 1 : 0)
                    .overlay {
                        if activeCreationAction != nil { ProgressView().accessibilityHidden(true) }
                    }
            }
            .buttonStyle(IntentButtonStyle(passesThroughCopyMenu: true))
            .disabled(!store.canCreateWorkspace)
            .requiresLiveConnection()
            .accessibilityLabel(activeCreationAction != nil ? "Creating workspace" : actionTitle)
            .accessibilityIdentifier("proposal.apply")
        }
        .disabled(store.isBusy || activeCreationAction != nil)
    }
}
