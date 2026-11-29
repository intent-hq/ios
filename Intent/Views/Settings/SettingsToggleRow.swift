import SwiftUI

struct SettingsToggleRow: View {
    @ScaledMetric(relativeTo: .callout) private var iconSize = SettingsStyle.iconWidth
    let icon: ImageResource
    let title: LocalizedStringResource
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: SettingsStyle.rowSpacing) {
                Image(icon)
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

struct SettingsKeyboardTranscriptRow: View {
    @AppStorage(KeyboardTranscriptPin.storageKey) private var isEnabled = false

    var body: some View {
        SettingsToggleRow(icon: .message, title: "Keep Chat in Place While Typing", isOn: $isEnabled)
            .accessibilityIdentifier("settings.keepChatInPlace")
    }
}
