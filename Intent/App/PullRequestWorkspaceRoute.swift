import SwiftUI

struct PullRequestWorkspaceRoute {
    let isPresented: Binding<Bool>
    let destination: AnyView
    let open: (String) -> Void
}

extension EnvironmentValues {
    @Entry var pullRequestWorkspaceRoute: PullRequestWorkspaceRoute?
}

private struct PullRequestWorkspaceDestination: ViewModifier {
    let route: PullRequestWorkspaceRoute?

    func body(content: Content) -> some View {
        if let route {
            content.navigationDestination(isPresented: route.isPresented) { route.destination }
        } else {
            content
        }
    }
}

extension View {
    func pullRequestWorkspaceDestination(_ route: PullRequestWorkspaceRoute?) -> some View {
        modifier(PullRequestWorkspaceDestination(route: route))
    }
}
