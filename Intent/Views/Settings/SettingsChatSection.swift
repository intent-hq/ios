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
        VStack(spacing: 0) {
            steerToggle
            #if !os(visionOS)
            if VoiceModelStore.shared.state == .installed {
                Divider()
                SettingsVoiceModelRow(model: .shared)
            }
            #endif
        }
        .background(SettingsStyle.card(for: colorScheme), in: .rect(cornerRadius: SettingsStyle.cardRadius))
    }

    private var steerToggle: some View {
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
        .accessibilityIdentifier("settings.steerByDefault")
    }
}

private struct SettingsVoiceModelRow: View {
    let model: VoiceModelStore
    @State private var confirmsRemoval = false

    var body: some View {
        Button { confirmsRemoval = true } label: {
            SettingsActionLabel(title: "Remove voice model", image: .delete)
        }
        .buttonStyle(IntentContentButtonStyle())
        .confirmationDialog("Remove the voice model?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { Task { await model.uninstall() } }
        } message: {
            Text("This frees about 610 MB. Dictation downloads it again when you next use it.")
        }
        .accessibilityIdentifier("settings.removeVoiceModel")
    }
}
