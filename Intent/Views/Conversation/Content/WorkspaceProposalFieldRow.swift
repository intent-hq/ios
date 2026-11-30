import SwiftUI

enum WorkspaceProposalFieldStyle {
    static let horizontalPadding: CGFloat = 14
    static let verticalPadding: CGFloat = 12
    static let minimumRowHeight: CGFloat = 44
    static let labelSpacing: CGFloat = 12
    static let cornerRadius: CGFloat = 12
    static let chevronSize: CGFloat = 12
}

struct WorkspaceProposalFieldRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var labelWidth: CGFloat = 92

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: WorkspaceProposalFieldStyle.labelSpacing / 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: WorkspaceProposalFieldStyle.labelSpacing))
        layout {
            Text(label)
                .foregroundStyle(Constants.Conversation.Design.Palette.secondaryForeground(for: colorScheme, contrast: contrast))
                .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : labelWidth, alignment: .leading)
                .accessibilityHidden(true)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, WorkspaceProposalFieldStyle.horizontalPadding)
        .padding(.vertical, WorkspaceProposalFieldStyle.verticalPadding)
        .frame(minHeight: WorkspaceProposalFieldStyle.minimumRowHeight)
    }
}

struct WorkspaceProposalMenuRow<Option: Hashable, Item: View>: View {
    let label: String
    let value: String
    let options: [Option]
    let identifier: String
    @ViewBuilder let item: (Option) -> Item
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric(relativeTo: .caption) private var chevronSize = WorkspaceProposalFieldStyle.chevronSize

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { item($0) }
        } label: {
            WorkspaceProposalFieldRow(label: label) {
                HStack(spacing: WorkspaceProposalFieldStyle.labelSpacing) {
                    Text(value)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(Constants.Conversation.Design.Palette.foreground(for: colorScheme))
                    Spacer(minLength: 0)
                    if isEnabled {
                        Image(.chevronDown)
                            .resizable()
                            .scaledToFit()
                            .frame(width: chevronSize, height: chevronSize)
                            .foregroundStyle(Constants.Conversation.Design.Palette.secondaryForeground(for: colorScheme, contrast: contrast))
                            .accessibilityHidden(true)
                    }
                }
            }
            .contentShape(.rect)
            .copyContextMenuPassthrough()
        }
        .menuIndicator(.hidden)
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityIdentifier(identifier)
    }
}
