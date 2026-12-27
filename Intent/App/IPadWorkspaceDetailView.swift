import SwiftUI

struct IPadWorkspaceDetailView: View {
    let session: BackendSession
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.workspaceUsesVerticalBar) private var usesVerticalBar
    @Environment(\.usesDuoContextualRail) private var usesDuoContextualRail
    @State private var notePath = NavigationPath()
    @State private var firstAgent: WorkspaceFirstAgent?
    @State private var isSwiping = false

    var body: some View {
        @Bindable var coordinator = coordinator
        NavigationStack(path: $notePath) {
            content
                .pullRequestLinkRouting(inIPadDetail: true)
                .paneSwipe(isSwiping: $isSwiping, onBack: swipeBack, onForward: swipeForward)
                .onPreferenceChange(WorkspaceFirstAgentPreference.self) { firstAgent = $0 }
                .navigationDestination(for: NoteDestination.self) { destination in
                    note(destination) { notePath.removeLast() }
                }
                .navigationDestination(item: $coordinator.workspaceChange) { destination in
                    VStack(spacing: 0) {
                        changeHeader(destination)
                        changeViewer(destination)
                    }
                    .id(destination.id)
                    .environment(\.workspaceViewerUsesPanel, true)
                    .navigationBarBackButtonHidden()
                    .nativeNavigationBackGesture()
                    .toolbar(.hidden, for: .navigationBar)
                    .modifier(IPadNavigationVisibility())
                }
                .modifier(IPadNavigationVisibility())
        }
        .onChange(of: coordinator.currentScreenDescription) {
            if !notePath.isEmpty { notePath = NavigationPath() }
        }
        .onChange(of: coordinator.conversationRequestId) {
            if !notePath.isEmpty { notePath = NavigationPath() }
        }
        #if DEBUG
        .task { await DemoFixtures.reselectConversationIfRequested(coordinator: coordinator) }
        #endif
    }

    private func changeHeader(_ destination: WorkspaceChangeDestination) -> some View {
        WorkspaceNavigationHeader(
            title: changeTitle(destination),
            subtitle: nil,
            backIdentifier: destination.backIdentifier,
            titleIdentifier: "workspace.change.title",
            usesConversationLayout: true,
            onBack: { coordinator.workspaceChange = nil },
            actions: {
                Color.clear
                    .frame(width: WorkspaceDetailStyle.controlSize, height: WorkspaceDetailStyle.controlSize)
                    .accessibilityHidden(true)
            }
        )
    }

    private func changeTitle(_ destination: WorkspaceChangeDestination) -> String {
        switch destination.content {
        case .commit: "Commit Changes"
        case let .file(file): file.stage == "staged" ? "Staged Changes" : "Unstaged Changes"
        }
    }

    @ViewBuilder
    private func changeViewer(_ destination: WorkspaceChangeDestination) -> some View {
        let loader = WorkspaceDiffLoader(
            connectionManager: session.connection,
            workspaceId: destination.workspaceId,
            gitRootId: destination.gitRootId
        )
        switch destination.content {
        case let .commit(commit):
            WorkspaceCommitDiffView(loader: loader, commit: commit)
        case let .file(file):
            WorkspaceFileDiffView(loader: loader, path: file.path, staged: file.stage == "staged", isBinary: file.isBinary)
        }
    }

    @ViewBuilder private var content: some View {
        switch coordinator.currentScreen {
        case let .agentConversation(agentId, workspaceId, agentName):
            ConversationView(
                agentId: agentId,
                workspaceId: workspaceId,
                agentName: agentName,
                session: session,
                navigationRequestId: coordinator.conversationRequestId,
                onBack: coordinator.onBackToWorkspaceDetail
            )
            .id(agentId)
            .transition(pageTransition(isOverview: false))
        case let .noteDetail(noteId, workspaceId, noteTitle):
            note(NoteDestination(noteId: noteId, workspaceId: workspaceId, noteTitle: noteTitle), backLabel: "Back to workspace", onBack: coordinator.onBackFromNote)
                .id(noteId)
                .transition(pageTransition(isOverview: false))
        case let .workspaceDetail(workspaceId):
            WorkspaceDetailView(workspaceId: workspaceId, session: session, storesCache: coordinator.workspaceDetailStores)
                .transition(pageTransition(isOverview: true))
        default:
            WorkspaceDetailPlaceholder()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(IPadShellStyle.panel(for: colorScheme))
        }
    }

    private func pageTransition(isOverview: Bool) -> AnyTransition {
        guard isSwiping else { return .opacity }
        return .opacity.combined(with: .offset(x: isOverview ? -IPadShellView.pageParallax : IPadShellView.pageParallax))
    }

    private var canSwipe: Bool {
        coordinator.iPadNavigation.focusPresentation == .normal && notePath.isEmpty && coordinator.workspaceChange == nil
    }

    enum PaneBackDestination: Equatable {
        case note
        case workspaceDetail
        case workspaceList
    }

    static func backSwipeDestination(
        screen: AppScreen,
        canSwipe: Bool,
        usesIPadShell: Bool,
        usesVerticalBar: Bool,
        navigation: IPadNavigationState
    ) -> PaneBackDestination? {
        guard canSwipe else { return nil }
        switch screen {
        case .agentConversation: return .workspaceDetail
        case .noteDetail: return .note
        case .workspaceDetail:
            return WorkspaceDetailView.showsBackButton(
                usesIPadShell: usesIPadShell,
                usesVerticalBar: usesVerticalBar,
                navigation: navigation
            ) ? .workspaceList : nil
        default: return nil
        }
    }

    private var swipeBack: (() -> Void)? {
        switch Self.backSwipeDestination(
            screen: coordinator.currentScreen,
            canSwipe: canSwipe,
            usesIPadShell: coordinator.usesIPadShell,
            usesVerticalBar: usesVerticalBar || usesDuoContextualRail,
            navigation: coordinator.iPadNavigation
        ) {
        case .workspaceDetail: coordinator.onBackToWorkspaceDetail
        case .note: coordinator.onBackFromNote
        case .workspaceList: coordinator.onBackToWorkspaceList
        case nil: nil
        }
    }

    private var swipeForward: (() -> Void)? {
        guard canSwipe, case let .workspaceDetail(workspaceId) = coordinator.currentScreen,
              let firstAgent, firstAgent.workspaceId == workspaceId else { return nil }
        return { coordinator.onSelectAgent(firstAgent.id, workspaceId: workspaceId, agentName: firstAgent.name) }
    }

    private func note(
        _ destination: NoteDestination,
        backLabel: LocalizedStringKey = "Back",
        onBack: @escaping () -> Void
    ) -> some View {
        NoteDetailView(
            noteId: destination.noteId,
            workspaceId: destination.workspaceId,
            noteTitle: destination.noteTitle,
            session: session,
            showsBackButton: false,
            onNavigateToNote: { noteId, workspaceId, title in
                notePath.append(NoteDestination(noteId: noteId, workspaceId: workspaceId, noteTitle: title))
            },
            onInlineBack: onBack,
            inlineBackLabel: backLabel
        )
    }
}

nonisolated struct WorkspaceFirstAgent: Equatable, Sendable {
    let id: String
    let workspaceId: String
    let name: String
}

struct WorkspaceFirstAgentPreference: PreferenceKey {
    nonisolated static var defaultValue: WorkspaceFirstAgent? { nil }

    nonisolated static func reduce(value: inout WorkspaceFirstAgent?, nextValue: () -> WorkspaceFirstAgent?) {
        value = value ?? nextValue()
    }
}
