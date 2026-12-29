import AVFoundation
import Foundation
import ObjectiveC
import UIKit
import UniformTypeIdentifiers

nonisolated final class WorkspaceVideo: Sendable, Hashable {
    struct StreamDescriptor: Sendable {
        let workspaceId: String
        let source: MediaTicketSource
        let path: String
        let mimeType: String
        let client: MediaStreamClient
    }

    struct PlaybackAsset: @unchecked Sendable {
        let asset: AVURLAsset
        let resourceLoader: MediaStreamResourceLoaderDelegate?
    }

    private enum Backing: Sendable {
        case localFile(URL)
        case stream(StreamDescriptor)
    }

    private enum ResourceLoaderAssociation {
        nonisolated(unsafe) static var key: UInt8 = 0
    }

    let url: URL
    let poster: UIImage
    let byteCount: Int
    private let backing: Backing
    private static let posterScale: CGFloat = 3
    private static let posterTimescale: CMTimeScale = 600
    private static let posterToleranceSeconds = 0.1
    private static let posterTime = CMTime(seconds: 0.5, preferredTimescale: posterTimescale)
    private static let posterTolerance = CMTime(seconds: posterToleranceSeconds, preferredTimescale: posterTimescale)

    private init(url: URL, poster: UIImage, byteCount: Int, backing: Backing) {
        self.url = url
        self.poster = poster
        self.byteCount = byteCount
        self.backing = backing
    }

    deinit {
        if case .localFile(let fileURL) = backing {
            Task.detached(priority: .utility) {
                try? FileManager.default.removeItem(at: fileURL)
                try? FileManager.default.removeItem(at: Self.shareDirectory(for: fileURL))
            }
        }
    }

    var isStreamed: Bool {
        if case .stream = backing { return true }
        return false
    }

    var uniformTypeIdentifier: String {
        switch backing {
        case .localFile(let fileURL):
            return UTType(filenameExtension: fileURL.pathExtension)?.identifier ?? AVFileType.mp4.rawValue
        case .stream(let descriptor):
            return MediaStreamURLScheme.uniformTypeIdentifier(forMimeType: descriptor.mimeType, path: descriptor.path)
        }
    }

    private static let fallbackExportBase = "Video"
    private static let maxExportBaseLength = 200
    private static let okStatus = 200
    private static let partialContentStatus = 206

    static func exportFileName(for name: String, pathExtension: String) -> String {
        let unsafe = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)
        var base = String(String.UnicodeScalarView(name.unicodeScalars.map { unsafe.contains($0) ? "-" : $0 }))
            .trimmingCharacters(in: .whitespaces)
        while base.hasPrefix(".") { base.removeFirst() }
        if let dot = base.lastIndex(of: "."),
           UTType(filenameExtension: String(base[base.index(after: dot)...]))?.conforms(to: .movie) == true {
            base = String(base[..<dot])
        }
        base = String(base.prefix(maxExportBaseLength)).trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = fallbackExportBase }
        return pathExtension.isEmpty ? base : base + "." + pathExtension
    }

    static func shareDirectory(for url: URL) -> URL {
        url.deletingLastPathComponent()
            .appendingPathComponent(url.deletingPathExtension().lastPathComponent + "-share", isDirectory: true)
    }

    func shareFile(named name: String) throws -> URL {
        guard case .localFile(let fileURL) = backing else {
            throw WorkspaceFileImageLoader.LoadError.notAVideo
        }
        let directory = Self.shareDirectory(for: fileURL)
        let target = directory.appendingPathComponent(
            Self.exportFileName(for: name, pathExtension: fileURL.pathExtension),
            isDirectory: false
        )
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: target.path) { return target }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try fileManager.linkItem(at: fileURL, to: target)
        } catch {
            try fileManager.copyItem(at: fileURL, to: target)
        }
        return target
    }

    @concurrent
    func exportShareFile(named name: String) async throws -> URL {
        switch backing {
        case .localFile:
            return try shareFile(named: name)
        case .stream(let descriptor):
            let opened = try await descriptor.client.openStream(
                workspaceId: descriptor.workspaceId,
                source: descriptor.source,
                method: .get
            )
            let response = opened.response
            defer { response.cancel() }
            guard response.statusCode == Self.okStatus || response.statusCode == Self.partialContentStatus else {
                throw MediaStreamError.httpStatus(response.statusCode)
            }
            let mimeType = response.contentType ?? opened.ticket.mimeType
            let pathExtension = UTType(mimeType: mimeType)?.preferredFilenameExtension
                ?? URL(fileURLWithPath: descriptor.path).pathExtension.lowercased()
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("stream-share-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let target = directory.appendingPathComponent(
                Self.exportFileName(for: name, pathExtension: pathExtension.isEmpty ? "mp4" : pathExtension),
                isDirectory: false
            )
            var succeeded = false
            defer { if !succeeded { try? FileManager.default.removeItem(at: directory) } }
            try Data().write(to: target, options: .atomic)
            let handle = try FileHandle(forWritingTo: target)
            defer { try? handle.close() }
            var totalBytes = 0
            while let chunk = try await response.chunks.next() {
                try Task.checkCancellation()
                totalBytes += chunk.count
                guard totalBytes <= ImportedPhotoVideo.maxBytes else {
                    throw WorkspaceFileImageLoader.LoadError.fileTooLarge
                }
                try handle.write(contentsOf: chunk)
            }
            try handle.close()
            succeeded = true
            return target
        }
    }

    @concurrent
    func exportData() async throws -> Data {
        switch backing {
        case .localFile(let fileURL):
            return try Data(contentsOf: fileURL, options: .mappedIfSafe)
        case .stream(let descriptor):
            return try await descriptor.client.fetchBytes(
                workspaceId: descriptor.workspaceId,
                source: descriptor.source,
                limit: ImportedPhotoVideo.maxBytes
            ).data
        }
    }

    func makePlaybackAsset() async throws -> PlaybackAsset {
        switch backing {
        case .localFile(let fileURL):
            return PlaybackAsset(asset: AVURLAsset(url: fileURL), resourceLoader: nil)
        case .stream(let descriptor):
            let resolved = try await descriptor.client.resolveTicket(
                workspaceId: descriptor.workspaceId,
                source: descriptor.source
            )
            return try Self.makeStreamPlaybackAsset(
                descriptor: descriptor,
                ticket: resolved.ticket,
                endpoint: resolved.endpoint
            )
        }
    }

    static func == (lhs: WorkspaceVideo, rhs: WorkspaceVideo) -> Bool { lhs === rhs }

    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

nonisolated extension WorkspaceVideo {
    static func isVideo(path: String, mimeType: String? = nil) -> Bool {
        if mimeType?.lowercased().hasPrefix("video/") == true { return true }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        if typeScriptExtensions.contains(ext) { return false }
        return ext == "webm" || UTType(filenameExtension: ext)?.conforms(to: .movie) == true
    }

    private static let typeScriptExtensions: Set<String> = ["ts", "mts"]

    static func isWebM(path: String, mimeType: String? = nil) -> Bool {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        let mime = mimeType?.lowercased().split(separator: ";").first?.trimmingCharacters(in: .whitespaces)
        return ext == "webm" || mime == "video/webm"
    }

    static func temporaryURL(path: String, mimeType: String? = nil) throws -> URL {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        let mime = mimeType?.lowercased().split(separator: ";").first.map(String.init)
        guard !isWebM(path: path, mimeType: mimeType) else {
            throw WorkspaceFileImageLoader.LoadError.notAVideo
        }
        let suffix = mime.flatMap { UTType(mimeType: $0)?.preferredFilenameExtension } ?? ext
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("chat-video-\(UUID().uuidString)")
            .appendingPathExtension(suffix)
    }

    @concurrent
    static func prepare(data: Data, path: String, mimeType: String? = nil) async throws -> WorkspaceVideo {
        let url = try temporaryURL(path: path, mimeType: mimeType)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        return try await prepare(fileURL: url, byteCount: data.count)
    }

    @concurrent
    static func prepare(fileURL: URL, byteCount: Int) async throws -> WorkspaceVideo {
        var retained = false
        defer { if !retained { try? FileManager.default.removeItem(at: fileURL) } }
        try Task.checkCancellation()
        let poster = try await extractPoster(from: AVURLAsset(url: fileURL))
        let video = WorkspaceVideo(url: fileURL, poster: poster, byteCount: byteCount, backing: .localFile(fileURL))
        retained = true
        return video
    }

    @concurrent
    static func prepareStream(
        workspaceId: String,
        source: MediaTicketSource,
        path: String,
        client: MediaStreamClient,
        mimeType: String? = nil
    ) async throws -> WorkspaceVideo {
        guard !isWebM(path: path, mimeType: mimeType) else {
            throw WorkspaceFileImageLoader.LoadError.notAVideo
        }
        try Task.checkCancellation()
        let resolved = try await client.resolveTicket(workspaceId: workspaceId, source: source)
        guard !isWebM(path: path, mimeType: resolved.ticket.mimeType) else {
            throw WorkspaceFileImageLoader.LoadError.notAVideo
        }
        let descriptor = StreamDescriptor(
            workspaceId: workspaceId,
            source: source,
            path: path,
            mimeType: resolved.ticket.mimeType,
            client: client
        )
        let playback = try makeStreamPlaybackAsset(
            descriptor: descriptor,
            ticket: resolved.ticket,
            endpoint: resolved.endpoint
        )
        defer { playback.resourceLoader?.cancelAll() }
        do {
            let poster = try await extractPoster(from: playback.asset)
            return WorkspaceVideo(
                url: MediaStreamURLScheme.makeStreamURL(path: path, mimeType: resolved.ticket.mimeType),
                poster: poster,
                byteCount: Int(clamping: resolved.ticket.size),
                backing: .stream(descriptor)
            )
        } catch {
            if let loaderError = playback.resourceLoader?.lastError {
                throw loaderError
            }
            throw error
        }
    }

    static func makeStreamPlaybackAsset(
        descriptor: StreamDescriptor,
        ticket: MediaTicket,
        endpoint: MediaStreamEndpoint
    ) throws -> PlaybackAsset {
        if endpoint.supportsDirectAVURLAsset {
            guard let directURL = endpoint.url(forPath: ticket.path) else {
                throw MediaStreamError.invalidEndpoint
            }
            return PlaybackAsset(asset: AVURLAsset(url: directURL), resourceLoader: nil)
        }
        let streamURL = MediaStreamURLScheme.makeStreamURL(path: descriptor.path, mimeType: ticket.mimeType)
        let asset = AVURLAsset(url: streamURL)
        let delegate = MediaStreamResourceLoaderDelegate(
            workspaceId: descriptor.workspaceId,
            source: descriptor.source,
            path: descriptor.path,
            client: descriptor.client
        )
        asset.resourceLoader.setDelegate(delegate, queue: delegate.queue)
        objc_setAssociatedObject(
            asset,
            &ResourceLoaderAssociation.key,
            delegate,
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
        return PlaybackAsset(asset: asset, resourceLoader: delegate)
    }

    private static func extractPoster(from asset: AVURLAsset) async throws -> UIImage {
        try Task.checkCancellation()
        guard try await asset.load(.isPlayable) else {
            throw WorkspaceFileImageLoader.LoadError.notAVideo
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let posterSide = SquareImageThumbnail.transcriptSide * posterScale
        generator.maximumSize = CGSize(
            width: posterSide,
            height: posterSide
        )
        generator.requestedTimeToleranceBefore = posterTolerance
        generator.requestedTimeToleranceAfter = posterTolerance
        let duration = try await asset.load(.duration)
        let poster: CGImage
        do {
            poster = try await generator.image(at: duration > posterTime ? posterTime : .zero).image
        } catch {
            try Task.checkCancellation()
            generator.requestedTimeToleranceAfter = .positiveInfinity
            poster = try await generator.image(at: .zero).image
        }
        try Task.checkCancellation()
        return UIImage(cgImage: poster)
    }
}

nonisolated enum WorkspaceFileMedia: Sendable {
    case document(WorkspaceDocument)
    case image(UIImage)
    case pdf(WorkspacePDF)
    case text(WorkspaceTextFile)
    case video(WorkspaceVideo)

    var hasTemporaryFile: Bool {
        switch self {
        case .image: false
        case .video(let video): !video.isStreamed
        case .document, .pdf, .text: true
        }
    }
}

nonisolated final class WorkspaceFileMediaBox {
    let media: WorkspaceFileMedia

    init(_ media: WorkspaceFileMedia) { self.media = media }
}
