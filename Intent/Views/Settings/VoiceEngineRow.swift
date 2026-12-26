import SwiftUI

struct VoiceEngineRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .callout) private var iconSize = SettingsStyle.iconWidth
    let engine: VoiceEngine
    var detail: LocalizedStringKey?
    var isSelectable = false
    var isSelected = false
    let action: () -> Void

    private static let textSpacing: CGFloat = 4

    var body: some View {
        Button(action: action) {
            HStack(spacing: SettingsStyle.rowSpacing) {
                icon(engine.image)
                VStack(alignment: .leading, spacing: Self.textSpacing) {
                    Text(engine.title).interFont(Constants.Typography.bodySEmphasized)
                    Group {
                        if let detail { Text(detail) }
                        Text(engine.destination)
                    }
                    .interFont(Constants.Typography.subtextXXS)
                    .foregroundStyle(SettingsStyle.muted(for: colorScheme, contrast: contrast))
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if isSelectable { icon(.check).opacity(isSelected ? 1 : 0) }
            }
            .padding(.horizontal, SettingsStyle.contentMargin)
            .padding(.vertical, SettingsStyle.rowVerticalPadding)
            .frame(minHeight: SettingsStyle.rowHeight)
            .contentShape(.rect)
        }
        .buttonStyle(IntentContentButtonStyle())
        .foregroundStyle(SettingsStyle.foreground(for: colorScheme))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("voice.engine.\(engine.rawValue)")
    }

    private func icon(_ image: ImageResource) -> some View {
        Image(image)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: iconSize, height: iconSize)
            .accessibilityHidden(true)
    }
}
