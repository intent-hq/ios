import AVFoundation
import Synchronization

nonisolated struct VoiceRecording: Equatable, Sendable {
    let samples: [Float]
    let sampleRate: Double

    var duration: TimeInterval { sampleRate > 0 ? Double(samples.count) / sampleRate : 0 }
}

nonisolated enum VoiceLevel {
    private static let floorDecibels: Float = -50
    private static let ceilingDecibels: Float = -12
    private static let decibelsPerDecade: Float = 20

    static func normalized(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        let meanSquare = samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)
        guard meanSquare > 0 else { return 0 }
        let decibels = decibelsPerDecade * log10(meanSquare.squareRoot())
        return Double(min(1, max(0, (decibels - floorDecibels) / (ceilingDecibels - floorDecibels))))
    }
}

protocol VoiceCapturing: AnyObject {
    func requestPermission() async -> Bool
    func start(onLevel: @escaping (Double) -> Void, onInterruption: @escaping () -> Void) async throws
    func stop() -> VoiceRecording
}

nonisolated private final class VoiceSampleBuffer: Sendable {
    private let samples = Mutex<[Float]>([])

    func append(_ newSamples: [Float]) {
        samples.withLock { $0.append(contentsOf: newSamples) }
    }

    func drain() -> [Float] {
        samples.withLock { stored in
            defer { stored = [] }
            return stored
        }
    }
}

final class VoiceRecorder: VoiceCapturing {
    private enum RecorderError: Error {
        case noInput
    }

    private static let tapBufferSize: AVAudioFrameCount = 2_400

    private let buffer = VoiceSampleBuffer()
    private var engine: AVAudioEngine?
    private var lease: UUID?
    private var sampleRate: Double = 0
    private var observers: [any NSObjectProtocol] = []
    private var onLevel: ((Double) -> Void)?
    private var onInterruption: (() -> Void)?

    func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start(onLevel: @escaping (Double) -> Void, onInterruption: @escaping () -> Void) async throws {
        self.onLevel = onLevel
        self.onInterruption = onInterruption
        lease = try await MediaAudioSession.shared.acquire(.dictation)
        do {
            let engine = AVAudioEngine()
            self.engine = engine
            sampleRate = engine.inputNode.outputFormat(forBus: 0).sampleRate
            try run(engine)
            observe(engine)
        } catch {
            _ = stop()
            throw error
        }
    }

    func stop() -> VoiceRecording {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        onLevel = nil
        onInterruption = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        if let lease {
            self.lease = nil
            Task { try? await MediaAudioSession.shared.release(lease) }
        }
        return VoiceRecording(samples: buffer.drain(), sampleRate: sampleRate)
    }

    private func run(_ engine: AVAudioEngine) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.sampleRate == sampleRate, format.channelCount > 0 else {
            throw RecorderError.noInput
        }
        input.removeTap(onBus: 0)
        let buffer = buffer
        input.installTap(onBus: 0, bufferSize: Self.tapBufferSize, format: format) { @Sendable [weak self] audio, _ in
            guard let channel = audio.floatChannelData?[0] else { return }
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(audio.frameLength)))
            buffer.append(samples)
            let level = VoiceLevel.normalized(samples)
            Task { @MainActor in self?.onLevel?(level) }
        }
        engine.prepare()
        try engine.start()
    }

    private func observe(_ engine: AVAudioEngine) {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
            ) { @Sendable [weak self] _ in
                Task { @MainActor in self?.resumeAfterConfigurationChange() }
            },
            center.addObserver(
                forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
            ) { @Sendable [weak self] notification in
                let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                guard type == AVAudioSession.InterruptionType.began.rawValue else { return }
                Task { @MainActor in self?.onInterruption?() }
            }
        ]
    }

    private func resumeAfterConfigurationChange() {
        guard let engine, !engine.isRunning else { return }
        do { try run(engine) } catch { onInterruption?() }
    }
}
