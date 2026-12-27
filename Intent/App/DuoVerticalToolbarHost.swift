#if os(iOS)
import Observation
import SwiftUI
import UIKit

struct DuoVerticalToolbarHost: View {
    let rail: AnyView?
    let showsRail: Bool
    let isLauncherEnabled: Bool
    @Environment(AppCoordinator.self) private var coordinator: AppCoordinator?
    @Environment(BackendSession.self) private var session: BackendSession?
    @Environment(ComposerCoverage.self) private var composerCoverage: ComposerCoverage?
    @Environment(ReadOnlyPillClearance.self) private var readOnlyPillClearance: ReadOnlyPillClearance?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isRemoteReadOnly) private var isRemoteReadOnly
    @Environment(\.workspaceActionMenuPresented) private var menuPresented

    var body: some View {
        DuoVerticalToolbarRepresentable(
            configuration: DuoVerticalToolbarConfiguration(
                rail: rail,
                showsRail: showsRail,
                isLauncherEnabled: isLauncherEnabled,
                colorScheme: colorScheme,
                dynamicTypeSize: dynamicTypeSize,
                isRemoteReadOnly: isRemoteReadOnly,
                menuPresented: menuPresented,
                coordinator: coordinator,
                session: session,
                composerCoverage: composerCoverage,
                readOnlyPillClearance: readOnlyPillClearance
            )
        )
    }
}

private struct DuoVerticalToolbarConfiguration {
    let rail: AnyView?
    let showsRail: Bool
    let isLauncherEnabled: Bool
    let colorScheme: ColorScheme
    let dynamicTypeSize: DynamicTypeSize
    let isRemoteReadOnly: Bool
    let menuPresented: Binding<Bool>?
    let coordinator: AppCoordinator?
    let session: BackendSession?
    let composerCoverage: ComposerCoverage?
    let readOnlyPillClearance: ReadOnlyPillClearance?
}

@MainActor
@Observable
private final class DuoVerticalToolbarState {
    var rail: AnyView?
    var showsRail: Bool
    var isLauncherEnabled: Bool
    var colorScheme: ColorScheme
    var dynamicTypeSize: DynamicTypeSize
    var isRemoteReadOnly: Bool
    var menuPresented: Binding<Bool>?
    var coordinator: AppCoordinator?
    var session: BackendSession?
    var composerCoverage: ComposerCoverage?
    var readOnlyPillClearance: ReadOnlyPillClearance?

    init(configuration: DuoVerticalToolbarConfiguration) {
        rail = configuration.rail
        showsRail = configuration.showsRail
        isLauncherEnabled = configuration.isLauncherEnabled
        colorScheme = configuration.colorScheme
        dynamicTypeSize = configuration.dynamicTypeSize
        isRemoteReadOnly = configuration.isRemoteReadOnly
        menuPresented = configuration.menuPresented
        coordinator = configuration.coordinator
        session = configuration.session
        composerCoverage = configuration.composerCoverage
        readOnlyPillClearance = configuration.readOnlyPillClearance
    }

    func apply(_ configuration: DuoVerticalToolbarConfiguration) {
        rail = configuration.rail
        showsRail = configuration.showsRail
        isLauncherEnabled = configuration.isLauncherEnabled
        colorScheme = configuration.colorScheme
        dynamicTypeSize = configuration.dynamicTypeSize
        isRemoteReadOnly = configuration.isRemoteReadOnly
        menuPresented = configuration.menuPresented
        coordinator = configuration.coordinator
        session = configuration.session
        composerCoverage = configuration.composerCoverage
        readOnlyPillClearance = configuration.readOnlyPillClearance
    }
}

private struct DuoVerticalToolbarContent: View {
    let state: DuoVerticalToolbarState

    private var isMenuOpen: Bool {
        state.menuPresented?.wrappedValue ?? false
    }

    private var showsBottomRail: Bool {
        state.showsRail && !isMenuOpen && state.rail != nil
    }

    private var showsLauncher: Bool {
        state.isLauncherEnabled && state.menuPresented != nil && !isMenuOpen
    }

    var body: some View {
        NavigationStack {
            toolbarRoot
        }
        .environment(\.colorScheme, state.colorScheme)
        .environment(\.dynamicTypeSize, state.dynamicTypeSize)
        .environment(\.isRemoteReadOnly, state.isRemoteReadOnly)
        .environment(\.workspaceActionMenuPresented, state.menuPresented)
        .environment(\.usesDuoContextualRail, true)
        .environment(\.conversationPresentation, .iPad)
        .environment(\.isIPadPaneVisible, true)
        .environment(state.coordinator)
        .environment(state.session)
        .environment(state.composerCoverage)
        .environment(state.readOnlyPillClearance)
    }

    private var toolbarRoot: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .background {
                DuoVerticalToolbarNavigationConfigurator()
                    .frame(width: 0, height: 0)
            }
            .containerBackground(.clear, for: .navigation)
            .navigationTitle("")
            .toolbar(removing: .title)
            .toolbarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarBackground(.hidden, for: .bottomBar)
            .toolbar { toolbarContent }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if #available(iOS 27.1, *) {
            if showsBottomRail || showsLauncher {
                ToolbarSpacer(.flexible, placement: .bottomBar)
                    .axisBehavior(.verticalPreferred)
            }
            if showsBottomRail, let rail = state.rail {
                ToolbarItem(placement: .bottomBar) {
                    rail
                }
                .axisBehavior(.verticalPreferred)
                .sharedBackgroundVisibility(.hidden)
                .contentMarginsRemoved()
            }
            if showsLauncher, let menuPresented = state.menuPresented {
                ToolbarItem(placement: .bottomBar) {
                    AssistantLaunchButton(isOpen: false, isInVerticalBar: true) {
                        menuPresented.wrappedValue = true
                    }
                }
                .axisBehavior(.verticalPreferred)
                .sharedBackgroundVisibility(.hidden)
                .contentMarginsRemoved()
            }
        } else if showsBottomRail, let rail = state.rail {
            ToolbarItem(placement: .topBarTrailing) {
                rail
            }
            .intentToolbarSurface()
        }
    }
}

private struct DuoVerticalToolbarRepresentable: UIViewControllerRepresentable {
    let configuration: DuoVerticalToolbarConfiguration

    func makeUIViewController(context _: Context) -> DuoVerticalToolbarController {
        DuoVerticalToolbarController(configuration: configuration)
    }

    func updateUIViewController(_ controller: DuoVerticalToolbarController, context _: Context) {
        controller.update(with: configuration)
    }
}

@MainActor
private final class DuoVerticalToolbarController: UIViewController {
    private let state: DuoVerticalToolbarState
    private let hostingController: UIHostingController<DuoVerticalToolbarContent>
    private let passThroughView = DuoVerticalToolbarPassThroughView()

    init(configuration: DuoVerticalToolbarConfiguration) {
        let state = DuoVerticalToolbarState(configuration: configuration)
        self.state = state
        hostingController = UIHostingController(rootView: DuoVerticalToolbarContent(state: state))
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    override func loadView() {
        passThroughView.backgroundColor = .clear
        passThroughView.isOpaque = false
        passThroughView.navigationControllerProvider = { [weak self] in
            self?.embeddedNavigationController
        }
        view = passThroughView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(hostingController)
        hostingController.view.backgroundColor = .clear
        hostingController.view.isOpaque = false
        hostingController.view.frame = view.bounds
        hostingController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hostingController.view)
        hostingController.didMove(toParent: self)
        configureEmbeddedNavigation()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        configureEmbeddedNavigation()
    }

    func update(with configuration: DuoVerticalToolbarConfiguration) {
        state.apply(configuration)
        configureEmbeddedNavigation()
    }

    private var embeddedNavigationController: UINavigationController? {
        Self.findNavigationController(in: hostingController)
    }

    private func configureEmbeddedNavigation() {
        guard let navigation = embeddedNavigationController else { return }
        Self.configureNavigation(navigation)
    }

    static func configureNavigation(_ navigation: UINavigationController) {
        navigation.interactivePopGestureRecognizer?.isEnabled = false
        var cursor = navigation.topViewController?.view
        while let current = cursor {
            current.backgroundColor = .clear
            current.isOpaque = false
            if current is DuoVerticalToolbarPassThroughView { break }
            cursor = current.superview
        }
    }

    private static func findNavigationController(in controller: UIViewController) -> UINavigationController? {
        if let navigation = controller as? UINavigationController { return navigation }
        return controller.children.lazy.compactMap { findNavigationController(in: $0) }.first
    }
}

private struct DuoVerticalToolbarNavigationConfigurator: UIViewControllerRepresentable {
    func makeUIViewController(context _: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context _: Context) {
        controller.configure()
    }

    final class Controller: UIViewController {
        override func loadView() {
            view = UIView()
            view.backgroundColor = .clear
            view.isOpaque = false
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            configure()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            configure()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            configure()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            configure()
        }

        func configure() {
            guard let navigation = navigationController else { return }
            DuoVerticalToolbarController.configureNavigation(navigation)
        }
    }
}

final class DuoVerticalToolbarPassThroughView: UIView {
    private static let maximumCompactItemWidthRatio: CGFloat = 0.5
    private static let maximumCompactItemHeightRatio: CGFloat = 0.85

    var navigationControllerProvider: (() -> UINavigationController?)?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        guard let navigation = navigationControllerProvider?() else { return nil }
        return Self.shouldCaptureHit(hit, in: self, navigation: navigation) ? hit : nil
    }

    static func shouldCaptureHit(
        _ hit: UIView,
        in container: UIView,
        navigation: UINavigationController
    ) -> Bool {
        if hit === container || hit === navigation.view || hit === navigation.navigationBar || hit === navigation.toolbar {
            return false
        }
        if let contentRoot = navigation.topViewController?.view,
           contentRoot.isDescendant(of: hit) || hit.isDescendant(of: contentRoot) {
            return false
        }
        if hasControlAncestor(hit, stopAt: container) {
            return true
        }
        if isInsideBarButtonCustomView(hit, in: navigation) {
            return true
        }
        return hit.bounds.width < container.bounds.width * maximumCompactItemWidthRatio
            && hit.bounds.height < container.bounds.height * maximumCompactItemHeightRatio
    }

    private static func hasControlAncestor(_ view: UIView, stopAt container: UIView) -> Bool {
        var cursor: UIView? = view
        while let current = cursor, current !== container {
            if current is UIControl { return true }
            cursor = current.superview
        }
        return false
    }

    private static func isInsideBarButtonCustomView(_ hit: UIView, in navigation: UINavigationController) -> Bool {
        var items: [UIBarButtonItem] = []
        if let topItem = navigation.navigationBar.topItem {
            items += topItem.leftBarButtonItems ?? []
            items += topItem.rightBarButtonItems ?? []
            items += topItem.leadingItemGroups.flatMap(\.barButtonItems)
            items += topItem.trailingItemGroups.flatMap(\.barButtonItems)
            items += topItem.centerItemGroups.flatMap(\.barButtonItems)
        }
        items += navigation.topViewController?.toolbarItems ?? []
        return items.compactMap(\.customView).contains { hit.isDescendant(of: $0) }
    }
}
#endif
