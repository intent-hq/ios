import Foundation
import Observation

enum VoiceDictationNotice: Equatable {
    case microphoneDenied
    case noSpeech
    case recordingFailed
}

@Observable
final class VoiceDictationController {
    enum Phase: Equatable {
        case confirmingDownload
        case idle
        case recording(since: Date)
        case starting
        case transcribing
        case transcriptionFailed(VoiceRecording)
    }

    static let minimumDuration: TimeInterval = 0.3
    static let maximumDuration: Duration = .seconds(maximumSeconds)
    static let levelCount = 24
    private static let maximumSeconds = 120

    private(set) var phase: Phase = .idle
    private(set) var notice: VoiceDictationNotice?
    private(set) var levels: [Double] = []

    let model: VoiceModelStore
    @ObservationIgnored private let makeCapture: () -> any VoiceCapturing
    @ObservationIgnored private var capture: (any VoiceCapturing)?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var onTranscript: ((String) -> Void)?

    init(
        model: VoiceModelStore = .shared,
        makeCapture: (() -> any VoiceCapturing)? = nil
    ) {
        self.model = model
        self.makeCapture = makeCapture ?? Self.defaultCapture
    }

    private static func defaultCapture() -> any VoiceCapturing {
        #if DEBUG
        if DemoMode.isEnabled { return DemoVoiceCapture() }
        #endif
        return VoiceRecorder()
    }

    var isBusy: Bool {
        switch phase {
        case .recording, .starting, .transcribing: true
        case .confirmingDownload, .idle, .transcriptionFailed: false
        }
    }

    func start(onTranscript: @escaping (String) -> Void) {
        guard phase == .idle else { return }
        notice = nil
        switch model.state {
        case .failed, .notInstalled:
            phase = .confirmingDownload
        case .installing:
            return
        case .installed:
            self.onTranscript = onTranscript
            phase = .starting
            let capture = makeCapture()
            work = Task { await record(with: capture) }
        }
    }

    func confirmDownload() {
        guard phase == .confirmingDownload else { return }
        phase = .idle
        model.install()
    }

    func declineDownload() {
        guard phase == .confirmingDownload else { return }
        phase = .idle
    }

    func finish() {
        guard case .recording = phase, let capture else {
            if phase == .starting { cancel() }
            return
        }
        work?.cancel()
        self.capture = nil
        levels = []
        let recording = capture.stop()
        guard recording.duration >= Self.minimumDuration else {
            phase = .idle
            return
        }
        transcribe(recording)
    }

    func retry() {
        guard case .transcriptionFailed(let recording) = phase else { return }
        transcribe(recording)
    }

    func cancel() {
        work?.cancel()
        _ = capture?.stop()
        capture = nil
        levels = []
        phase = .idle
    }

    private func record(with capture: any VoiceCapturing) async {
        guard await capture.requestPermission() else {
            fail(with: .microphoneDenied)
            return
        }
        guard !Task.isCancelled else { return }
        do {
            try await capture.start { [weak self] level in
                self?.append(level)
            } onInterruption: { [weak self] in
                self?.finish()
            }
        } catch {
            fail(with: .recordingFailed)
            return
        }
        guard !Task.isCancelled else {
            _ = capture.stop()
            return
        }
        self.capture = capture
        phase = .recording(since: .now)
        let transcriber = model.transcriber
        Task { try? await transcriber.prepare() }
        do { try await Task.sleep(for: Self.maximumDuration) } catch { return }
        finish()
    }

    private func transcribe(_ recording: VoiceRecording) {
        phase = .transcribing
        let transcriber = model.transcriber
        work = Task {
            do {
                let text = try await transcriber.transcribe(recording)
                guard !Task.isCancelled else { return }
                phase = .idle
                if text.isEmpty {
                    notice = .noSpeech
                } else {
                    onTranscript?(text)
                }
            } catch {
                guard !Task.isCancelled else { return }
                AppLog.userInterface.error("Voice transcription failed: \(error)")
                phase = .transcriptionFailed(recording)
            }
        }
    }

    private func append(_ level: Double) {
        levels = Array((levels + [level]).suffix(Self.levelCount))
    }

    private func fail(with notice: VoiceDictationNotice) {
        guard !Task.isCancelled else { return }
        phase = .idle
        self.notice = notice
    }
}
