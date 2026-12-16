import SwiftUI

enum FloatingMenu: Hashable {
    case create
    case home
}

struct FloatingCreateAction {
    let label: String
    let identifier: String
    let isEnabled: Bool
    let perform: () -> Void
}

@Observable
final class FloatingLaunchModel {
    var openMenu: FloatingMenu?
    private(set) var suppressedMenus: Set<FloatingMenu> = []
    var createAction: FloatingCreateAction?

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
    @State private var safeBottom: CGFloat = 0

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
        ZStack(alignment: .bottomTrailing) {
            if let button = menu.flatMap(launchButton(for:)), model.openMenu != .home {
                AssistantLaunchButton(
                    isOpen: button.isOpen,
                    glyph: .addIcon,
                    iconSize: WorkspaceCreateMenuTiles.iconSize,
                    label: button.label,
                    identifier: button.identifier,
                    togglesMenu: button.togglesMenu,
                    action: button.perform
                )
                .disabled(!button.isEnabled)
                .modifier(FloatingLaunchBottomInset(isOpen: model.openMenu != nil, safeBottom: safeBottom))
                .transition(reduceMotion ? .opacity : .scale(scale: Layout.hiddenScale).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .readsBottomSafeArea(into: $safeBottom)
        .animation(reduceMotion ? nil : .spring(response: Layout.springResponse, dampingFraction: Layout.springDamping), value: menu)
        .animation(reduceMotion ? nil : .spring(response: Layout.springResponse, dampingFraction: Layout.springDamping), value: model.openMenu)
    }

    private func launchButton(for menu: FloatingMenu) -> FloatingLaunchButton? {
        switch menu {
        case .create:
            let isOpen = model.isOpen(.create)
            return FloatingLaunchButton(
                isOpen: isOpen,
                label: "Create menu",
                identifier: "workspace.create",
                togglesMenu: true,
                isEnabled: true
            ) { model.setOpen(.create, !isOpen) }
        case .home:
            return model.createAction.map { action in
                FloatingLaunchButton(
                    isOpen: false,
                    label: action.label,
                    identifier: action.identifier,
                    togglesMenu: false,
                    isEnabled: action.isEnabled,
                    perform: action.perform
                )
            }
        }
    }
}

private struct FloatingLaunchButton {
    let isOpen: Bool
    let label: String
    let identifier: String
    let togglesMenu: Bool
    let isEnabled: Bool
    let perform: () -> Void
}

struct FloatingLaunchBottomInset: ViewModifier {
    let isOpen: Bool
    let safeBottom: CGFloat
    var extraInset: CGFloat = 0

    func body(content: Content) -> some View {
        let layout = AssistantLauncherLayout.current
        let opensFlush = isOpen && extraInset == 0
        let gap = extraInset + (opensFlush ? layout.menuBottomInset - safeBottom : layout.launcherBottomInset)
        content
            .padding(.bottom, max(0, gap))
            .offset(y: max(0, -gap))
    }
}

extension View {
    func readsBottomSafeArea(into value: Binding<CGFloat>) -> some View {
        background {
            Color.clear
                .ignoresSafeArea(.container, edges: .bottom)
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { value.wrappedValue = $0 }
        }
    }
}
