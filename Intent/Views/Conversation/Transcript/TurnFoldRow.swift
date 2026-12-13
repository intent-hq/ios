import SwiftUI

struct TurnFoldRow: View {
    let fold: TurnFold
    @Binding var isExpanded: Bool
    var onLayoutChange: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private typealias Layout = Constants.Conversation.ResponseGroup
    private typealias Design = Constants.Conversation.Design

    var body: some View {
        Button {
            onLayoutChange?()
            withAnimation(reduceMotion ? nil : .easeInOut(duration: Layout.expansionAnimationDuration)) {
                isExpanded.toggle()
            }
        } label: {
            HStack(spacing: Design.Transcript.toolLabelSpacing) {
                Image(.fileList)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: Design.toolIconSize, height: Design.toolIconSize)
                    .accessibilityHidden(true)
                Text(fold.label)
                    .interFont(Constants.Typography.bodyS)
                    .tracking(Design.Typography.bodyTracking)
                    .frame(maxWidth: .infinity, alignment: .leading)
                WorkspaceTranscriptDisclosure(isExpanded: isExpanded)
            }
            .foregroundStyle(isExpanded ? Design.Palette.foreground(for: colorScheme)
                : Design.Palette.secondaryForeground(for: colorScheme, contrast: contrast))
            .opacity(collapsedOpacity)
            .frame(minHeight: Design.minimumTapTarget)
            .contentShape(Rectangle())
            .copyContextMenuPassthrough()
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityIdentifier("conversation.turnFold")
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
    }

    private var collapsedOpacity: Double {
        guard !isExpanded, contrast == .standard else { return 1 }
        return colorScheme == .dark ? Layout.collapsedSummaryDarkOpacity : Layout.collapsedSummaryLightOpacity
    }
}
