#if os(iOS)
@testable import Intent
import Observation
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct DuoVerticalToolbarHostTests {
    @Test func toolbarHostPassesContentTouchesThroughAndPreservesSafeAreas() async throws {
        let state = FixtureState()
        let underView = UIButton(type: .system)
        let fixture = ToolbarHostFixture(state: state, underView: underView)
        let mounted = try mount(fixture)
        defer { mounted.teardown() }

        try await waitUntil("the embedded navigation controller to host the rail item") {
            mounted.window.layoutIfNeeded()
            guard let navigation = navigationController(in: mounted.host) else { return false }
            return !bottomCustomToolbarItems(in: navigation).isEmpty
        }

        let navigation = try #require(navigationController(in: mounted.host))
        let passThrough = try #require(findPassThroughView(in: mounted.host.view))
        #expect(navigation.interactivePopGestureRecognizer?.isEnabled == false)
        #expect(navigation.view.safeAreaInsets == mounted.window.safeAreaInsets)
        #expect(trailingBarButtonItems(in: navigation).isEmpty)

        let topView = try #require(navigation.topViewController?.view)
        var cursor: UIView? = topView
        while let current = cursor {
            #expect(current.backgroundColor == .clear)
            #expect(!current.isOpaque)
            if current === passThrough { break }
            cursor = current.superview
        }

        let center = CGPoint(x: mounted.window.bounds.midX, y: mounted.window.bounds.midY)
        let centerHit = mounted.window.hitTest(center, with: nil)
        #expect(centerHit === underView)

        #expect(!DuoVerticalToolbarPassThroughView.shouldCaptureHit(passThrough, in: passThrough, navigation: navigation))
        #expect(!DuoVerticalToolbarPassThroughView.shouldCaptureHit(navigation.view, in: passThrough, navigation: navigation))
        #expect(!DuoVerticalToolbarPassThroughView.shouldCaptureHit(navigation.navigationBar, in: passThrough, navigation: navigation))
        #expect(!DuoVerticalToolbarPassThroughView.shouldCaptureHit(navigation.toolbar, in: passThrough, navigation: navigation))
        #expect(!DuoVerticalToolbarPassThroughView.shouldCaptureHit(topView, in: passThrough, navigation: navigation))

        let barButton = UIButton(frame: CGRect(x: 0, y: 0, width: 48, height: 48))
        navigation.toolbar.addSubview(barButton)
        defer { barButton.removeFromSuperview() }
        #expect(DuoVerticalToolbarPassThroughView.shouldCaptureHit(barButton, in: passThrough, navigation: navigation))

        if let customView = bottomCustomToolbarItems(in: navigation).compactMap(\.customView).first {
            #expect(DuoVerticalToolbarPassThroughView.shouldCaptureHit(customView, in: passThrough, navigation: navigation))
        }
    }

    @Test func toolbarHostTogglesRailItemWithVisibilityAndMenuState() async throws {
        let state = FixtureState()
        let fixture = ToolbarHostFixture(state: state, underView: UIButton(type: .system))
        let mounted = try mount(fixture)
        defer { mounted.teardown() }

        try await waitUntil("the initial rail item to mount") {
            mounted.window.layoutIfNeeded()
            guard let navigation = navigationController(in: mounted.host) else { return false }
            return bottomCustomToolbarItems(in: navigation).count == 1
        }
        let navigation = try #require(navigationController(in: mounted.host))
        #expect(trailingBarButtonItems(in: navigation).isEmpty)

        state.isLauncherEnabled = true
        try await waitUntil("the launcher item to mount below the rail item") {
            mounted.window.layoutIfNeeded()
            return bottomCustomToolbarItems(in: navigation).count == 2
        }

        state.isMenuOpen = true
        try await waitUntil("all bottom bar items to hide while the action menu is open") {
            mounted.window.layoutIfNeeded()
            return bottomCustomToolbarItems(in: navigation).isEmpty
        }
        #expect(navigationController(in: mounted.host) === navigation)

        state.isMenuOpen = false
        try await waitUntil("the rail and launcher items to reappear when the action menu closes") {
            mounted.window.layoutIfNeeded()
            return bottomCustomToolbarItems(in: navigation).count == 2
        }

        state.showsRail = false
        try await waitUntil("the rail item to hide while keeping the launcher item") {
            mounted.window.layoutIfNeeded()
            return bottomCustomToolbarItems(in: navigation).count == 1
        }

        state.isLauncherEnabled = false
        try await waitUntil("all bottom bar items to hide when unfocused and launcher disabled") {
            mounted.window.layoutIfNeeded()
            return bottomCustomToolbarItems(in: navigation).isEmpty
        }

        state.showsRail = true
        state.hasRail = false
        try await waitUntil("the rail item to remain hidden without rail content") {
            mounted.window.layoutIfNeeded()
            return bottomCustomToolbarItems(in: navigation).isEmpty
        }

        state.hasRail = true
        try await waitUntil("the rail item to reappear when rail content returns") {
            mounted.window.layoutIfNeeded()
            return bottomCustomToolbarItems(in: navigation).count == 1
        }
        #expect(navigationController(in: mounted.host) === navigation)
    }

    @MainActor
    @Observable
    final class FixtureState {
        var showsRail = true
        var hasRail = true
        var isLauncherEnabled = false
        var isMenuOpen = false
    }

    private struct ToolbarHostFixture: View {
        let state: FixtureState
        let underView: UIButton

        private var menuBinding: Binding<Bool> {
            Binding(get: { state.isMenuOpen }, set: { state.isMenuOpen = $0 })
        }

        var body: some View {
            ZStack {
                UnderlyingButtonView(button: underView)
                    .ignoresSafeArea()
                DuoVerticalToolbarHost(
                    rail: state.hasRail ? AnyView(
                        IntentIconButton(icon: .arrowLeft, label: "Back to workspaces", showsBackground: false) {}
                            .frame(width: IPadShellLayout.railWidth, height: IPadShellLayout.railWidth)
                            .accessibilityIdentifier("workspaceDetail.back")
                    ) : nil,
                    showsRail: state.showsRail,
                    isLauncherEnabled: state.isLauncherEnabled
                )
                .ignoresSafeArea()
            }
            .environment(\.workspaceActionMenuPresented, menuBinding)
        }
    }

    private struct UnderlyingButtonView: UIViewRepresentable {
        let button: UIButton

        func makeUIView(context _: Context) -> UIButton { button }
        func updateUIView(_: UIButton, context _: Context) {}
    }

    private struct MountedHost<Content: View> {
        let window: UIWindow
        let host: UIHostingController<Content>
        let teardown: () -> Void
    }

    private func mount<Content: View>(_ content: Content) throws -> MountedHost<Content> {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKey = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: content)
        window.rootViewController = host
        window.makeKeyAndVisible()
        return MountedHost(window: window, host: host) {
            window.isHidden = true
            window.rootViewController = nil
            previousKey?.makeKey()
        }
    }

    private func navigationController(in controller: UIViewController) -> UINavigationController? {
        if let navigation = controller as? UINavigationController { return navigation }
        return controller.children.lazy.compactMap { navigationController(in: $0) }.first
    }

    private func findPassThroughView(in view: UIView) -> DuoVerticalToolbarPassThroughView? {
        if let match = view as? DuoVerticalToolbarPassThroughView { return match }
        return view.subviews.lazy.compactMap { findPassThroughView(in: $0) }.first
    }

    private func trailingBarButtonItems(in navigation: UINavigationController) -> [UIBarButtonItem] {
        guard let item = navigation.navigationBar.topItem else { return [] }
        return (item.rightBarButtonItems ?? []) + item.trailingItemGroups.flatMap(\.barButtonItems)
    }

    private func bottomCustomToolbarItems(in navigation: UINavigationController) -> [UIBarButtonItem] {
        (navigation.topViewController?.toolbarItems ?? []).filter { $0.customView != nil }
    }
}
#endif
