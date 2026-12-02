import SwiftUI

extension View {
    func pullRequestLinkRouting(inIPadDetail: Bool = false) -> some View {
        modifier(PullRequestLinkRouting(inIPadDetail: inIPadDetail))
    }
}

struct OpenPullRequestAction {
    let inIPadDetail: Bool
    let coordinator: AppCoordinator
    let pushed: Binding<PullRequestListItem?>

    func callAsFunction(_ item: PullRequestListItem) {
        if inIPadDetail {
            coordinator.onSelectIPadPullRequest(item)
        } else {
            pushed.wrappedValue = item
        }
    }
}

extension EnvironmentValues {
    @Entry var openPullRequest: OpenPullRequestAction?
}

private struct PullRequestLinkRouting: ViewModifier {
    let inIPadDetail: Bool
    @Environment(BackendSession.self) private var session
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.openURL) private var inheritedOpenURL
    @State private var pushed: PullRequestListItem?

    private var show: OpenPullRequestAction {
        OpenPullRequestAction(inIPadDetail: inIPadDetail, coordinator: coordinator, pushed: $pushed)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.openURL, OpenURLAction(handler: open))
            .environment(\.openPullRequest, show)
            .navigationDestination(item: $pushed) { detail($0) }
    }

    private func open(_ url: URL) -> OpenURLAction.Result {
        guard let tracked = PullRequestListItem.tracked(url: url, in: session.workspaceStore.workspaces) else {
            inheritedOpenURL(url)
            return .handled
        }
        show(tracked.item)
        return .handled
    }

    private func detail(_ item: PullRequestListItem) -> some View {
        PullRequestDetailView(
            item: item,
            connection: session.connection,
            linkedWorkspace: PullRequestListItem.linkedWorkspaces(session.workspaceStore.workspaces)[item.id]
        ) { workspaceId in
            pushed = nil
            coordinator.onSelectWorkspace(workspaceId)
        }
    }
}
