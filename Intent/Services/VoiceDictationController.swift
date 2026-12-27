import Foundation
import Observation

enum VoiceDictationNotice: Equatable {
    case engineUnavailable
    case microphoneDenied
    case noSpeech
    case recordingFailed
}

@Observable
final class VoiceDictationController {
    enum Phase: Equatable {
        case choosingEngine
        case confirmingDownload
        case idle
        case recording(since: Date)
        case starting
        case transcribing
        case transcriptionFailed(VoiceRecording)
    }

    private struct EngineUnavailable: Error {}

    static let minimumDuration: TimeInterval = 0.3
    static let maximumDuration: Duration = .seconds(maximumSeconds)
    static let levelCount = 24
    private static let maximumSeconds = 120

    private(set) var phase: Phase = .idle
    private(set) var notice: VoiceDictationNotice?
    private(set) var levels: [Double] = []

    let model: VoiceModelStore
    private(set) var server: VoiceServer?
    @ObservationIgnored private let makeCapture: () -> any VoiceCapturing
    @ObservationIgnored private var capture: (any VoiceCapturing)?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var workspaceId = ""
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
        case .choosingEngine, .confirmingDownload, .idle, .transcriptionFailed: false
        }
    }

    func start(
        on connection: any ConnectionManagerRouting,
        workspaceId: String,
        onTranscript: @escaping (String) -> Void
    ) {
        guard phase == .idle else { return }
        notice = nil
        self.workspaceId = workspaceId
        self.onTranscript = onTranscript
        if server?.connection !== connection { server = VoiceServer(connection: connection) }
        phase = .starting
        work = Task {
            let engine = await resolvedEngine()
            guard !Task.isCancelled else { return }
            if let engine { await begin(with: engine) } else { phase = .choosingEngine }
        }
    }

    func choose(_ engine: VoiceEngine) {
        guard phase == .choosingEngine else { return }
        VoiceEngine.preferred = engine
        if engine == .onDevice, model.state != .installed {
            phase = .idle
            model.install()
            return
        }
        phase = .starting
        work = Task { await begin(with: engine) }
    }

    func dismissChoice() {
        guard phase == .choosingEngine else { return }
        phase = .idle
    }

    func confirmDownload() {
        guard phase == .confirmingDownload else { return }
        phase = .idle
        VoiceEngine.preferred = .onDevice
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
        notice = nil
        phase = .idle
    }

    private func resolvedEngine() async -> VoiceEngine? {
        let preferred = VoiceEngine.preferred
        guard preferred != .onDevice, let server else { return .onDevice }
        if preferred == nil || server.state == .unknown { await server.load() }
        guard case .loaded(let options) = server.state else { return preferred ?? .onDevice }
        if options.isEmpty { return .onDevice }
        return options.contains { $0.engine == preferred } ? preferred : nil
    }

    private func begin(with engine: VoiceEngine) async {
        if engine == .onDevice {
            switch model.state {
            case .failed, .notInstalled:
                phase = .confirmingDownload
                return
            case .installing:
                phase = .idle
                return
            case .installed:
                break
            }
        }
        await record(with: makeCapture(), engine: engine)
    }

    private func record(with capture: any VoiceCapturing, engine: VoiceEngine) async {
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
        if engine == .onDevice {
            let transcriber = model.transcriber
            Task { try? await transcriber.prepare() }
        }
        do { try await Task.sleep(for: Self.maximumDuration) } catch { return }
        finish()
    }

    private func transcribe(_ recording: VoiceRecording) {
        phase = .transcribing
        notice = nil
        work = Task {
            do {
                let text = try await text(for: recording)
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
                if error is EngineUnavailable || VoiceServer.isMissingSetup(error) { notice = .engineUnavailable }
                phase = .transcriptionFailed(recording)
            }
        }
    }

    private func text(for recording: VoiceRecording) async throws -> String {
        guard let engine = await resolvedEngine() else { throw EngineUnavailable() }
        try Task.checkCancellation()
        if engine != .onDevice, let server {
            return try await server.transcribe(recording, with: engine, workspaceId: workspaceId)
        }
        guard model.state == .installed else { throw EngineUnavailable() }
        return try await model.transcriber.transcribe(recording)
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
