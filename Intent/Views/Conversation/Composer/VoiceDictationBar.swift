import SwiftUI

struct VoiceDictationBar: View {
    let voice: VoiceDictationController
    let onTalk: () -> Void
    let onKeyboard: () -> Void
    let onStopResponse: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.openURL) private var openURL
    @AppStorage(VoiceEngine.key, store: PersistenceManager.shared.defaults) private var engine: VoiceEngine?

    private typealias Design = Constants.Conversation.Design
    private typealias Layout = Design.Voice

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let notice = voice.notice, !voice.isBusy { noticeRow(notice) }
            HStack(spacing: Layout.controlSpacing) {
                leadingControl
                mainControl
                if let onStopResponse {
                    VoiceCircleButton(image: .stopFill, label: "Stop response", identifier: "composer.stop", action: onStopResponse)
                        .requiresLiveConnection()
                }
            }
        }
        .padding(Layout.barPadding)
        .sheet(isPresented: choosesEngine) { VoiceEngineSheet(voice: voice) }
        .alert("Download voice model?", isPresented: confirmsDownload) {
            Button("Download") { voice.confirmDownload() }
            Button("Not Now", role: .cancel) { voice.declineDownload() }
        } message: {
            Text("Dictation runs on this device, so your voice never leaves it. The English model is a one-time download of about 610 MB.")
        }
    }

    private var usesDeviceModel: Bool { engine == nil || engine == .onDevice }

    private var choosesEngine: Binding<Bool> {
        Binding(
            get: { voice.phase == .choosingEngine },
            set: { if !$0 { voice.dismissChoice() } }
        )
    }

    private var confirmsDownload: Binding<Bool> {
        Binding(
            get: { voice.phase == .confirmingDownload },
            set: { if !$0 { voice.declineDownload() } }
        )
    }

    @ViewBuilder private var leadingControl: some View {
        switch voice.phase {
        case .recording, .starting, .transcribing, .transcriptionFailed:
            VoiceCircleButton(image: .close, label: "Discard recording", identifier: "voice.cancel") { voice.cancel() }
        case .choosingEngine, .confirmingDownload, .idle:
            VoiceCircleButton(image: .keyboard, label: "Use keyboard", identifier: "voice.keyboard", action: onKeyboard)
        }
    }

    @ViewBuilder private var mainControl: some View {
        switch voice.phase {
        case .choosingEngine, .confirmingDownload, .idle:
            if usesDeviceModel, case .installing(let fraction) = voice.model.state {
                VoiceInstallPill(fraction: fraction) { voice.model.cancelInstall() }
            } else {
                talkButton
            }
        case .starting:
            VoiceStatusPill(title: "Starting…")
        case .recording(let start):
            recordingButton(since: start)
        case .transcribing:
            VoiceStatusPill(title: "Transcribing…")
        case .transcriptionFailed:
            pillButton(title: "Try again", image: .clockwiseArrow, identifier: "voice.retry") { voice.retry() }
        }
    }

    private var talkButton: some View {
        let failed = usesDeviceModel && voice.model.state == .failed
        return pillButton(
            title: failed ? "Retry download" : "Talk",
            image: failed ? .clockwiseArrow : .audio,
            identifier: "voice.talk",
            action: onTalk
        )
    }

    private func pillButton(
        title: LocalizedStringKey,
        image: ImageResource,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: Layout.contentSpacing) {
                Image(image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: Design.iconSize, height: Design.iconSize)
                    .accessibilityHidden(true)
                Text(title)
                    .interFont(Constants.Typography.bodySEmphasized)
            }
            .foregroundStyle(Design.Palette.foreground(for: colorScheme))
            .modifier(VoicePillSurface())
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityIdentifier(identifier)
    }

    private func recordingButton(since start: Date) -> some View {
        Button {
            HapticManager.impact(.light)
            voice.finish()
        } label: {
            HStack(spacing: Layout.contentSpacing) {
                RoundedRectangle(cornerRadius: Design.Composer.stopCornerRadius)
                    .frame(width: Design.Composer.stopSide, height: Design.Composer.stopSide)
                Text(start, style: .timer)
                    .interFont(Constants.Typography.bodySEmphasized)
                    .monospacedDigit()
                    .fixedSize()
                VoiceLevelMeter(levels: voice.levels)
            }
            .foregroundStyle(Design.Palette.onAccent)
            .modifier(VoicePillSurface(fill: Design.Palette.accent))
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Stop recording")
        .accessibilityIdentifier("voice.stop")
    }

    @ViewBuilder
    private func noticeRow(_ notice: VoiceDictationNotice) -> some View {
        Group {
            switch notice {
            case .microphoneDenied:
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    Text("Microphone access is off. \(Text("Open Settings").underline())")
                        .frame(maxWidth: .infinity, minHeight: Design.minimumTapTarget, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IntentContentButtonStyle())
            case .engineUnavailable:
                Text("This voice model isn’t set up. Choose another in Settings.")
                    .frame(minHeight: Design.minimumTapTarget)
            case .noSpeech:
                Text("No speech heard.")
                    .frame(minHeight: Design.minimumTapTarget)
            case .recordingFailed:
                Text("Recording couldn’t start. Another app might be using the microphone.")
                    .frame(minHeight: Design.minimumTapTarget)
            }
        }
        .interFont(Constants.Typography.bodyXS)
        .foregroundStyle(Design.Palette.secondaryForeground(for: colorScheme, contrast: contrast))
        .padding(.horizontal, Design.Composer.trailingPadding)
        .accessibilityIdentifier("voice.notice")
    }
}

private struct VoicePillSurface: ViewModifier {
    var fill: Color?
    @Environment(\.colorScheme) private var colorScheme

    private typealias Design = Constants.Conversation.Design

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, Design.Composer.trailingPadding)
            .frame(maxWidth: .infinity, minHeight: Design.Voice.controlSize)
            .background(fill ?? Design.Palette.background(for: colorScheme), in: .capsule)
            .contentShape(.capsule)
    }
}

private struct VoiceStatusPill: View {
    let title: LocalizedStringKey
    @Environment(\.colorScheme) private var colorScheme

    private typealias Design = Constants.Conversation.Design

    var body: some View {
        HStack(spacing: Design.Voice.contentSpacing) {
            ProgressView()
            Text(title).interFont(Constants.Typography.bodySEmphasized)
        }
        .foregroundStyle(Design.Palette.foreground(for: colorScheme))
        .modifier(VoicePillSurface())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("voice.status")
    }
}

private struct VoiceInstallPill: View {
    let fraction: Double
    let onCancel: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private typealias Design = Constants.Conversation.Design

    var body: some View {
        HStack(spacing: 0) {
            Group {
                if fraction < 1 {
                    Text("Downloading \(fraction.formatted(.percent.precision(.fractionLength(0))))")
                } else {
                    Text("Preparing…")
                }
            }
            .interFont(Constants.Typography.bodySEmphasized)
            .monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("voice.installing")
            Button(action: onCancel) {
                Image(.close)
                    .resizable()
                    .scaledToFit()
                    .frame(width: Design.smallIconSize, height: Design.smallIconSize)
                    .accessibilityHidden(true)
                    .frame(minWidth: Design.minimumTapTarget, minHeight: Design.minimumTapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IntentContentButtonStyle())
            .accessibilityLabel("Cancel download")
            .accessibilityIdentifier("voice.cancelInstall")
        }
        .foregroundStyle(Design.Palette.foreground(for: colorScheme))
        .modifier(VoicePillSurface())
        .overlay {
            Rectangle()
                .fill(Design.Palette.foreground(for: colorScheme).opacity(Design.Voice.progressOpacity))
                .scaleEffect(x: fraction, anchor: .leading)
                .clipShape(.capsule)
                .allowsHitTesting(false)
                .animation(.smooth, value: fraction)
        }
    }
}

private struct VoiceLevelMeter: View {
    let levels: [Double]

    private typealias Layout = Constants.Conversation.Design.Voice

    private var bars: [Double] {
        Array(repeating: 0, count: max(0, VoiceDictationController.levelCount - levels.count)) + levels
    }

    var body: some View {
        HStack(spacing: Layout.levelBarSpacing) {
            ForEach(Array(bars.enumerated()), id: \.offset) { _, level in
                Capsule().frame(
                    width: Layout.levelBarWidth,
                    height: Layout.levelBarMinimumHeight
                        + level * (Layout.levelBarMaximumHeight - Layout.levelBarMinimumHeight)
                )
            }
        }
        .frame(height: Layout.levelBarMaximumHeight)
        .animation(.linear(duration: Layout.levelAnimationDuration), value: levels)
        .accessibilityHidden(true)
    }
}

private struct VoiceCircleButton: View {
    let image: ImageResource
    let label: LocalizedStringKey
    let identifier: String
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private typealias Design = Constants.Conversation.Design

    var body: some View {
        Button(action: action) {
            Image(image)
                .resizable()
                .scaledToFit()
                .frame(width: Design.iconSize, height: Design.iconSize)
                .accessibilityHidden(true)
                .foregroundStyle(Design.Palette.foreground(for: colorScheme))
                .frame(width: Design.Voice.controlSize, height: Design.Voice.controlSize)
                .background(Design.Palette.background(for: colorScheme), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(IntentContentButtonStyle())
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}
