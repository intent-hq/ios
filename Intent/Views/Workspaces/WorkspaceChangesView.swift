import SwiftUI

enum WorkspaceChangesLayout {
    static let treeIconSize: CGFloat = 16
    static let sectionSpacing: CGFloat = 8
    static let statsSpacing: CGFloat = 6
    static let lineNumberWidth: CGFloat = 32
    static let diffTintOpacity = 0.12
    static let shortHashLength = 7
    static let iconBaselineRatio: CGFloat = 0.3
}

struct WorkspaceChangesView: View {
    let workspaceId: String
    let store: WorkspaceChangesStore
    var baseRef: String?
    var pullRequests: [PullRequestListItem] = []
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.openURL) private var openURL
    @Environment(\.openPullRequest) private var openPullRequest
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedFile: WorkspaceChange?
    @State private var selectedCommit: WorkspaceCommit?
    @State private var areCommitsExpanded = true
    @State private var arePullRequestsExpanded = true
    @State private var isRepositoryExpanded = true
    @ScaledMetric(relativeTo: .body) private var pullRequestIconSize = WorkspaceChangesLayout.treeIconSize

    var body: some View {
        LazyVStack(alignment: .leading, spacing: CreateWorkspaceRepoStyle.sectionSpacing) {
            pullRequestsSection
            repositorySection
            if let error = store.errorMessage {
                VStack(alignment: .leading, spacing: WorkspaceDetailStyle.headingSpacing) {
                    Text(error).interFont(Constants.Typography.bodyS).foregroundStyle(secondary)
                    Button("Retry") { Task { await store.refresh(workspaceId: workspaceId) } }
                        .buttonStyle(IntentButtonStyle(variant: .secondary))
                        .disabledWhileReadOnly()
                }
            }
            if !store.hasLoaded, store.isLoading || store.errorMessage == nil {
                ProgressView {
                    Text("Loading changes…").interFont(Constants.Typography.bodyS)
                }
                .availableWhenReconnected(isMissing: true)
            } else if store.hasLoaded {
                fileSection("Unstaged", identifier: "unstaged", files: store.unstagedChanges)
                fileSection("Staged", identifier: "staged", files: store.stagedChanges)
                branchSection
                commitsSection
                if store.isTruncated {
                    Text("Some changed files could not be listed. Open the desktop app to see all changes.")
                        .interFont(Constants.Typography.bodyS)
                        .foregroundStyle(secondary)
                }
            }
        }
        .foregroundStyle(WorkspaceDetailStyle.foreground(for: colorScheme))
        .padding(.horizontal, WorkspaceDetailStyle.pageInset)
        .padding(.bottom, WorkspaceDetailStyle.pageInset)
        .task(id: workspaceId) {
            store.baseRef = baseRef
            await store.startObserving(workspaceId: workspaceId)
        }
        .onReconnect {
            if store.errorMessage != nil { Task { await store.refresh(workspaceId: workspaceId) } }
        }
        .onDisappear {
            store.stopObserving(preservingSnapshot: coordinator.workspaceChange?.workspaceId == workspaceId)
        }
        .onChange(of: store.selectedRootId) { _, _ in
            selectedFile = nil
            selectedCommit = nil
            if coordinator.workspaceChange?.workspaceId == workspaceId { coordinator.workspaceChange = nil }
        }
        .onChange(of: baseRef) { _, ref in
            store.baseRef = ref
            Task { await store.refresh(workspaceId: workspaceId) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await store.refresh(workspaceId: workspaceId) }
            }
        }
        .sheet(item: $selectedFile) { file in
            NavigationStack {
                WorkspaceFileDiffView(
                    loader: loader,
                    path: file.path,
                    staged: file.stage == "staged",
                    isBinary: file.isBinary,
                    branchBase: file.branchBase
                )
                .navigationTitle(file.diffTitle)
                .toolbarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        IntentIconButton(icon: .close, label: "Done") { selectedFile = nil }
                    }
                    .intentToolbarSurface()
                }
            }
        }
        .sheet(item: $selectedCommit) { commit in
            NavigationStack {
                WorkspaceCommitDiffView(loader: loader, commit: commit)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            IntentIconButton(icon: .arrowLeft, label: "Back", showsBackground: false) { selectedCommit = nil }
                                .accessibilityIdentifier("commit.back")
                        }
                        .intentToolbarSurface()
                    }
            }
        }
    }

    private var loader: WorkspaceDiffLoader {
        WorkspaceDiffLoader(connectionManager: store.connectionManager, workspaceId: workspaceId, gitRootId: store.selectedRootId)
    }

    @ViewBuilder
    private var pullRequestsSection: some View {
        if !pullRequests.isEmpty {
            let showsRepository = Set(pullRequests.map { "\($0.owner)/\($0.repo)".lowercased() }).count > 1
            WorkspaceChangesSection(
                title: "Pull Requests",
                count: pullRequests.count,
                identifier: "pullRequests",
                isExpanded: $arePullRequestsExpanded
            ) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(pullRequests) { item in
                        pullRequestRow(item, showsRepository: showsRepository)
                            .overlay(alignment: .bottom) {
                                if item.id != pullRequests.last?.id { rowDivider }
                            }
                    }
                }
            }
        }
    }

    private func pullRequestRow(_ item: PullRequestListItem, showsRepository: Bool) -> some View {
        let iconBaseline = pullRequestIconSize * WorkspaceChangesLayout.iconBaselineRatio
        return Button {
            if let openPullRequest {
                openPullRequest(item)
            } else if let url = item.url {
                openURL(url)
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: CreateWorkspaceFormStyle.rowSpacing) {
                Image(WorkspaceRowView.pillImage(for: item.status))
                    .resizable()
                    .scaledToFit()
                    .frame(width: pullRequestIconSize, height: pullRequestIconSize)
                    .foregroundStyle(PullRequestRowView.stateColor(item.status, colorScheme: colorScheme, contrast: contrast))
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + iconBaseline }
                    .accessibilityHidden(true)
                WorkspaceChangesRow(title: item.title) {
                    HStack(spacing: WorkspaceChangesLayout.statsSpacing) {
                        Text(showsRepository ? "\(item.repo) #\(item.number)" : "#\(item.number)")
                        Text(item.status.rawValue.capitalized)
                        if let updated = ISO8601DateFormatter.lenientDate(from: item.updatedAt)?.relativeFormatted {
                            Text(updated)
                        }
                    }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityHint("Opens the pull request")
        .accessibilityIdentifier("changes.pullRequest.\(item.id)")
    }

    @ViewBuilder
    private var repositorySection: some View {
        if store.roots.contains(where: \.isSubmodule) {
            WorkspaceChangesSection(title: "Repository", identifier: "repository", isExpanded: $isRepositoryExpanded) {
                Menu {
                    Picker("Repository", selection: repositorySelection) {
                        Text("Main repository").tag("")
                        ForEach(store.roots) { root in
                            Text(root.displayName).tag(root.id)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    CreateWorkspaceChoiceLabel(title: repositoryName, surface: WorkspaceDetailStyle.surface(for: colorScheme))
                }
                .buttonStyle(IntentContentButtonStyle())
                .accessibilityLabel("Repository")
                .accessibilityValue(repositoryName)
                .accessibilityIdentifier("changes.repository")
                if let error = store.repositoryErrorMessage {
                    Text(error).interFont(Constants.Typography.bodyS).foregroundStyle(secondary)
                    Button("Reload repositories") { Task { await store.refresh(workspaceId: workspaceId) } }
                        .buttonStyle(IntentButtonStyle(variant: .secondary))
                }
            }
        }
    }

    private var repositoryName: String {
        store.roots.first { $0.id == store.selectedRootId }?.displayName ?? String(localized: "Main repository")
    }

    private var secondary: Color {
        WorkspaceDetailStyle.secondary(for: colorScheme, contrast: contrast)
    }

    private var repositorySelection: Binding<String> {
        Binding(
            get: { store.selectedRootId ?? "" },
            set: { id in Task { await store.selectRoot(id: id.isEmpty ? nil : id) } }
        )
    }

    private var commitsSection: some View {
        let commits = store.commits
        let divider = rowDivider
        let rows = commits.map { commit in
            let showsDivider = commit.id != commits.last?.id
            let content = commitRow(commit)
                .overlay(alignment: .bottom) {
                    if showsDivider { divider }
                }
            return (id: commit.id, content: content)
        }
        return WorkspaceChangesSection(title: "Commits", count: commits.count, identifier: "commits", isExpanded: $areCommitsExpanded) {
            if commits.isEmpty {
                Text("No workspace commits yet")
                    .interFont(Constants.Typography.bodyS)
                    .foregroundStyle(secondary)
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows, id: \.id) { @Sendable row in row.content }
            }
            if store.hasMoreCommits {
                Button {
                    Task { await store.loadMoreCommits() }
                } label: {
                    HStack(spacing: CreateWorkspaceFormStyle.rowSpacing) {
                        if store.isLoadingMore { ProgressView() }
                        Text("Load more commits")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(IntentButtonStyle(variant: .secondary))
                .disabled(store.isLoadingMore)
            }
        }
    }

    private func commitRow(_ commit: WorkspaceCommit) -> some View {
        Button {
            if coordinator.usesIPadShell {
                coordinator.onSelectWorkspaceCommit(commit, workspaceId: workspaceId, gitRootId: store.selectedRootId)
            } else {
                selectedCommit = commit
            }
        } label: {
            WorkspaceChangesRow(title: commit.message.components(separatedBy: "\n").first ?? commit.message) {
                metadataLayout {
                    HStack(spacing: WorkspaceChangesLayout.statsSpacing) {
                        Text(commit.author)
                            .fixedSize(horizontal: false, vertical: true)
                        if commit.agentId != nil {
                            Image(systemName: "person.crop.circle.badge.checkmark")
                                .accessibilityLabel("Agent commit")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: WorkspaceChangesLayout.statsSpacing) {
                        Text(String(commit.hash.prefix(WorkspaceChangesLayout.shortHashLength))).monospaced()
                        if commit.isPushedKnown {
                            Text(commit.isPushed ? "Pushed" : "Local")
                        }
                    }
                }
            }
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityHint("Opens the commit diff")
    }

    private var metadataLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: WorkspaceChangesLayout.statsSpacing))
            : AnyLayout(HStackLayout(alignment: .top, spacing: CreateWorkspaceFormStyle.rowSpacing))
    }

    private var rowDivider: some View {
        CreateWorkspaceRepoStyle.divider(for: colorScheme)
            .frame(height: CreateWorkspaceRepoStyle.dividerHeight)
            .accessibilityHidden(true)
    }
}

extension WorkspaceChangesView {
    @ViewBuilder
    private var branchSection: some View {
        if let diff = store.branchDiff {
            fileSection(
                "Diff",
                identifier: "branch",
                files: diff.changes,
                emptyText: diff.base.baseRef.map { String(localized: "No changes since \($0)") }
            )
        }
    }

    private func fileSection(
        _ title: String,
        identifier: String,
        files: [WorkspaceChange],
        emptyText: String? = nil
    ) -> some View {
        WorkspaceChangesFileTree(
            title: title,
            identifier: identifier,
            files: files,
            emptyText: emptyText,
            scope: "\(workspaceId):\(store.selectedRootId ?? "")"
        ) { file in
            if coordinator.usesIPadShell {
                coordinator.onSelectWorkspaceFileDiff(file, workspaceId: workspaceId, gitRootId: store.selectedRootId)
            } else {
                selectedFile = file
            }
        }
    }
}

private struct WorkspaceChangesRow<Detail: View>: View {
    let title: String
    @ViewBuilder let detail: () -> Detail
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: CreateWorkspaceRepoStyle.rowTextSpacing) {
            Text(title)
                .interFont(Constants.Typography.bodySEmphasized)
                .tracking(CreateWorkspaceRepoStyle.nameTracking)
                .foregroundStyle(WorkspaceDetailStyle.foreground(for: colorScheme))
                .fixedSize(horizontal: false, vertical: true)
            detail()
                .font(Constants.Typography.subtextXXS.font)
                .tracking(CreateWorkspaceRepoStyle.fullNameTracking)
                .foregroundStyle(WorkspaceDetailStyle.secondary(for: colorScheme, contrast: contrast))
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, CreateWorkspaceFormStyle.pagePadding)
        .frame(maxWidth: .infinity, minHeight: CreateWorkspaceRepoStyle.rowMinimumHeight, alignment: .leading)
        .contentShape(.rect)
    }
}

struct WorkspaceChangeStats: View {
    let additions: Int
    let deletions: Int

    var body: some View {
        HStack(spacing: WorkspaceChangesLayout.statsSpacing) {
            Text("+\(additions)").foregroundStyle(.green)
            Text("−\(deletions)").foregroundStyle(.red)
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(additions) additions, \(deletions) deletions")
    }
}
