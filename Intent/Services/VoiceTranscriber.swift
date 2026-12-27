import AVFoundation
import FluidAudio

nonisolated protocol VoiceTranscribing: Sendable {
    var isInstalled: Bool { get }

    func install(onProgress: @escaping @Sendable (Double) -> Void) async throws
    func prepare() async throws
    func transcribe(_ recording: VoiceRecording) async throws -> String
    func unload() async
    func uninstall() async throws
}

actor NemotronTranscriber: VoiceTranscribing {
    static let shared = NemotronTranscriber()

    private enum TranscriberError: Error {
        case invalidAudio
    }

    private static let chunkSize = NemotronChunkSize.ms2240
    private static let supportFilesShare = 0.05
    private static let supportFilesProgressEnd = 0.5
    private static let trailingSilence: TimeInterval = 0.5

    private let directory: URL
    private var loading: Task<StreamingNemotronAsrManager, any Error>?
    private var lastTranscription: Task<String, any Error>?

    nonisolated private var modelDirectory: URL { directory.appending(path: Self.chunkSize.repo.folderName) }
    nonisolated private var installedMarker: URL { modelDirectory.appending(path: ".intent-installed") }

    init(directory: URL = .applicationSupportDirectory.appending(path: "VoiceModels")) {
        self.directory = directory
        AppLogger.minimumLevel = .error
    }

    nonisolated var isInstalled: Bool {
        FileManager.default.fileExists(atPath: installedMarker.path)
    }

    func install(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)

        let manager = StreamingNemotronAsrManager(requestedChunkSize: Self.chunkSize)
        try await manager.loadModels(to: directory) { progress in
            onProgress(Self.overallProgress(progress.fractionCompleted))
        }
        try Task.checkCancellation()
        try Data().write(to: installedMarker)
        loading = Task { manager }
    }

    func prepare() async throws {
        _ = try await loadedManager()
    }

    func transcribe(_ recording: VoiceRecording) async throws -> String {
        let previous = lastTranscription
        let transcription = Task {
            _ = await previous?.result
            try Task.checkCancellation()
            return try await run(recording)
        }
        lastTranscription = transcription
        return try await withTaskCancellationHandler {
            try await transcription.value
        } onCancel: {
            transcription.cancel()
        }
    }

    func unload() {
        loading = nil
    }

    func uninstall() throws {
        loading = nil
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    nonisolated static func overallProgress(_ reported: Double) -> Double {
        guard reported > supportFilesProgressEnd else {
            return max(0, reported) / supportFilesProgressEnd * supportFilesShare
        }
        let encoder = (reported - supportFilesProgressEnd) / (1 - supportFilesProgressEnd)
        return min(1, supportFilesShare + encoder * (1 - supportFilesShare))
    }

    private func loadedManager() async throws -> StreamingNemotronAsrManager {
        if let loading { return try await loading.value }
        let source = modelDirectory
        let task = Task {
            let manager = StreamingNemotronAsrManager(requestedChunkSize: Self.chunkSize)
            try await manager.loadModels(from: source)
            return manager
        }
        loading = task
        do {
            return try await task.value
        } catch {
            if loading == task { loading = nil }
            throw error
        }
    }

    private func run(_ recording: VoiceRecording) async throws -> String {
        let manager = try await loadedManager()
        await manager.reset()
        _ = try await manager.process(audioBuffer: Self.audioBuffer(for: recording))
        return try await manager.finish().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func audioBuffer(for recording: VoiceRecording) throws -> sending AVAudioPCMBuffer {
        let silence = Int(recording.sampleRate * trailingSilence)
        let frameCount = recording.samples.count + silence
        guard let format = AVAudioFormat(standardFormatWithSampleRate: recording.sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)),
              let channel = buffer.floatChannelData?[0] else { throw TranscriberError.invalidAudio }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        let output = UnsafeMutableBufferPointer(start: channel, count: frameCount)
        let end = output.update(fromContentsOf: recording.samples)
        output[end...].update(repeating: 0)
        return buffer
    }
}
