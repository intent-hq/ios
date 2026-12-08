#if os(iOS)
import SwiftUI

struct SettingsNotificationsSection: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AgentLiveActivityController.enabledKey) private var liveActivities = true
    @AppStorage(PushRelayController.quietWhileDesktopActiveKey) private var quietWhileDesktopActive = true

    var body: some View {
        VStack(spacing: 0) {
            SettingsToggleRow(title: "Live Activities", image: .notification, isOn: $liveActivities)
                .accessibilityIdentifier("settings.liveActivities")
                .onChange(of: liveActivities) { _, enabled in
                    AgentLiveActivityController.shared.setEnabled(enabled)
                    PushRelayController.shared.preferencesChanged()
                }
            Divider()
            SettingsToggleRow(title: "Quiet while using desktop", image: .connectionLaptop, isOn: $quietWhileDesktopActive)
                .accessibilityIdentifier("settings.quietWhileDesktopActive")
                .onChange(of: quietWhileDesktopActive) { _, _ in
                    PushRelayController.shared.preferencesChanged()
                }
        }
        .background(SettingsStyle.card(for: colorScheme), in: .rect(cornerRadius: SettingsStyle.cardRadius))
    }
}

private struct SettingsToggleRow: View {
    @ScaledMetric(relativeTo: .callout) private var iconSize = SettingsStyle.iconWidth
    let title: String
    let image: ImageResource
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: SettingsStyle.rowSpacing) {
                Image(image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: iconSize, height: iconSize)
                    .accessibilityHidden(true)
                Text(title)
                    .interFont(Constants.Typography.bodySEmphasized)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(SettingsStyle.accent)
        .font(.callout.weight(.medium))
        .padding(.horizontal, SettingsStyle.contentMargin)
        .padding(.vertical, SettingsStyle.rowVerticalPadding)
        .frame(minHeight: SettingsStyle.rowHeight)
    }
}
#endif
