import SwiftUI

struct WorkspaceActionLauncher: ViewModifier {
    let isSearching: Bool
    var isEnabled = true
    var alignment: HorizontalAlignment = .trailing
    var avoidsConversationInput = true
    var hiddenActions: Set<HomeActionTiles.Action> = []
    var createAction: FloatingCreateAction?
    var onWorkspaces: (() -> Void)?
    var onAssistant: (() -> Void)?
    var onPullRequests: (() -> Void)?
    let onCreateWorkspace: () -> Void
    let onConnections: () -> Void
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.workspaceUsesVerticalBar) private var usesVerticalBar
    @Environment(\.workspaceVerticalBarEdge) private var verticalBarEdge
    @AppStorage("appThemePreference") private var themePreference = "system"
    @Environment(\.floatingLaunch) private var floatingLaunch
    @State private var localOpen = false
    @State private var overlayBottom: CGFloat = 0
    @State private var safeBottom: CGFloat = 0

    private enum Layout {
        static let blurRadius: CGFloat = 15
        static let shadeOpacity = 0.8
        static let shade = Color(sRGBHex: Constants.DesignPalette.homeMenuFade)
        static let springResponse = 0.35
        static let springDamping = 0.85
        static let footerSpacing: CGFloat = 23
        static let tileEntranceOffset: CGFloat = 20
    }

    func body(content: Content) -> some View {
        Group {
            if usesVerticalBar {
                floatingMenu(content: content)
                    .environment(\.workspaceActionMenuPresented, openBinding)
            } else {
                floatingMenu(content: content)
            }
        }
        .onChange(of: isOpen) { _, open in
            HapticManager.impact(open ? .medium : .light)
        }
        .onAppear {
            floatingLaunch?.setAvailable(.home, showsLaunchButton)
            floatingLaunch?.createAction = createAction
        }
        .onChange(of: showsLaunchButton) { _, shows in floatingLaunch?.setAvailable(.home, shows) }
        .onChange(of: createActionKey) { _, _ in floatingLaunch?.createAction = createAction }
    }

    private var isHosted: Bool { floatingLaunch != nil }
    private var controlAlignment: HorizontalAlignment { isHosted ? .leading : alignment }
    private var assistantTile: HomeActionTiles.AssistantTile {
        Self.assistantTile(canUseAssistant: coordinator.canUseAssistant, isHosted: isHosted, usesVerticalBar: usesVerticalBar)
    }

    static func assistantTile(
        canUseAssistant: Bool,
        isHosted: Bool,
        usesVerticalBar: Bool
    ) -> HomeActionTiles.AssistantTile {
        guard canUseAssistant else { return .hidden }
        return isHosted || usesVerticalBar ? .page : .chat
    }

    static func resolvedHiddenActions(
        _ hiddenActions: Set<HomeActionTiles.Action>,
        usesVerticalBar: Bool
    ) -> Set<HomeActionTiles.Action> {
        usesVerticalBar ? hiddenActions.union([.appearance]) : hiddenActions
    }

    private var createActionKey: String? { createAction.map { "\($0.identifier):\($0.isEnabled)" } }

    private var isOpen: Bool { floatingLaunch?.isOpen(.home) ?? localOpen }
    private var showsLaunchButton: Bool { isEnabled && !isSearching }
    private var openBinding: Binding<Bool> { Binding(get: { isOpen }, set: setOpen) }

    private func setOpen(_ open: Bool) {
        if let floatingLaunch {
            floatingLaunch.setOpen(.home, open)
        } else {
            localOpen = open
        }
    }

    private func floatingMenu(content: Content) -> some View {
        content
            .environment(\.workspaceActionMenuOpen, isOpen)
            .scrollDisabled(isOpen)
            .blur(radius: isOpen && !reduceTransparency ? Layout.blurRadius : 0)
            .allowsHitTesting(!isOpen)
            .accessibilityHidden(isOpen, isEnabled: isEnabled)
            .overlayPreferenceValue(WorkspaceActionMenuInputTop.self) { inputTop in
                let bottomInset = avoidsConversationInput ? inputTop.map { max(0, overlayBottom - $0) } ?? 0 : 0
                if isEnabled {
                    Color.clear
                        .allowsHitTesting(false)
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { overlayBottom = $0 }
                        .overlay { actionOverlay(bottomInset: bottomInset) }
                }
            }
            .animation(
                reduceMotion ? nil : .spring(response: Layout.springResponse, dampingFraction: Layout.springDamping),
                value: isOpen
            )
            .onChange(of: isSearching) { _, searching in
                if searching { setOpen(false) }
            }
            .onChange(of: isEnabled) { _, enabled in
                if !enabled { setOpen(false) }
            }
            .onChange(of: coordinator.selectedWorkspaceId) { _, _ in setOpen(false) }
            .onDisappear { setOpen(false) }
            .coversConversationComposers(while: isOpen)
    }

    private func actionOverlay(bottomInset: CGFloat) -> some View {
        ZStack(alignment: Alignment(horizontal: controlAlignment, vertical: .bottom)) {
            Layout.shade
                .opacity(isOpen ? backdropOpacity : 0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { setOpen(false) }
                .allowsHitTesting(isOpen)
                .accessibilityHidden(true)
            if isEnabled, !isSearching {
                actionControls
                    .modifier(FloatingLaunchBottomInset(isOpen: isOpen && !isHosted, safeBottom: safeBottom, extraInset: bottomInset))
                    .animation(
                        reduceMotion ? nil : .spring(response: Layout.springResponse, dampingFraction: Layout.springDamping),
                        value: bottomInset
                    )
            }
        }
        .readsBottomSafeArea(into: $safeBottom)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isOpen && floatingLaunch == nil ? .isModal : [])
        .accessibilityAction(.escape) { setOpen(false) }
    }

    private var backdropOpacity: Double {
        if reduceTransparency { return 1 }
        return Layout.shadeOpacity
    }

    private var actionControls: some View {
        VStack(alignment: controlAlignment, spacing: Layout.footerSpacing) {
            Spacer(minLength: 0)
            if isOpen {
                HomeActionTiles(
                    appearance: appearanceTitle,
                    themePreference: themePreference,
                    onSelect: select,
                    allowsWorkspaceCreation: coordinator.canCreateWorkspace,
                    assistant: assistantTile,
                    showsWorkspaceList: onWorkspaces != nil,
                    showsPullRequests: onPullRequests != nil,
                    hiddenActions: Self.resolvedHiddenActions(hiddenActions, usesVerticalBar: usesVerticalBar)
                )
                    .padding(.horizontal, AssistantLauncherLayout.current.tileExtraInset)
                    .visionActionMenuDepth()
                    .transition(reduceMotion ? .opacity : .offset(y: Layout.tileEntranceOffset).combined(with: .opacity))
            }
            if usesVerticalBar {
                if isOpen {
                    verticalBarButton
                }
            } else if isHosted {
                IndexMenuButton(isOpen: isOpen) { setOpen(!isOpen) }
            } else {
                AssistantLaunchButton(isOpen: isOpen) { setOpen(!isOpen) }
            }
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: controlAlignment, vertical: .bottom))
    }

    private var verticalBarButton: some View {
        AssistantLaunchButton(
            isOpen: isOpen,
            isInVerticalBar: false,
            action: toggleMenu
        )
        .frame(maxWidth: .infinity, alignment: verticalBarEdge == .leading ? .leading : .trailing)
        .ignoresSafeArea(.container, edges: nativeRailEdges)
    }

    private var nativeRailEdges: Edge.Set { verticalBarEdge == .leading ? .leading : .trailing }

    private var appearanceTitle: String {
        switch themePreference {
        case "light": "Light Mode"
        case "dark": "Dark Mode"
        default: "System"
        }
    }

    private func toggleMenu() {
        setOpen(!isOpen)
    }

    private func select(_ action: HomeActionTiles.Action) {
        if action == .appearance {
            themePreference = ["light": "dark", "dark": "system"][themePreference] ?? "light"
            return
        }
        setOpen(false)
        switch action {
        case .assistant:
            if let onAssistant { onAssistant() } else { coordinator.onSelectAssistant() }
        case .workspaces: onWorkspaces?()
        case .pullRequests: onPullRequests?()
        case .workspace: if coordinator.canCreateWorkspace { onCreateWorkspace() }
        case .connections: onConnections()
        case .settings: coordinator.onOpenSettings()
        case .appearance: break
        }
    }
}

struct WorkspaceCompactActionLauncher: ViewModifier {
    let showsWorkspaceDetail: Bool
    @Environment(\.workspaceUsesVerticalBar) private var usesVerticalBar
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(BackendSession.self) private var session
    @AppStorage("workspaceList.content") private var listContent: WorkspaceListContentKind = .workspaces
    @State private var showingCreateWorkspace = false
    @State private var showingConnections = false

    func body(content: Content) -> some View {
        if usesVerticalBar {
            content
                .modifier(WorkspaceActionLauncher(
                    isSearching: !showsWorkspaceDetail,
                    onWorkspaces: { openList(.workspaces) },
                    onPullRequests: { openList(.pullRequests) },
                    onCreateWorkspace: { showingCreateWorkspace = true },
                    onConnections: { showingConnections = true }
                ))
                .onChange(of: coordinator.shouldDismissWorkspaceCreation) { _, shouldDismiss in
                    if shouldDismiss { showingCreateWorkspace = false }
                }
                .sheet(isPresented: $showingCreateWorkspace) {
                    CreateWorkspaceView(session: session, coordinator: coordinator)
                        .environment(coordinator)
                }
                .sheet(isPresented: $showingConnections) {
                    ConnectionsView()
                        .environment(coordinator)
                }
        } else {
            content
        }
    }

    private func openList(_ kind: WorkspaceListContentKind) {
        listContent = kind
        coordinator.onBackToWorkspaceList()
    }
}

struct WorkspaceActionLauncherToolbar: ViewModifier {
    var isEnabled = true
    @Environment(\.workspaceUsesVerticalBar) private var usesVerticalBar
    @Environment(\.workspaceActionMenuPresented) private var menuPresented
    @Environment(\.workspaceVerticalBarLauncherEnabled) private var launcherEnabled

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 27.1, *), usesVerticalBar {
            content.toolbar {
                if isEnabled, launcherEnabled, let menuPresented, !menuPresented.wrappedValue {
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                        .axisBehavior(.verticalPreferred)
                    ToolbarItem(placement: .bottomBar) {
                        AssistantLaunchButton(isOpen: false, isInVerticalBar: true) {
                            menuPresented.wrappedValue = true
                        }
                    }
                    .axisBehavior(.verticalPreferred)
                    .sharedBackgroundVisibility(.hidden)
                    .contentMarginsRemoved()
                }
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

struct WorkspaceActionMenuInputTop: PreferenceKey {
    nonisolated static var defaultValue: CGFloat? { nil }

    nonisolated static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        value = nextValue() ?? value
    }
}

extension EnvironmentValues {
    @Entry var workspaceActionMenuPresented: Binding<Bool>?
    @Entry var workspaceVerticalBarLauncherEnabled = true

    var workspaceUsesVerticalBar: Bool {
        workspaceVerticalBarEdge != nil
    }

    var workspaceVerticalBarEdge: HorizontalEdge? {
        #if os(iOS)
        if #available(iOS 27.1, *) { return self[WorkspaceVerticalBarKey.self] }
        #endif
        return nil
    }
}

#if os(iOS)
@available(iOS 27.1, *)
private struct WorkspaceVerticalBarKey: UITraitBridgedEnvironmentKey {
    nonisolated static let defaultValue: HorizontalEdge? = nil

    static func read(from traitCollection: UITraitCollection) -> HorizontalEdge? {
        guard traitCollection.userInterfaceIdiom == .phone else { return nil }
        switch traitCollection.verticalBarEdge {
        case .leading: return .leading
        case .trailing: return .trailing
        default: return nil
        }
    }

    static func write(to _: inout any UIMutableTraits, value _: HorizontalEdge?) {}
}
#endif
