import SwiftUI

struct WorkspaceProposalSourceMenu: View {
    static let defaultBranchTitle = "Repository default"

    let repositories: [String]
    let branches: [String]
    @Binding var selectedRepository: String
    @Binding var selectedBranch: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric(relativeTo: .callout) private var folderSize: CGFloat = 20
    @ScaledMetric(relativeTo: .caption) private var chevronSize: CGFloat = 16

    var body: some View {
        Menu {
            Picker("Branch", selection: $selectedBranch) {
                Text(Self.defaultBranchTitle).tag("")
                ForEach(branches, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.inline)
            Menu("Repository") {
                Picker("Repository", selection: $selectedRepository) {
                    ForEach(repositories, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.inline)
            }
        } label: {
            label
        }
        .menuIndicator(.hidden)
        .buttonStyle(IntentContentButtonStyle())
        .opacity(isEnabled ? 1 : Constants.ConnectionSheet.placeholderOpacity)
        .accessibilityLabel("Source")
        .accessibilityValue("\(selectedRepository), \(selectedBranch.isEmpty ? Self.defaultBranchTitle : selectedBranch)")
        .accessibilityIdentifier("proposal.source")
    }

    private var label: some View {
        HStack(alignment: .top, spacing: CreateWorkspaceFormStyle.controlPadding) {
            Image(.folder)
                .resizable()
                .scaledToFit()
                .frame(width: folderSize, height: folderSize)
                .foregroundStyle(secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: CreateWorkspaceFormStyle.rowSpacing / 2) {
                Text(selectedRepository)
                    .interFont(Constants.Typography.bodySEmphasized)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Group {
                    if selectedBranch.isEmpty {
                        Text("off the default branch")
                    } else {
                        Text("off branch \(Text(selectedBranch).foregroundStyle(CreateWorkspaceFormStyle.foreground(for: colorScheme)))")
                    }
                }
                .interFont(Constants.Typography.bodySEmphasized)
                .foregroundStyle(secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(.chevronDown)
                .resizable()
                .scaledToFit()
                .frame(width: chevronSize, height: chevronSize)
                .accessibilityHidden(true)
        }
        .foregroundStyle(CreateWorkspaceFormStyle.foreground(for: colorScheme))
        .multilineTextAlignment(.leading)
        .padding(CreateWorkspaceFormStyle.controlPadding)
        .background(CreateWorkspaceFormStyle.card(for: colorScheme), in: .rect(cornerRadius: CreateWorkspaceFormStyle.cornerRadius))
        .contentShape(.rect)
        .copyContextMenuPassthrough()
    }

    private var secondary: Color {
        CreateWorkspaceFormStyle.secondary(for: colorScheme, contrast: contrast)
    }
}
