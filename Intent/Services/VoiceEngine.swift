import SwiftUI

nonisolated enum VoiceEngine: String, Sendable {
    static let key = "voice.engine"

    case elevenlabs
    case fal
    case onDevice
    case openai
    case whisper

    static let keyedProviders: [Self] = [.elevenlabs, .fal, .openai]

    @MainActor static var preferred: Self? {
        get { PersistenceManager.shared.defaults.string(forKey: key).flatMap(Self.init) }
        set { PersistenceManager.shared.defaults.set(newValue?.rawValue, forKey: key) }
    }

    var title: LocalizedStringKey {
        switch self {
        case .elevenlabs: "ElevenLabs"
        case .fal: "fal.ai"
        case .onDevice: "On this device"
        case .openai: "OpenAI"
        case .whisper: "Whisper on your server"
        }
    }

    @MainActor var image: ImageResource { self == .onDevice ? .device5 : .connectionServer }

    var destination: LocalizedStringKey {
        switch self {
        case .elevenlabs: "Audio goes through your server to ElevenLabs."
        case .fal: "Audio goes through your server to fal.ai."
        case .onDevice: "English only. Your voice never leaves this device."
        case .openai: "Audio goes through your server to OpenAI."
        case .whisper: "Audio goes to your server and stays there."
        }
    }
}

nonisolated struct VoiceServerOption: Equatable, Sendable {
    let engine: VoiceEngine
    let model: String?
}
