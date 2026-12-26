#if DEBUG
import Foundation

nonisolated enum DemoVoiceScenario: String {
    case downloading
    case emptyModel
    case fails
    case holdsTranscription
    case microphoneDenied
    case ready

    private static let prefix = "--demo-voice="

    static var current: Self {
        LaunchOptions.current.arguments.first { $0.hasPrefix(prefix) }
            .flatMap { Self(rawValue: String($0.dropFirst(prefix.count))) } ?? .ready
    }
}

actor DemoVoiceTranscriber: VoiceTranscribing {
    static let transcript = "Add a settings page and keep the existing tests green."
    private static let heldProgress = 0.42

    private enum DemoError: Error {
        case failed
    }

    nonisolated var isInstalled: Bool {
        ![.downloading, .emptyModel].contains(DemoVoiceScenario.current)
    }

    func install(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        onProgress(Self.heldProgress)
        if DemoVoiceScenario.current == .downloading { try await hold() }
    }

    func prepare() {}

    func transcribe(_: VoiceRecording) async throws -> String {
        switch DemoVoiceScenario.current {
        case .fails: throw DemoError.failed
        case .holdsTranscription: try await hold()
        case .downloading, .emptyModel, .microphoneDenied, .ready: break
        }
        return Self.transcript
    }

    func unload() {}

    func uninstall() {}

    private func hold() async throws {
        try await Task.sleep(for: .seconds(TimeInterval(Int32.max)))
    }
}

final class DemoVoiceCapture: VoiceCapturing {
    private static let pattern: [Double] = [0.15, 0.4, 0.75, 0.55, 0.9, 0.35, 0.6, 0.2, 0.05, 0.5, 0.8, 0.3]
    private static let sampleRate: Double = 16_000

    func requestPermission() async -> Bool {
        await Task.yield()
        return DemoVoiceScenario.current != .microphoneDenied
    }

    func start(onLevel: @escaping (Double) -> Void, onInterruption _: @escaping () -> Void) async throws {
        await Task.yield()
        for index in 0..<VoiceDictationController.levelCount {
            onLevel(Self.pattern[index % Self.pattern.count])
        }
    }

    func stop() -> VoiceRecording {
        VoiceRecording(samples: Array(repeating: 0, count: Int(Self.sampleRate)), sampleRate: Self.sampleRate)
    }
}
#endif
