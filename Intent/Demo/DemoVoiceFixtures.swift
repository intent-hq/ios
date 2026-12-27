#if DEBUG
import Foundation

nonisolated enum DemoVoiceScenario: String {
    case downloading
    case emptyModel
    case fails
    case holdsTranscription
    case microphoneDenied
    case ready
    case server

    private static let prefix = "--demo-voice="

    static var current: Self {
        LaunchOptions.current.arguments.first { $0.hasPrefix(prefix) }
            .flatMap { Self(rawValue: String($0.dropFirst(prefix.count))) } ?? .ready
    }
}

enum DemoVoiceServer {
    static let transcript = "Rename the settings page and update its screenshots."

    static func response(for method: String, params: [String: Any]) -> Any? {
        guard DemoVoiceScenario.current == .server else { return nil }
        switch (method, params["path"] as? String) {
        case ("settings.get", "voice.provider"): return ["value": "fal"]
        case ("settings.get", "voice.fal.apiKey"): return ["value": "********"]
        case ("voice.transcribe", _): return ["text": transcript, "provider": params["provider"] ?? ""]
        default: return nil
        }
    }
}

actor DemoVoiceTranscriber: VoiceTranscribing {
    static let transcript = "Add a settings page and keep the existing tests green."
    private static let heldProgress = 0.42

    private enum DemoError: Error {
        case failed
    }

    nonisolated var isInstalled: Bool {
        ![.downloading, .emptyModel, .server].contains(DemoVoiceScenario.current)
    }

    func install(onProgress: @Sendable (Double) -> Void) async throws {
        onProgress(Self.heldProgress)
        if DemoVoiceScenario.current == .downloading { try await hold() }
    }

    func prepare() {}

    func transcribe(_: VoiceRecording) async throws -> String {
        switch DemoVoiceScenario.current {
        case .fails: throw DemoError.failed
        case .holdsTranscription: try await hold()
        case .downloading, .emptyModel, .microphoneDenied, .ready, .server: break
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
    private static let levelStep = 7
    private static let sampleRate: Double = 16_000

    func requestPermission() async -> Bool {
        await Task.yield()
        return DemoVoiceScenario.current != .microphoneDenied
    }

    func start(onLevel: (Double) -> Void, onInterruption _: () -> Void) async {
        await Task.yield()
        let count = VoiceDictationController.levelCount
        for index in 0..<count {
            onLevel(Double(index * Self.levelStep % count) / Double(count))
        }
    }

    func stop() -> VoiceRecording {
        VoiceRecording(samples: Array(repeating: 0, count: Int(Self.sampleRate)), sampleRate: Self.sampleRate)
    }
}
#endif
