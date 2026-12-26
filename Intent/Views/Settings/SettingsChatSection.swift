import SwiftUI

private enum SettingsChatMetrics {
    static let subtitleSpacing: CGFloat = 4
}

struct SettingsChatSection: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .callout) private var iconSize = SettingsStyle.iconWidth
    @AppStorage(SteerByDefaultPreference.key) private var steerByDefault = SteerByDefaultPreference.defaultValue

    var body: some View {
        Toggle(isOn: $steerByDefault) {
            HStack(spacing: SettingsStyle.rowSpacing) {
                Image(.message)
                    .resizable()
                    .scaledToFit()
                    .frame(width: iconSize, height: iconSize)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: SettingsChatMetrics.subtitleSpacing) {
                    Text("Steer by default")
                        .interFont(Constants.Typography.bodySEmphasized)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Send into a running turn when supported")
                        .interFont(Constants.Typography.subtextXXS)
                        .foregroundStyle(SettingsStyle.muted(for: colorScheme, contrast: contrast))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(SettingsStyle.accent)
        .font(.callout.weight(.medium))
        .padding(.horizontal, SettingsStyle.contentMargin)
        .padding(.vertical, SettingsStyle.rowVerticalPadding)
        .frame(minHeight: SettingsStyle.rowHeight)
        .background(SettingsStyle.card(for: colorScheme), in: .rect(cornerRadius: SettingsStyle.cardRadius))
        .accessibilityIdentifier("settings.steerByDefault")
    }
}
