import SwiftUI

struct CreateWorkspaceRepoStepView: View {
    var store: GitHubRepoStore
    let selectedRepo: GitHubRepo?
    let onClose: () -> Void
    let onSelect: (GitHubRepo) -> Void
    let onCreateRepository: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GitHubRepoPickerView(
            store: store,
            selectedRepo: selectedRepo,
            onCreateRepository: onCreateRepository,
            onSelect: onSelect,
            onClose: onClose
        )
        .background(CreateWorkspaceRepoStyle.background(for: colorScheme).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct CreateWorkspaceNextButton: View {
    let isDisabled: Bool
    let onNext: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: onNext) {
            Text("Next")
                .interFont(Constants.Typography.bodySEmphasized)
                .padding(.horizontal, CreateWorkspaceFormStyle.controlPadding)
                .padding(.vertical, CreateWorkspaceFormStyle.controlVerticalPadding)
                .frame(minHeight: CreateWorkspaceFormStyle.controlHeight)
                .foregroundStyle(isDisabled ? CreateWorkspaceFormStyle.disabledForeground(for: colorScheme) : CreateWorkspaceFormStyle.primaryForeground)
                .background {
                    RoundedRectangle(cornerRadius: CreateWorkspaceFormStyle.cornerRadius)
                        .fill(isDisabled ? CreateWorkspaceFormStyle.disabledBackground(for: colorScheme) : CreateWorkspaceFormStyle.primary)
                        .modifier(CreateWorkspaceControlShadow())
                }
        }
        .buttonStyle(IntentContentButtonStyle())
        .disabled(isDisabled)
        .accessibilityLabel("Next")
        .accessibilityIdentifier("creation.next")
    }
}
