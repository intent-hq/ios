import SwiftUI

struct ModelPicker: View {
    static let defaultSelectionID = ""

    let models: [ModelInfo]
    @Binding var selectedModel: ModelInfo?
    let daemonDefaultLabel: String?
    var usesFormStyle = false

    var body: some View {
        Group {
            if usesFormStyle {
                Menu {
                    picker.pickerStyle(.inline)
                } label: {
                    CreateWorkspaceChoiceLabel(title: title)
                }
                .buttonStyle(IntentContentButtonStyle())
                .accessibilityLabel("Model")
                .accessibilityValue(title)
                .accessibilityIdentifier("creation.modelPicker")
            } else {
                Menu {
                    picker.pickerStyle(.inline)
                } label: {
                    HStack {
                        Text("Model").interFont(Constants.Typography.bodyS)
                        CreateWorkspaceChoiceLabel(title: title)
                    }
                }
                .buttonStyle(IntentContentButtonStyle())
                .accessibilityLabel("Model")
                .accessibilityValue(title)
                .accessibilityIdentifier("creation.modelPicker")
            }
        }
    }

    private var title: String {
        selectedModel?.name ?? daemonDefaultLabel ?? models.first?.name ?? ""
    }

    private var picker: some View {
        Picker(selection: selection) {
            if let daemonDefaultLabel {
                Text(daemonDefaultLabel).interFont(Constants.Typography.bodyS).tag(Self.defaultSelectionID)
            }
            ForEach(models) { model in
                Text(model.name).interFont(Constants.Typography.bodyS).tag(model.id)
            }
        } label: {
            Text("Model").interFont(Constants.Typography.bodyS)
        }
        .accessibilityIdentifier("creation.modelPicker")
    }

    var selection: Binding<String> {
        Binding(
            get: { selectedModel?.id ?? (daemonDefaultLabel == nil ? models.first?.id : nil) ?? Self.defaultSelectionID },
            set: { id in selectedModel = models.first { $0.id == id } }
        )
    }
}
