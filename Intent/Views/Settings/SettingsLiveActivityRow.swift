#if os(iOS)
import SwiftUI

struct SettingsLiveActivityRow: View {
    @AppStorage(AgentLiveActivityController.enabledKey) private var isEnabled = true

    var body: some View {
        SettingsToggleRow(icon: .notification, title: "Live Activities", isOn: $isEnabled)
            .accessibilityIdentifier("settings.liveActivities")
            .onChange(of: isEnabled) { _, enabled in
                AgentLiveActivityController.shared.setEnabled(enabled)
                PushRelayController.shared.preferencesChanged()
            }
    }
}
#endif
