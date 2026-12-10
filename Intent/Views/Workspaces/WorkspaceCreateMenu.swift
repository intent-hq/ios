import CoreText
import SwiftUI

struct WorkspaceCreateMenu: ViewModifier {
    let isEnabled: Bool
    let workspaceId: String
    let isTerminalDisabled: Bool
    let onCreateAgent: () -> Void
    let onCreateBrowser: () -> Void
    let onCreateTerminal: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.floatingLaunch) private var floatingLaunch
    @State private var localOpen = false
    @State private var safeBottom: CGFloat = 0

    private enum Layout {
        static let blurRadius: CGFloat = 15
        static let shadeOpacity = 0.8
        static let shade = Color(sRGBHex: Constants.DesignPalette.homeMenuFade)
        static let springResponse = 0.35
        static let springDamping = 0.85
        static let footerSpacing: CGFloat = 24
        static let tileEntranceOffset: CGFloat = 20
    }

    func body(content: Content) -> some View {
        content
            .scrollDisabled(isOpen)
            .blur(radius: isOpen && !reduceTransparency ? Layout.blurRadius : 0)
            .allowsHitTesting(!isOpen)
            .accessibilityHidden(isOpen)
            .overlay {
                if isEnabled { menuOverlay }
            }
            .animation(reduceMotion ? nil : .spring(response: Layout.springResponse, dampingFraction: Layout.springDamping), value: isOpen)
            .onChange(of: isOpen) { _, open in HapticManager.impact(open ? .medium : .light) }
            .onChange(of: isEnabled) { _, enabled in
                if !enabled { setOpen(false) }
                floatingLaunch?.setAvailable(.create, enabled)
            }
            .onChange(of: workspaceId) { _, _ in setOpen(false) }
            .onAppear { floatingLaunch?.setAvailable(.create, isEnabled) }
            .onDisappear {
                setOpen(false)
                floatingLaunch?.setAvailable(.create, true)
            }
            .coversConversationComposers(while: isOpen)
    }

    private var isOpen: Bool { floatingLaunch?.isOpen(.create) ?? localOpen }

    private func setOpen(_ open: Bool) {
        if let floatingLaunch {
            floatingLaunch.setOpen(.create, open)
        } else {
            localOpen = open
        }
    }

    private var menuOverlay: some View {
        let layout = AssistantLauncherLayout.current
        return ZStack(alignment: .bottomTrailing) {
            if isOpen {
                Layout.shade
                    .opacity(reduceTransparency ? 1 : Layout.shadeOpacity)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { setOpen(false) }
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
            VStack(alignment: .trailing, spacing: Layout.footerSpacing) {
                if isOpen {
                    WorkspaceCreateMenuTiles(isTerminalDisabled: isTerminalDisabled, onSelect: select)
                        .padding(.horizontal, layout.horizontalInset)
                        .transition(reduceMotion ? .opacity : .offset(y: Layout.tileEntranceOffset).combined(with: .opacity))
                }
                AssistantLaunchButton(
                    isOpen: isOpen,
                    glyph: .addIcon,
                    iconSize: WorkspaceCreateMenuTiles.iconSize,
                    label: "Create menu",
                    identifier: "workspace.create"
                ) { setOpen(!isOpen) }
                .floatingLaunchPlaceholder(floatingLaunch != nil)
            }
            .modifier(FloatingLaunchBottomInset(isOpen: isOpen, safeBottom: safeBottom))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .readsBottomSafeArea(into: $safeBottom)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isOpen && floatingLaunch == nil ? .isModal : [])
        .accessibilityAction(.escape) { setOpen(false) }
    }

    private func select(_ action: WorkspaceCreateMenuTiles.Action) {
        setOpen(false)
        switch action {
        case .agent: onCreateAgent()
        case .terminal: onCreateTerminal()
        case .browser: onCreateBrowser()
        }
    }
}

struct WorkspaceCreateMenuTiles: View {
    enum Action: String, CaseIterable {
        case agent
        case terminal
        case browser
    }

    static let iconSize: CGFloat = 24
    let isTerminalDisabled: Bool
    let onSelect: (Action) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.legibilityWeight) private var legibilityWeight
    @ScaledMetric(relativeTo: .body) private var tileHeight = Layout.height
    @ScaledMetric(relativeTo: .body) private var tileWidth = Layout.width
    @ScaledMetric(relativeTo: .body) private var titleTracking: CGFloat = -0.32
    @ScaledMetric(relativeTo: .body) private var titleSize = Constants.Typography.bodySEmphasized.size

    private enum Layout {
        static let width: CGFloat = 264
        static let height: CGFloat = 70
        static let inset: CGFloat = 24
        static let spacing: CGFloat = 8
        static let cornerRadius: CGFloat = 20
        static let iconOpacity = 0.3
        static let minimumTitleScale = 0.7
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: Layout.spacing) {
            ForEach(Action.allCases, id: \.self) { action in
                tile(action)
            }
        }
        .accessibilityIdentifier("workspace.create.tiles")
    }

    @ViewBuilder private func tile(_ action: Action) -> some View {
        let button = Button { onSelect(action) } label: {
            HStack(spacing: Layout.inset) {
                Image(asset(action))
                    .resizable()
                    .scaledToFit()
                    .frame(width: Self.iconSize, height: Self.iconSize)
                    .foregroundStyle(iconColor)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                tileTitle(action)
            }
            .padding(.horizontal, Layout.inset)
            .frame(maxWidth: tileWidth, minHeight: tileHeight)
            .contentShape(RoundedRectangle(cornerRadius: Layout.cornerRadius, style: .circular))
            .homeActionTileSurface(cornerRadius: Layout.cornerRadius, fill: Constants.WorkspaceList.controlSurface(for: colorScheme))
        }
        .buttonStyle(WorkspaceCreateMenuTileStyle())
        .accessibilityLabel(title(action))
        .accessibilityIdentifier("workspace.create.\(action.rawValue)")
        switch action {
        case .agent: button.disabledWhileReadOnly()
        case .terminal: button.disabled(isTerminalDisabled)
        case .browser: button
        }
    }

    private func tileTitle(_ action: Action) -> some View {
        let style = Constants.Typography.bodySEmphasized
        let face = legibilityWeight == .bold ? style.face.legibleFace : style.face
        let font = CTFontCreateWithName(face.rawValue as CFString, titleSize, nil)
        return WorkspaceTextTrimLayout(capHeight: CTFontGetCapHeight(font)) {
            Text(title(action))
                .interFont(style)
                .tracking(titleTracking)
                .lineLimit(1)
                .minimumScaleFactor(Layout.minimumTitleScale)
                .foregroundStyle(Constants.Pairing.foreground(for: colorScheme))
        }
    }

    private var iconColor: Color {
        (colorScheme == .dark ? Color.white : Constants.Pairing.foreground(for: colorScheme)).opacity(Layout.iconOpacity)
    }

    private func title(_ action: Action) -> String {
        switch action {
        case .agent: "New Agent"
        case .terminal: "New Terminal"
        case .browser: "New Browser"
        }
    }

    private func asset(_ action: Action) -> ImageResource {
        switch action {
        case .agent: .agentGeneral1
        case .terminal: .terminal
        case .browser: .globe
        }
    }
}

private struct WorkspaceCreateMenuTileStyle: ButtonStyle {
    private static let disabledOpacity = 0.4
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? Constants.ConnectionSheet.pressedOpacity : 1) : Self.disabledOpacity)
    }
}
