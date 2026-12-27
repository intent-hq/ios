import FluidAudio
import Foundation

nonisolated enum VoiceWaveFile {
    private static let sampleRate: UInt32 = 16_000
    private static let bytesPerSample = UInt16(MemoryLayout<Int16>.size)
    private static let bitsPerSample = UInt16(Int16.bitWidth)
    private static let channelCount: UInt16 = 1
    private static let linearPCM: UInt16 = 1
    private static let formatChunkSize: UInt32 = 16
    private static let headerSizeAfterRiff: UInt32 = 36

    @concurrent
    static func data(from recording: VoiceRecording) async throws -> Data {
        let converter = AudioConverter(sampleRate: Double(sampleRate))
        let samples = try converter.resample(recording.samples, from: recording.sampleRate)
        let byteCount = UInt32(samples.count) * UInt32(bytesPerSample)
        var data = Data(capacity: Int(byteCount + headerSizeAfterRiff))
        data.append(contentsOf: "RIFF".utf8)
        append(headerSizeAfterRiff + byteCount, to: &data)
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(formatChunkSize, to: &data)
        append(linearPCM, to: &data)
        append(channelCount, to: &data)
        append(sampleRate, to: &data)
        append(sampleRate * UInt32(bytesPerSample), to: &data)
        append(bytesPerSample, to: &data)
        append(bitsPerSample, to: &data)
        data.append(contentsOf: "data".utf8)
        append(byteCount, to: &data)
        for sample in samples {
            append(Int16(max(-1, min(1, sample)) * Float(Int16.max)), to: &data)
        }
        return data
    }

    private static func append(_ value: some FixedWidthInteger, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
}
