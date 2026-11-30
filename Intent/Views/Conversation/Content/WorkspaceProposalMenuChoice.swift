import SwiftUI

struct WorkspaceProposalMenuChoice: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if isSelected { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }
}
