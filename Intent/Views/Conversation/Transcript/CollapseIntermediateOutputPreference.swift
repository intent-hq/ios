import SwiftUI

private let collapseIntermediateOutputKey = "conversation.collapseIntermediateOutput"

struct CollapseIntermediateOutputEnvironment: ViewModifier {
    @AppStorage(collapseIntermediateOutputKey) private var collapseIntermediateOutput = true

    func body(content: Content) -> some View {
        content.environment(\.collapseIntermediateOutput, collapseIntermediateOutput)
    }
}

struct CollapseIntermediateOutputToggle: View {
    @AppStorage(collapseIntermediateOutputKey) private var collapseIntermediateOutput = true

    var body: some View {
        Toggle("Collapse intermediate output", isOn: $collapseIntermediateOutput)
            .accessibilityIdentifier("conversation.actions.collapseIntermediateOutput")
    }
}
