import SwiftUI

struct VoiceEngineSheet: View {
    let voice: VoiceDictationController
    @Environment(\.colorScheme) private var colorScheme

    private enum Layout {
        static let initialHeight: CGFloat = 440
        static let optionSpacing: CGFloat = 12
    }

    var body: some View {
        ConnectionSheet(
            initialHeight: Layout.initialHeight,
            backgroundColor: SettingsStyle.surface(for: colorScheme),
            closeForeground: SettingsStyle.foreground(for: colorScheme)
        ) {
            VStack(spacing: SettingsStyle.headingSpacing) {
                ConnectionSheetText(
                    "Choose a voice model",
                    style: Constants.Typography.heading2,
                    tracking: Constants.Connections.headingTracking
                )
                .foregroundStyle(SettingsStyle.foreground(for: colorScheme))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                VStack(spacing: Layout.optionSpacing) {
                    option(.onDevice, detail: voice.model.state == .installed ? "Nemotron" : "Nemotron, 610 MB download")
                    ForEach(voice.server?.options ?? [], id: \.engine) { server in
                        option(server.engine, detail: server.model.map { "\($0)" })
                    }
                }
            }
            .frame(maxWidth: SettingsStyle.maximumContentWidth)
        }
    }

    private func option(_ engine: VoiceEngine, detail: LocalizedStringKey?) -> some View {
        VoiceEngineRow(engine: engine, detail: detail) { voice.choose(engine) }
            .background(SettingsStyle.card(for: colorScheme), in: .rect(cornerRadius: SettingsStyle.cardRadius))
    }
}
