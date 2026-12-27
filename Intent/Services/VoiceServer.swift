import Foundation
import Observation

@Observable
final class VoiceServer {
    enum State: Equatable {
        case loaded([VoiceServerOption])
        case unknown
    }

    private enum ServerError: Error {
        case invalidResponse
    }

    private static let transcriptionTimeout: TimeInterval = 120
    private static let missingSetupCodes: Set<String> = ["voice-no-api-key", "voice-whisper-model-missing"]
    private static let defaultFalModel = "fal-ai/elevenlabs/speech-to-text/scribe-v2"
    private static let falModelNames = [
        defaultFalModel: "ElevenLabs Scribe v2",
        "fal-ai/cohere-transcribe": "Cohere Transcribe",
        "fal-ai/elevenlabs/speech-to-text": "ElevenLabs Scribe v1",
        "fal-ai/speech-to-text": "NVIDIA Canary",
        "fal-ai/speech-to-text/turbo": "NVIDIA Canary Turbo",
        "fal-ai/wizper": "Wizper"
    ]

    private(set) var state = State.unknown
    @ObservationIgnored let connection: any ConnectionManagerRouting

    init(connection: any ConnectionManagerRouting) {
        self.connection = connection
    }

    var options: [VoiceServerOption] {
        guard case .loaded(let options) = state else { return [] }
        return options
    }

    func load() async {
        do {
            guard let selected = try await setting("voice.provider") as? String else {
                state = .loaded([])
                return
            }
            var options: [VoiceServerOption] = []
            for engine in VoiceEngine.keyedProviders {
                guard try await hasKey(for: engine) else { continue }
                options.append(VoiceServerOption(engine: engine, model: try await modelName(for: engine)))
            }
            if let whisper = await whisperOption() { options.append(whisper) }
            state = .loaded(
                options.filter { $0.engine.rawValue == selected } + options.filter { $0.engine.rawValue != selected }
            )
        } catch {
            AppLog.userInterface.error("Voice providers could not be read: \(error)")
            state = .unknown
        }
    }

    func transcribe(_ recording: VoiceRecording, with engine: VoiceEngine, workspaceId: String) async throws -> String {
        let audio = try await VoiceWaveFile.data(from: recording)
        do {
            let result = try await connection.request(
                "voice.transcribe",
                params: [
                    "audio": audio.base64EncodedString(),
                    "mimeType": "audio/wav",
                    "provider": engine.rawValue,
                    "workspaceId": workspaceId
                ],
                timeout: Self.transcriptionTimeout
            )
            guard let text = (result as? [String: Any])?["text"] as? String else { throw ServerError.invalidResponse }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            if Self.isMissingSetup(error) { state = .unknown }
            throw error
        }
    }

    static func isMissingSetup(_ error: any Error) -> Bool {
        (error as NSError).intentErrorDataCode.map(missingSetupCodes.contains) ?? false
    }

    private func setting(_ path: String) async throws -> Any? {
        do {
            let result = try await connection.request("settings.get", params: ["path": path])
            return (result as? [String: Any])?["value"]
        } catch let error as NSError where error.isInvalidParameters {
            return nil
        }
    }

    private func hasKey(for engine: VoiceEngine) async throws -> Bool {
        let value = try await setting("voice.\(engine.rawValue).apiKey") as? String
        return value?.isEmpty == false
    }

    private func modelName(for engine: VoiceEngine) async throws -> String? {
        switch engine {
        case .elevenlabs:
            return "Scribe v2"
        case .fal:
            let model = try await setting("voice.fal.model") as? String ?? Self.defaultFalModel
            return Self.falModelNames[model] ?? model
        case .openai:
            return try await setting("voice.openai.model") as? String
        case .onDevice, .whisper:
            return nil
        }
    }

    private func whisperOption() async -> VoiceServerOption? {
        let result = try? await connection.request("voice.whisperModels.list") as? [String: Any]
        guard let selected = result?["selected"] as? String,
              let models = result?["models"] as? [[String: Any]],
              models.contains(where: { $0["id"] as? String == selected && $0["state"] as? String == "ready" })
        else { return nil }
        return VoiceServerOption(engine: .whisper, model: selected)
    }
}
