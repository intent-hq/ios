import CoreText
import SwiftUI

struct WorkspaceListView: View {
    @Environment(AppCoordinator.self) var coordinator
    @Environment(BackendSession.self) private var session
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.isAgentHistoryOpen) private var isAgentHistoryOpen
    @Environment(\.openAgentHistory) private var openAgentHistory
    @Environment(\.workspaceUsesVerticalBar) private var usesVerticalBar
    @Environment(\.workspaceVerticalBarEdge) private var verticalBarEdge
    @Environment(\.floatingLaunch) private var floatingLaunch
    private let workspaceStore: WorkspaceStore
    @State private var viewModel: WorkspaceListViewModel
    @State private var presentation = WorkspaceChromePresentation.none
    @State private var revealedSwipeTarget: WorkspaceSwipeTarget?
    @State private var workspaceSwipeProgress: [String: CGFloat] = [:]
    @State private var pendingAction: PendingAction?
    @State private var actionError: String?
    @State private var isSearching = false
    @State private var isFilterPinned = false
    @State private var pageHeaderHeight: CGFloat = 0
    @AppStorage("workspaceList.content") private var listContent: WorkspaceListContentKind = .workspaces
    @State private var sessionContent: WorkspaceListContentKind?
    @AppStorage("pullRequests.filter") private var pullRequestFilter: PullRequestListStore.Filter = .created
    @AppStorage("pullRequests.groupsByProject") private var groupsPullRequestsByProject = false
    @State private var showsClosedPullRequests = false
    @State private var pullRequestSearchText = ""
    @State private var creationPullRequest: PullRequestListItem?
    @State private var detailPullRequest: PullRequestListItem?
    @State private var trailingSafeArea: CGFloat = 0
    @State private var leadingSafeArea: CGFloat = 0
    @FocusState private var searchFocused: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var headingTracking: CGFloat = -1.2
    @ScaledMetric(relativeTo: .title) private var compactHeadingTracking: CGFloat = -0.56
    @ScaledMetric(relativeTo: .largeTitle) private var headingSize = Constants.Typography.heading1.size
    @ScaledMetric(relativeTo: .title) private var compactHeadingSize = Constants.Typography.heading2.size

    init(workspaceStore: WorkspaceStore) {
        self.workspaceStore = workspaceStore
        _viewModel = State(initialValue: WorkspaceListViewModel(workspaceStore: workspaceStore))
    }

    private var canSwitchConnections: Bool {
        guard case .workspaceList = coordinator.currentScreen else { return false }
        return !presentation.isPresenting(.connections) && !presentation.isPresenting(.createWorkspace) && creationPullRequest == nil && detailPullRequest == nil && pendingAction == nil && actionError == nil
            && !isAgentHistoryOpen
    }

    private var railSafeArea: CGFloat { verticalBarEdge == .leading ? leadingSafeArea : trailingSafeArea }

    var body: some View {
        WorkspaceConnectionSwitcher(
            isPresented: $presentation.presenting(.switcher),
            isEnabled: canSwitchConnections,
            onReveal: prepareConnectionSwitcher
        ) {
            workspacePage
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.trailing } action: { trailingSafeArea = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.leading } action: { leadingSafeArea = $0 }
        .overlay(alignment: verticalBarEdge == .leading ? .topLeading : .topTrailing) {
            if usesVerticalBar {
                pageMenu
                    .frame(
                        width: max(IPadShellLayout.railWidth, railSafeArea + IPadShellLayout.contextualRailOuterInset),
                        height: IPadShellLayout.railWidth
                    )
                    .padding(.top, IPadShellLayout.contextualRailTopPadding(for: verticalBarEdge))
                    .offset(x: verticalBarEdge == .leading ? -railSafeArea : railSafeArea)
            }
        }
        .modifier(WorkspaceActionLauncher(
            isSearching: isSearching,
            hiddenActions: indexHiddenActions,
            createAction: indexCreateAction,
            onWorkspaces: usesIndexMenus || content != .workspaces ? { show(.workspaces) } : nil,
            onAssistant: usesIndexMenus ? { show(.assistant) } : nil,
            onPullRequests: usesIndexMenus || content != .pullRequests ? { show(.pullRequests) } : nil,
            onCreateWorkspace: createWorkspace
        ) {
            presentation.setPresenting(.connections, true)
        })
        .navigationTitle("Workspaces")
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: coordinator.shouldDismissWorkspaceCreation) { _, shouldDismiss in
            if shouldDismiss {
                presentation.dismissWorkspaceCreation()
                creationPullRequest = nil
            }
        }
        .sheet(isPresented: $presentation.presenting(.createWorkspace)) {
            CreateWorkspaceView(session: session, coordinator: coordinator)
                .environment(coordinator)
        }
        .sheet(item: $creationPullRequest) { item in
            CreateWorkspaceView(session: session, coordinator: coordinator, pullRequest: item)
                .environment(coordinator)
        }
        .navigationDestination(item: $detailPullRequest) { item in
            PullRequestDetailView(
                item: item,
                connection: session.connection,
                linkedWorkspace: PullRequestListItem.linkedWorkspaces(viewModel.workspaces)[item.id]
            ) { workspaceId in
                detailPullRequest = nil
                coordinator.onSelectWorkspace(workspaceId)
            }
        }
        .sheet(isPresented: $presentation.presenting(.connections)) {
            ConnectionsView()
                .environment(coordinator)
        }
        .alert(pendingAction?.action.title ?? "Workspace", isPresented: confirmationPresented, presenting: pendingAction) { pending in
            Button("Cancel", role: .cancel) {}
            Button(pending.action.label, role: pending.action == .delete ? .destructive : nil) {
                perform(pending)
            }
            .disabledWhileReadOnly()
        } message: { pending in
            Text(pending.action.message(workspaceTitle: pending.workspace.title))
        }
        .alert("Workspace action failed", isPresented: errorPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionError ?? "Please try again.")
        }
        .onChange(of: viewModel.viewMode) { _, _ in revealedSwipeTarget = nil }
        .onChange(of: viewModel.searchText) { _, _ in revealedSwipeTarget = nil }
        .onChange(of: viewModel.showArchived) { _, _ in revealedSwipeTarget = nil }
        .visionWorkspaceAttentionSound(viewModel.workspaces)
        .preference(
            key: ConnectionBackdropPreference.self,
            value: presentation.isPresenting(.connections) ? ConnectionBackdropPreference.savedOpacity : 0
        )
    }

    private var workspacePage: some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                pageHeader
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeaderHeight = $0 }
                Section {
                    workspaceContent
                } header: {
                    if !isSearching, !showsAssistant {
                        filterBar
                        .modifier(WorkspaceListDuoLeadingInset())
                        .background(Constants.WorkspaceList.canvas(for: colorScheme))
                        .transition(.opacity)
                        .animation(reduceMotion ? nil : .easeInOut(duration: Constants.WorkspaceSearch.focusAnimationDuration), value: isFilterPinned)
                    }
                }
            }
            .padding(.bottom, isSearching ? 0 : AssistantLaunchButton.scrollClearance)
        }
        .accessibilityIdentifier("workspaces.list")
        #if !os(visionOS)
        .scrollDismissesKeyboard(.immediately)
        #endif
        .background(Constants.WorkspaceList.canvas(for: colorScheme))
        .onScrollGeometryChange(for: Bool.self) { geometry in
            pageHeaderHeight > 0 && geometry.contentOffset.y + geometry.contentInsets.top >= pageHeaderHeight
        } action: { _, isPinned in
            isFilterPinned = isPinned
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: 0)
                .background(Constants.WorkspaceList.canvas(for: colorScheme), ignoresSafeAreaEdges: .top)
                .allowsHitTesting(false)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if isSearching {
                searchInput
                    .keepsReadOnlyPillAbove()
                    .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .modifier(WorkspaceListRefresh(store: workspaceStore, isVisible: content == .workspaces))
        .refreshable {
            if showsAssistant {
                await session.assistantStore.refresh()
            } else if showsPullRequests {
                await session.pullRequestListStore.load(pullRequestQuery)
            } else {
                await workspaceStore.fetchAll()
            }
        }
        .task(id: showsPullRequests ? pullRequestQuery : nil) {
            guard showsPullRequests else { return }
            await PullRequestListContent.sync(session.pullRequestListStore, to: pullRequestQuery)
        }
        .task(id: showsAssistant) {
            if showsAssistant { await session.assistantStore.refresh() }
        }
        .onChange(of: listContent) { _, _ in
            searchFocused = false
            isSearching = false
            revealedSwipeTarget = nil
        }
        .overlay {
            if showsAssistant {
                assistantEmptyState
            } else if !showsPullRequests, viewModel.filteredWorkspaces.isEmpty,
               !(viewModel.isLoading && viewModel.workspaces.isEmpty) {
                if let message = viewModel.loadFailureMessage {
                    LoadFailureView(subject: "Workspaces", message: message, identifier: "workspaceList") {
                        await viewModel.retryLoad()
                    }
                } else if viewModel.hasSearchQuery {
                    WorkspaceSearchEmptyState()
                } else {
                    emptyState
                }
            }
        }
        .overlay(alignment: .bottom) {
            if usesIndexMenus, !isSearching { indexBottomFade }
        }
    }

    private var indexBottomFade: some View {
        let canvas = Constants.WorkspaceList.canvas(for: colorScheme)
        return LinearGradient(colors: [canvas.opacity(0), canvas], startPoint: .top, endPoint: .bottom)
            .frame(height: AssistantLaunchButton.scrollClearance)
            .ignoresSafeArea(.container, edges: .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func prepareConnectionSwitcher() {
        searchFocused = false
        isSearching = false
        revealedSwipeTarget = nil
    }

    private var emptyState: some View {
        Button("New workspace", action: createWorkspace)
            .buttonStyle(IntentButtonStyle(variant: .muted))
            .disabled(!coordinator.canCreateWorkspace)
            .accessibilityIdentifier("workspaces.empty.create")
    }

    private func workspaceRows(
        _ workspaces: [Workspace],
        showRepo: Bool = true,
        usesVisionHitTarget: Bool = true
    ) -> some View & SendableMetatype {
        let rows = workspaces.enumerated().map { index, workspace in
            let nextId = index + 1 < workspaces.count ? workspaces[index + 1].id : nil
            let content = workspaceButton(workspace, nextWorkspaceId: nextId, showRepo: showRepo, usesVisionHitTarget: usesVisionHitTarget)
            return (id: workspace.id, content: content)
        }
        return ForEach(rows, id: \.id) { @Sendable row in row.content }
    }

    @ViewBuilder
    private func workspaceButton(
        _ workspace: Workspace,
        nextWorkspaceId: String?,
        showRepo: Bool = true,
        usesVisionHitTarget: Bool = true
    ) -> some View {
        if usesVisionHitTarget {
            workspaceButtonContent(workspace, nextWorkspaceId: nextWorkspaceId, showRepo: showRepo)
                .visionListRowHitTarget()
        } else {
            workspaceButtonContent(workspace, nextWorkspaceId: nextWorkspaceId, showRepo: showRepo)
        }
    }

    private func workspaceButtonContent(_ workspace: Workspace, nextWorkspaceId: String?, showRepo: Bool) -> some View {
        WorkspaceSwipeRow(
            workspace: workspace,
            showRepo: showRepo,
            isUpdating: workspaceStore.updatingWorkspaceIDs.contains(workspace.id),
            revealedTarget: $revealedSwipeTarget,
            workspaceSwipeProgress: $workspaceSwipeProgress,
            nextWorkspaceId: nextWorkspaceId
        ) {
            searchFocused = false
            coordinator.onSelectWorkspace(workspace.id)
        } onOpenRecentAgent: {
            searchFocused = false
            coordinator.onOpenRecentWorkspaceAgent(workspace.id)
        } onAction: { action in
            searchFocused = false
            pendingAction = PendingAction(workspace: workspace, action: action)
        }
        .modifier(WorkspaceListDuoLeadingInset())
    }

    private var confirmationPresented: Binding<Bool> {
        Binding(get: { pendingAction != nil }, set: { if !$0 { pendingAction = nil } })
    }

    private var errorPresented: Binding<Bool> {
        Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })
    }

    private func perform(_ pending: PendingAction) {
        Task {
            do {
                try await workspaceStore.perform(pending.action, workspaceId: pending.workspace.id)
            } catch {
                actionError = DiagnosticErrorOwnership.alertMessage(for: error)
            }
        }
    }

    private struct PendingAction {
        let workspace: Workspace
        let action: WorkspaceAction
    }
}

struct WorkspaceListRefresh: ViewModifier {
    let store: WorkspaceStore
    let isVisible: Bool
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        let enabled = isVisible && scenePhase == .active && store.isConnected
        content.task(id: enabled) {
            if enabled { await store.refreshWhileVisible() }
        }
    }
}

private struct WorkspaceListDuoLeadingInset: ViewModifier {
    @Environment(\.workspaceUsesVerticalBar) private var usesVerticalBar

    func body(content: Content) -> some View {
        if usesVerticalBar {
            content.padding(.leading, Constants.WorkspaceList.duoLeadingInset - Constants.WorkspaceList.pageInset)
        } else {
            content
        }
    }
}

private extension WorkspaceListView {
    var titleBottomSpacing: CGFloat {
        if isSearching { return Constants.WorkspaceList.searchTitleSpacing }
        if showsAssistant { return Constants.WorkspaceList.titleBottomSpacing - Constants.WorkspaceRow.spaciousPadding }
        return usesVerticalBar ? Constants.WorkspaceList.pageInset : Constants.WorkspaceList.titleBottomSpacing
    }

    var pageHeader: some View {
        let style = isSearching ? Constants.Typography.heading2 : Constants.Typography.heading1
        let face = legibilityWeight == .bold ? style.face.legibleFace : style.face
        let font = CTFontCreateWithName(face.rawValue as CFString, isSearching ? compactHeadingSize : headingSize, nil)
        return HStack {
            WorkspaceTextTrimLayout(capHeight: CTFontGetCapHeight(font)) {
                Text(pageTitle)
                    .interFont(style)
                    .tracking(isSearching ? compactHeadingTracking : headingTracking)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("workspaces.title")
                    .accessibilityAction(named: Text("Switch connection")) {
                        presentation.setPresenting(.switcher, true)
                    }
            }
            Spacer(minLength: 0)
            if isSearching, showsHeaderMenu { pageMenu } else if showsHeaderMenu {
                Color.clear.frame(width: Constants.Accessibility.minimumTapTarget, height: 0)
            }
        }
        .overlay(alignment: .trailing) {
            if !isSearching, showsHeaderMenu { pageMenu }
        }
        .padding(.top, isSearching ? Constants.WorkspaceList.searchTitleSpacing : Constants.WorkspaceList.titleTopSpacing)
        .padding(.bottom, titleBottomSpacing)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Theme.foreground(for: colorScheme))
        .padding(.horizontal, Constants.WorkspaceList.pageInset)
        .modifier(WorkspaceListDuoLeadingInset())
    }

    func createWorkspace() {
        presentation.createWorkspace(canCreate: coordinator.canCreateWorkspace)
    }

    var pageMenu: some View {
        WorkspaceListMenu(
            showArchived: $viewModel.showArchived,
            canCreateWorkspace: coordinator.canCreateWorkspace,
            onCreateWorkspace: createWorkspace,
            onRecentAgents: {
                prepareConnectionSwitcher()
                openAgentHistory()
            },
            onRecentConnections: {
                prepareConnectionSwitcher()
                presentation.setPresenting(.switcher, true)
            },
            content: $listContent,
            showsClosedPullRequests: $showsClosedPullRequests,
            groupsPullRequestsByProject: $groupsPullRequestsByProject
        )
    }

    var usesIndexMenus: Bool { floatingLaunch != nil }
    var showsHeaderMenu: Bool { !usesVerticalBar && !usesIndexMenus }

    var content: WorkspaceListContentKind {
        if sessionContent == .assistant, usesIndexMenus, coordinator.canUseAssistant { return .assistant }
        return listContent == .assistant ? .workspaces : listContent
    }

    func show(_ kind: WorkspaceListContentKind) {
        if kind == .assistant {
            sessionContent = .assistant
        } else {
            sessionContent = nil
            listContent = kind
        }
    }

    var showsPullRequests: Bool { content == .pullRequests }
    var showsAssistant: Bool { content == .assistant }

    var pageTitle: String {
        switch content {
        case .assistant: "Assistant"
        case .pullRequests: "Pull requests"
        case .workspaces: "Workspaces"
        }
    }

    var indexHiddenActions: Set<HomeActionTiles.Action> {
        guard usesIndexMenus else { return [] }
        return [.workspace, .appearance]
    }

    var indexCreateAction: FloatingCreateAction? {
        guard usesIndexMenus else { return nil }
        if showsAssistant {
            let store = session.assistantStore
            return FloatingCreateAction(
                label: "New chat",
                identifier: "assistant.create",
                isEnabled: !store.isCreating && store.hasLoaded,
                perform: createAssistantThread
            )
        }
        return FloatingCreateAction(
            label: "New workspace",
            identifier: "workspaces.create",
            isEnabled: coordinator.canCreateWorkspace,
            perform: createWorkspace
        )
    }

    func createAssistantThread() {
        Task {
            if let id = await session.assistantStore.createThread() {
                coordinator.onSelectAssistant(agentId: id)
            }
        }
    }

    @ViewBuilder var assistantEmptyState: some View {
        let store = session.assistantStore
        if store.threads.isEmpty {
            if store.isLoading || !store.hasLoaded {
                ProgressView()
                    .accessibilityIdentifier("assistant.list.loading")
            } else if store.errorMessage == nil {
                Button("New chat", action: createAssistantThread)
                    .buttonStyle(IntentButtonStyle(variant: .muted))
                    .disabled(store.isCreating)
                    .disabledWhileReadOnly()
                    .accessibilityIdentifier("assistant.list.empty.create")
            }
        }
    }

    var pullRequestQuery: PullRequestListStore.Query {
        PullRequestListStore.Query(
            repositories: PullRequestListRepository.scope(viewModel.workspaces),
            filter: pullRequestFilter,
            showsClosed: showsClosedPullRequests,
            text: pullRequestSearchText
        )
    }

    @ViewBuilder var filterBar: some View {
        if showsPullRequests {
            WorkspaceSearchBar(
                viewMode: $pullRequestFilter,
                isSearching: $isSearching,
                horizontalPadding: Constants.WorkspaceList.pageInset,
                isCompact: isFilterPinned,
                identifierPrefix: "pullRequests.filter",
                accessibilityTitle: "Pull request filter",
                searchLabel: "Search pull requests"
            )
        } else {
            WorkspaceSearchBar(
                viewMode: $viewModel.viewMode,
                isSearching: $isSearching,
                horizontalPadding: Constants.WorkspaceList.pageInset,
                isCompact: isFilterPinned
            )
        }
    }

    @ViewBuilder var searchInput: some View {
        if showsPullRequests {
            WorkspaceSearchInput(
                text: $pullRequestSearchText,
                isSearching: $isSearching,
                isFocused: $searchFocused,
                placeholder: "Search pull requests",
                identifierPrefix: "pullRequests.search"
            )
        } else {
            WorkspaceSearchInput(text: $viewModel.searchText, isSearching: $isSearching, isFocused: $searchFocused)
        }
    }
}

private extension WorkspaceListView {
    @ViewBuilder var workspaceContent: some View {
        if showsAssistant {
            if let error = session.assistantStore.errorMessage {
                AssistantErrorBanner(error: error) { Task { await session.assistantStore.refresh() } }
            }
            AssistantThreadList(store: session.assistantStore) { id in
                coordinator.onSelectAssistant(agentId: id)
            }
        } else if showsPullRequests {
            PullRequestListContent(
                store: session.pullRequestListStore,
                query: pullRequestQuery,
                workspaces: viewModel.workspaces,
                groupsByProject: groupsPullRequestsByProject
            ) { workspaceId in
                searchFocused = false
                coordinator.onSelectWorkspace(workspaceId)
            } onOpenDetail: { item in
                searchFocused = false
                detailPullRequest = item
            } onOpenAgent: { workspaceId in
                searchFocused = false
                coordinator.onOpenRecentWorkspaceAgent(workspaceId)
            } onCreateWorkspace: { item in
                searchFocused = false
                if coordinator.canCreateWorkspace { creationPullRequest = item }
            }
        } else if viewModel.isLoading, viewModel.workspaces.isEmpty {
            ProgressView {
                Text("Loading workspaces…").interFont(Constants.Typography.bodyS)
            }
            .frame(maxWidth: .infinity, minHeight: Constants.WorkspaceList.emptyStateHeight)
        } else if !viewModel.filteredWorkspaces.isEmpty {
            workspaceSections
        }
    }

    @ViewBuilder
    var workspaceSections: some View {
        switch viewModel.viewMode {
        case .recent:
            if !isSearching {
                Color.clear
                    .frame(height: Constants.WorkspaceList.recentTopSpacing)
                    .accessibilityHidden(true)
            }
            workspaceRows(viewModel.filteredWorkspaces)
        case .repo:
            groupSections(viewModel.groupedByRepo, mode: .repo) { workspaceRows($0, showRepo: false) }
        case .status:
            groupSections(viewModel.groupedByStatus, mode: .status) { workspaceRows($0, usesVisionHitTarget: false) }
        }
    }

    func groupSections<Rows: View & SendableMetatype>(
        _ grouped: [(String, [Workspace])],
        mode: ViewMode,
        @ViewBuilder rows: ([Workspace]) -> Rows
    ) -> some View {
        let groups = grouped.map { title, workspaces in
            let isExpanded = viewModel.isGroupExpanded(title, in: mode)
            let heading = WorkspaceListGroupHeading(
                title: title, mode: mode, isExpanded: isExpanded, isToggleEnabled: !viewModel.hasSearchQuery
            ) { viewModel.toggleGroup(title, in: mode) }
            return (id: title, heading: heading.modifier(WorkspaceListDuoLeadingInset()),
                    isExpanded: isExpanded, rows: rows(workspaces))
        }
        return ForEach(groups, id: \.id) { @Sendable group in
            group.heading
            if group.isExpanded { group.rows }
        }
    }
}
