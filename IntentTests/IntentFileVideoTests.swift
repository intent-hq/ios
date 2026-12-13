import AVFoundation
import Foundation
@testable import Intent
import SwiftUI
import Testing
import Textual
import UIKit

@MainActor
struct IntentFileVideoTests {
    @Test(arguments: ["mp4", "mov", "m4v"], [0, 1])
    func fileVideoProducesPlayablePoster(_ ext: String, firstFrameSecond: Int) async throws {
        let start = CMTime(value: Int64(firstFrameSecond), timescale: 1)
        let bytes = try await Self.videoBytes(duration: 2, firstFrame: start)
        let connection = FakeConnectionManager()
        let midpoint = bytes.count / 2
        connection.responseQueueMap["file.readChunk"] = [
            Self.chunk(Data(bytes.prefix(midpoint)), size: bytes.count),
            Self.chunk(Data(bytes.suffix(from: midpoint)), size: bytes.count)
        ]
        let fileLoader = WorkspaceFileImageLoader(connection: connection)
        var loader = IntentFileAttachmentLoader(workspaceId: "current", fallback: .image())
        loader.fileVideo = { workspaceId, path in
            try await fileLoader.video(workspaceId: workspaceId, path: path)
        }
        let prefix = ext == "mp4" ? "intent://local/file/" : "intent://local/linked/file/"
        let url = try #require(URL(string: prefix + ".intent/launch-logo-100pt/launch-gradient." + ext))
        let attachment = try await loader.resolvedAttachment(for: url, text: "", fallback: forbiddenFallback)
        let video = try #require(MarkdownTextView.playbackVideo(for: attachment))
        #expect(video.poster.size.width == 16)
        #expect(try Data(contentsOf: video.url) == bytes)
        #expect(MarkdownTextView.lightboxImage(for: attachment) == nil)
        #expect(try await AVURLAsset(url: video.url).load(.isPlayable))
        let cached = try await loader.resolvedAttachment(for: url, text: "", fallback: forbiddenFallback)
        #expect(MarkdownTextView.playbackVideo(for: cached) === video)
        let requests = connection.paramsForMethod("file.readChunk")
        #expect(requests.count == 2)
        #expect(requests.first?["workspaceId"] as? String == (ext == "mp4" ? "current" : "linked"))
        #expect(requests.last?["offset"] as? Int == midpoint)
    }

    @Test func savedVideoUsesMIMEWithoutFileExtension() async throws {
        let bytes = try await Self.videoBytes()
        let connection = FakeConnectionManager()
        connection.responseMap["note.readAsset"] = ["data": bytes.base64EncodedString(), "mimeType": "video/mp4"]
        let fileLoader = WorkspaceFileImageLoader(connection: connection)
        var loader = IntentFileAttachmentLoader(workspaceId: "current", fallback: .image())
        loader.assetMedia = { workspaceId, assetId in
            try await fileLoader.assetMedia(workspaceId: workspaceId, assetId: assetId)
        }
        let url = try #require(URL(string: "workspace-asset://linked/asset-id?backend=other"))
        let attachment = try await loader.resolvedAttachment(for: url, text: "Clip", fallback: forbiddenFallback)
        let video = try #require(MarkdownTextView.playbackVideo(for: attachment))
        #expect(video.poster.size.width == 16)
        #expect(try Data(contentsOf: video.url) == bytes)
        #expect(connection.paramsForMethod("note.readAsset").first?["workspaceId"] as? String == "linked")
        #expect(connection.paramsForMethod("file.readChunk").isEmpty)
    }

    @Test(arguments: ["webm", "missing", "corrupt", "oversized", "no-workspace"])
    func unavailableFileVideoIsLabelledVideo(_ failure: String) async throws {
        let connection = FakeConnectionManager()
        if failure == "missing" {
            connection.errorMap["file.readChunk"] = URLError(.fileDoesNotExist)
        } else {
            connection.responseMap["file.readChunk"] = Self.chunk(Data([0]), size:
                failure == "oversized" ? ImportedPhotoVideo.maxBytes + 1 : 1)
        }
        let fileLoader = WorkspaceFileImageLoader(connection: connection)
        var loader = IntentFileAttachmentLoader(workspaceId: failure == "no-workspace" ? nil : "ws", fallback: .image())
        loader.fileVideo = { workspaceId, path in
            try await fileLoader.video(workspaceId: workspaceId, path: path)
        }
        let name = failure == "webm" ? "clip.webm" : "clip.mp4"
        let url = try #require(URL(string: "intent://local/file/" + name))
        let attachment = try await loader.resolvedAttachment(for: url, text: "", fallback: forbiddenFallback)
        let placeholder = try #require(attachment.base as? IntentFileVideoFailureAttachment)
        #expect(placeholder.description == "Video: \(name)")
        #expect(placeholder.prepareRetry(using: fileLoader) == (failure != "no-workspace"))
        #expect(MarkdownTextView.playbackVideo(for: attachment) == nil)
        #expect(MarkdownTextView.lightboxImage(for: attachment) == nil)
    }

    @Test(arguments: ["video/webm", "video/mp4"])
    func failedVideoAssetStaysLabelledVideoAfterNegativeCaching(_ mime: String) async throws {
        let connection = FakeConnectionManager()
        connection.responseMap["note.readAsset"] = ["data": "AA==", "mimeType": mime]
        let fileLoader = WorkspaceFileImageLoader(connection: connection)
        var loader = IntentFileAttachmentLoader(workspaceId: nil, fallback: .image())
        loader.assetMedia = { workspaceId, assetId in
            try await fileLoader.assetMedia(workspaceId: workspaceId, assetId: assetId)
        }
        let url = try #require(URL(string: "workspace-asset://ws/opaque-id"))
        for _ in 0..<2 {
            let attachment = try await loader.resolvedAttachment(for: url, text: "", fallback: forbiddenFallback)
            #expect((attachment.base as? IntentFileVideoFailureAttachment)?.description == "Video: opaque-id")
        }
        #expect(connection.paramsForMethod("note.readAsset").count == 1)

        let bytes = try await Self.videoBytes()
        connection.responseMap["note.readAsset"] = ["data": bytes.base64EncodedString(), "mimeType": "video/mp4"]
        let failed = try await loader.resolvedAttachment(for: url, text: "", fallback: forbiddenFallback)
        let placeholder = try #require(failed.base as? IntentFileVideoFailureAttachment)
        #expect(placeholder.prepareRetry(using: fileLoader))
        let retried = try await loader.resolvedAttachment(for: url, text: "", fallback: forbiddenFallback)
        #expect(MarkdownTextView.playbackVideo(for: retried) != nil)
        #expect(connection.paramsForMethod("note.readAsset").count == 2)
    }

    @Test(arguments: ["network", "unplayable"])
    func forgettingFileVideoFailureAllowsRefetch(_ failure: String) async throws {
        let connection = FakeConnectionManager()
        connection.errorMap["file.readChunk"] = failure == "network"
            ? URLError(.timedOut) : WorkspaceFileImageLoader.LoadError.notAVideo
        let fileLoader = WorkspaceFileImageLoader(connection: connection)
        var loader = IntentFileAttachmentLoader(workspaceId: "current", fallback: .image())
        loader.fileVideo = { workspaceId, path in
            try await fileLoader.video(workspaceId: workspaceId, path: path)
        }
        let url = try #require(URL(string: "intent://local/linked/file/clip.mp4"))
        _ = try await loader.resolvedAttachment(for: url, text: "", fallback: forbiddenFallback)
        let failed = try await loader.resolvedAttachment(for: url, text: "", fallback: forbiddenFallback)
        let placeholder = try #require(failed.base as? IntentFileVideoFailureAttachment)
        #expect(connection.paramsForMethod("file.readChunk").count == 1)

        let bytes = try await Self.videoBytes()
        connection.errorMap["file.readChunk"] = nil
        connection.responseMap["file.readChunk"] = Self.chunk(bytes, size: bytes.count)
        #expect(placeholder.prepareRetry(using: fileLoader))
        let retried = try await loader.resolvedAttachment(for: url, text: "", fallback: forbiddenFallback)
        let video = try #require(MarkdownTextView.playbackVideo(for: retried))
        #expect(try Data(contentsOf: video.url) == bytes)
        #expect(connection.paramsForMethod("file.readChunk").count == 2)
        #expect(connection.paramsForMethod("file.readChunk").last?["workspaceId"] as? String == "linked")
    }

    @Test func attachmentReferenceVideoResolvesAndCachesExtensionlessFile() async throws {
        let bytes = try await Self.videoBytes()
        let connection = FakeConnectionManager()
        let path = ".intent/attachments/opaque-id"
        connection.responseMap["file.getAttachmentInfo"] = ["path": path, "exists": true]
        connection.responseMap["file.readChunk"] = Self.chunk(bytes, size: bytes.count)
        let loader = AttachmentImageLoader(
            connection: connection, fileLoader: WorkspaceFileImageLoader(connection: connection)
        )

        let video = try await loader.video(workspaceId: "linked", attachmentId: "attachment-id", mimeType: "video/mp4")
        #expect(video.poster.size.width == 16)
        #expect(video.url.pathExtension == "mp4")
        #expect(try Data(contentsOf: video.url) == bytes)
        #expect(try await AVURLAsset(url: video.url).load(.isPlayable))
        let cached = try await loader.video(workspaceId: "linked", attachmentId: "attachment-id", mimeType: "video/mp4")
        #expect(cached === video)
        let info = connection.paramsForMethod("file.getAttachmentInfo")
        #expect(info.count == 1)
        #expect(info.first?["attachmentId"] as? String == "attachment-id")
        let chunks = connection.paramsForMethod("file.readChunk")
        #expect(chunks.count == 1)
        #expect(chunks.first?["path"] as? String == path)
        #expect(chunks.first?["workspaceId"] as? String == "linked")
    }

    @Test(arguments: ["file.getAttachmentInfo", "file.readChunk"])
    func attachmentReferenceVideoRetriesFailedResolutionOrFetch(_ method: String) async throws {
        let connection = FakeConnectionManager()
        let path = ".intent/attachments/clip.mov"
        connection.responseMap["file.getAttachmentInfo"] = ["path": path, "exists": true]
        connection.errorMap[method] = URLError(.timedOut)
        let loader = AttachmentImageLoader(
            connection: connection, fileLoader: WorkspaceFileImageLoader(connection: connection)
        )
        await #expect(throws: URLError(.timedOut)) {
            _ = try await loader.video(workspaceId: "ws", attachmentId: "attachment-id")
        }
        let bytes = try await Self.videoBytes()
        connection.errorMap[method] = nil
        connection.responseMap["file.readChunk"] = Self.chunk(bytes, size: bytes.count)
        let video = try await loader.retryVideo(workspaceId: "ws", attachmentId: "attachment-id")

        #expect(try Data(contentsOf: video.url) == bytes)
        #expect(connection.paramsForMethod(method).count == 2)
    }

    @Test func videoCacheCostIncludesOnlyDecodedPoster() async throws {
        let bytes = try await Self.videoBytes()
        let video = try await WorkspaceVideo.prepare(data: bytes, path: "clip.mp4")
        let poster = try #require(video.poster.cgImage)
        #expect(video.byteCount == bytes.count)
        #expect(WorkspaceFileImageLoader.cost(of: .video(video)) == poster.bytesPerRow * poster.height)
    }

    @Test func videoCacheRetainsAtMostEightFilesWithoutInterruptingPlayback() async throws {
        let bytes = try await Self.videoBytes()
        let connection = FakeConnectionManager()
        connection.responseMap["file.readChunk"] = Self.chunk(bytes, size: bytes.count)
        connection.responseMap["note.readAsset"] = ["data": bytes.base64EncodedString(), "mimeType": "video/mp4"]
        let loader = WorkspaceFileImageLoader(connection: connection)
        var playbackOwner: WorkspaceVideo? = try await loader.video(workspaceId: "ws", path: "first.mp4")
        let firstURL = try #require(playbackOwner?.url)

        for index in 1...8 {
            if index.isMultiple(of: 2) {
                _ = try await loader.assetMedia(workspaceId: "ws", assetId: "asset-\(index)")
            } else {
                _ = try await loader.video(workspaceId: "ws", path: "clip-\(index).mp4")
            }
        }
        let retainedBytes = try withExtendedLifetime(playbackOwner) {
            try Data(contentsOf: firstURL)
        }
        #expect(retainedBytes == bytes)
        let reloaded = try await loader.video(workspaceId: "ws", path: "first.mp4")
        #expect(reloaded.url != firstURL)
        #expect(connection.paramsForMethod("file.readChunk").count == 6)
        #expect(connection.paramsForMethod("note.readAsset").count == 4)

        playbackOwner = nil
        try await waitUntil("evicted video removed after playback releases it") {
            !FileManager.default.fileExists(atPath: firstURL.path)
        }
    }

    @Test(arguments: [1.0, 0.1])
    func videoPosterIsCappedAtThreeTimesTranscriptSize(_ duration: Double) async throws {
        let bytes = try await Self.videoBytes(side: 960, duration: duration)
        let video = try await WorkspaceVideo.prepare(data: bytes, path: "clip.mp4")
        let poster = try #require(video.poster.cgImage)
        #expect(poster.width == 480)
        #expect(poster.height == 480)
    }

    private func forbiddenFallback() -> AnyAttachment {
        Issue.record("Workspace video must not reach the network fallback")
        return AnyAttachment(IntentFileFailureAttachment(altText: "unexpected fallback"))
    }

    @Test func temporaryVideoIsRemovedWhenLastOwnerReleasesIt() async throws {
        let bytes = try await Self.videoBytes()
        var video: WorkspaceVideo? = try await WorkspaceVideo.prepare(data: bytes, path: "clip.mp4")
        let url = try #require(video?.url)
        var playbackOwner = video
        video = nil
        #expect(playbackOwner?.url == url)
        #expect(FileManager.default.fileExists(atPath: url.path))
        playbackOwner = nil
        try await waitUntil("video removed after final owner releases it") {
            !FileManager.default.fileExists(atPath: url.path)
        }
    }

    @Test(arguments: [
        ("Recording.mp4", "mp4", "Recording.mp4"),
        ("Recording.MOV", "mov", "Recording.mov"),
        ("Demo walkthrough", "mp4", "Demo walkthrough.mp4"),
        ("v1.2 release", "mp4", "v1.2 release.mp4"),
        ("  Q3: demo.mp4 ", "mp4", "Q3- demo.mp4"),
        ("a/b\\c\nd.mp4", "mp4", "a-b-c-d.mp4"),
        ("..hidden.mp4", "mp4", "hidden.mp4"),
        ("   ", "mp4", "Video.mp4"),
        (String(repeating: "x", count: 300) + ".mp4", "mp4", String(repeating: "x", count: 200) + ".mp4")
    ])
    func videoExportFileNameIsASafeSingleComponent(_ name: String, pathExtension: String, expected: String) {
        #expect(WorkspaceVideo.exportFileName(for: name, pathExtension: pathExtension) == expected)
    }

    @Test func sharedVideoUsesItsDisplayNameAndIsRemovedWithTheVideo() async throws {
        let bytes = try await Self.videoBytes()
        var video: WorkspaceVideo? = try await WorkspaceVideo.prepare(data: bytes, path: "clip.mp4")
        let shared = try #require(try video?.shareFile(named: "Recording.mp4"))
        #expect(shared.lastPathComponent == "Recording.mp4")
        #expect(try video?.shareFile(named: "Recording.mp4") == shared)
        #expect(FileManager.default.contentsEqual(atPath: shared.path, andPath: try #require(video?.url).path))
        video = nil
        try await waitUntil("shared video copy removed with the video") {
            !FileManager.default.fileExists(atPath: shared.path)
        }
    }

    @Test func unavailableVideoSymbolPreservesItsSquareAspectRatio() throws {
        let placeholder = IntentFileVideoFailureAttachment(name: "unsupported-demo.webm")
        let renderer = ImageRenderer(content: placeholder.body)
        let image = try #require(renderer.uiImage)
        #expect(image.size.width > 0)
        #expect(image.size.width == image.size.height)
    }

    private static func chunk(_ data: Data, size: Int) -> [String: Any] {
        ["content": data.base64EncodedString(), "bytesRead": data.count, "size": size]
    }

    static func videoBytes(side: Int = 16, duration: Double = 1, firstFrame: CMTime = .zero) async throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("video-test-\(UUID()).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: side, AVVideoHeightKey: side
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: side, kCVPixelBufferHeightKey as String: side
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        let pool = try #require(adaptor.pixelBufferPool)
        #expect(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess)
        let frame = try #require(buffer)
        CVPixelBufferLockBaseAddress(frame, [])
        if let base = CVPixelBufferGetBaseAddress(frame) {
            memset(base, 0x7F, CVPixelBufferGetDataSize(frame))
        }
        CVPixelBufferUnlockBaseAddress(frame, [])
        #expect(adaptor.append(frame, withPresentationTime: firstFrame))
        writer.endSession(atSourceTime: CMTime(seconds: duration, preferredTimescale: 30))
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
        return try Data(contentsOf: url)
    }
}
