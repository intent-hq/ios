import SwiftUI

enum FloatingMenu: Hashable {
    case home
    case create

    var glyph: ImageResource {
        switch self {
        case .home: .intentDandelion
        case .create: .addIcon
        }
    }

    var glyphSize: CGFloat? {
        switch self {
        case .home: nil
        case .create: WorkspaceCreateMenuTiles.iconSize
        }
    }

    var label: String {
        switch self {
        case .home: "Intent menu"
        case .create: "Create menu"
        }
    }

    var identifier: String {
        switch self {
        case .home: "intent.menu"
        case .create: "workspace.create"
        }
    }
}

@Observable
final class FloatingLaunchModel {
    var openMenu: FloatingMenu?
    private(set) var suppressedMenus: Set<FloatingMenu> = []

    func isOpen(_ menu: FloatingMenu) -> Bool { openMenu == menu }

    func setOpen(_ menu: FloatingMenu, _ open: Bool) {
        if open {
            openMenu = menu
        } else if openMenu == menu {
            openMenu = nil
        }
    }

    func setAvailable(_ menu: FloatingMenu, _ available: Bool) {
        guard suppressedMenus.contains(menu) == available else { return }
        if available {
            suppressedMenus.remove(menu)
        } else {
            suppressedMenus.insert(menu)
            setOpen(menu, false)
        }
    }
}

extension EnvironmentValues {
    @Entry var floatingLaunch: FloatingLaunchModel?
}

struct FloatingLaunchHost: ViewModifier {
    let preferredMenu: FloatingMenu?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model = FloatingLaunchModel()

    private enum Layout {
        static let springResponse = 0.35
        static let springDamping = 0.85
        static let hiddenScale = 0.6
    }

    private var menu: FloatingMenu? {
        preferredMenu.flatMap { model.suppressedMenus.contains($0) ? nil : $0 }
    }

    func body(content: Content) -> some View {
        content
            .environment(\.floatingLaunch, model)
            .overlay { buttonLayer }
            .onChange(of: menu) { _, menu in
                if let open = model.openMenu, open != menu { model.openMenu = nil }
            }
    }

    private var buttonLayer: some View {
        let isOpen = model.openMenu != nil
        return ZStack(alignment: .bottomTrailing) {
            if let menu {
                AssistantLaunchButton(
                    isOpen: isOpen,
                    glyph: menu.glyph,
                    iconSize: menu.glyphSize,
                    label: menu.label,
                    identifier: menu.identifier
                ) { model.setOpen(menu, !isOpen) }
                .modifier(FloatingLaunchBottomInset(isOpen: isOpen))
                .transition(reduceMotion ? .opacity : .scale(scale: Layout.hiddenScale).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .animation(reduceMotion ? nil : .spring(response: Layout.springResponse, dampingFraction: Layout.springDamping), value: menu)
        .animation(reduceMotion ? nil : .spring(response: Layout.springResponse, dampingFraction: Layout.springDamping), value: model.openMenu)
    }
}

extension View {
    func floatingLaunchPlaceholder(_ isHosted: Bool) -> some View {
        opacity(isHosted ? 0 : 1)
            .allowsHitTesting(!isHosted)
            .accessibilityHidden(isHosted)
    }
}

struct FloatingLaunchBottomInset: ViewModifier {
    let isOpen: Bool
    var extraInset: CGFloat = 0
    @State private var containerBottom: CGFloat = 0

    func body(content: Content) -> some View {
        let layout = AssistantLauncherLayout.current
        let opensFlush = isOpen && extraInset == 0
        content
            .padding(.bottom, extraInset + (opensFlush ? layout.menuBottomInset : containerBottom + layout.launcherBottomInset))
            .ignoresSafeArea(.container, edges: .bottom)
            .background {
                Color.clear
                    .ignoresSafeArea(.container, edges: .bottom)
                    .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { containerBottom = $0 }
            }
    }
}
