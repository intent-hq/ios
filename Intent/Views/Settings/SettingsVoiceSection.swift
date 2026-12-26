import SwiftUI

struct SettingsVoiceSection: View {
    @Environment(BackendSession.self) private var session
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(VoiceEngine.key, store: PersistenceManager.shared.defaults) private var engine: VoiceEngine?
    @State private var server: VoiceServer?
    private let model = VoiceModelStore.shared

    var body: some View {
        VStack(spacing: 0) {
            VoiceEngineRow(engine: .onDevice, detail: "Nemotron", isSelectable: true, isSelected: selected == .onDevice) {
                engine = .onDevice
            }
            ForEach(options, id: \.engine) { option in
                Divider()
                VoiceEngineRow(
                    engine: option.engine,
                    detail: option.model.map { "\($0)" },
                    isSelectable: true,
                    isSelected: selected == option.engine
                ) { engine = option.engine }
            }
            if let unavailable {
                Divider()
                VoiceEngineRow(engine: unavailable, detail: "Not set up on this server", isSelectable: true, isSelected: true) {}
                    .disabled(true)
            }
            Divider()
            SettingsVoiceModelRow(model: model)
        }
        .background(SettingsStyle.card(for: colorScheme), in: .rect(cornerRadius: SettingsStyle.cardRadius))
        .task {
            let server = VoiceServer(connection: session.connection)
            await server.load()
            self.server = server
        }
    }

    private var options: [VoiceServerOption] { server?.options ?? [] }

    private var selected: VoiceEngine? { engine ?? (model.state == .installed ? .onDevice : nil) }

    private var unavailable: VoiceEngine? {
        guard let engine, engine != .onDevice, case .loaded(let options) = server?.state,
              !options.contains(where: { $0.engine == engine }) else { return nil }
        return engine
    }
}

private struct SettingsVoiceModelRow: View {
    let model: VoiceModelStore
    @State private var confirmsRemoval = false

    var body: some View {
        switch model.state {
        case .failed:
            row("Retry model download", image: .clockwiseArrow, identifier: "settings.downloadVoiceModel") { model.install() }
        case .notInstalled:
            row("Download model (610 MB)", image: .download, identifier: "settings.downloadVoiceModel") {
                model.install()
            }
        case .installing(let fraction):
            row(
                "Cancel download (\(fraction.formatted(.percent.precision(.fractionLength(0)))))",
                image: .close,
                identifier: "settings.cancelVoiceModel"
            ) { model.cancelInstall() }
            .monospacedDigit()
        case .installed:
            row("Remove downloaded model", image: .delete, identifier: "settings.removeVoiceModel") { confirmsRemoval = true }
                .confirmationDialog("Remove the on-device model?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                    Button("Remove", role: .destructive) { Task { await model.uninstall() } }
                } message: {
                    Text("This frees about 610 MB. You can download it again at any time.")
                }
        }
    }

    private func row(
        _ title: LocalizedStringKey,
        image: ImageResource,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) { SettingsActionLabel(title: title, image: image) }
            .buttonStyle(IntentContentButtonStyle())
            .accessibilityIdentifier(identifier)
    }
}
