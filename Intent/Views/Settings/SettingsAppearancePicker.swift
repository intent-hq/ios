import SwiftUI

struct SettingsAppearancePicker: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("appThemePreference") private var themePreference = "system"

    var body: some View {
        WorkspaceSearchBar(
            viewMode: appearance,
            isSearching: .constant(false),
            horizontalPadding: 0,
            showsSearch: false,
            surfaceColor: SettingsStyle.card(for: colorScheme),
            identifierPrefix: "settings.appearance",
            accessibilityTitle: "Appearance"
        )
    }

    private var appearance: Binding<SettingsAppearance> {
        Binding {
            SettingsAppearance(preference: themePreference)
        } set: { appearance in
            themePreference = appearance.preference
        }
    }
}

enum SettingsAppearance: String, CaseIterable {
    case dark = "Dark"
    case light = "Light"
    case system = "System"

    static let allCases: [Self] = [.light, .dark, .system]

    init(preference: String) {
        self = Self.allCases.first { $0.preference == preference } ?? .system
    }

    var preference: String { rawValue.lowercased() }
}
