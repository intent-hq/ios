import Foundation
import UIKit

@MainActor
final class RemoteImageLoader {
    static let shared = RemoteImageLoader()

    enum LoadError: Error, Equatable {
        case badStatus(Int)
        case fileTooLarge
        case notAnImage
        case previouslyFailed
    }

    typealias DataFetcher = @Sendable (URL) async throws -> (Data, URLResponse)

    nonisolated static let maxFileBytes = WorkspaceFileImageLoader.maxFileBytes

    // swiftlint:disable:next legacy_objc_type
    private let cache = NSCache<NSString, UIImage>()
    private(set) var failedKeys: Set<String> = []
    private var inFlight: [String: Task<UIImage, Error>] = [:]
    private let fetchData: DataFetcher
    nonisolated private static let successfulHTTPStatusCodes: ClosedRange<Int> = 200...299

    init(
        fetchData: @escaping DataFetcher = { url in
            try await RemoteImageLoader.streamCappedBytes(from: url)
        }
    ) {
        self.fetchData = fetchData
        cache.totalCostLimit = WorkspaceFileImageLoader.cacheTotalCostLimit
    }

    func image(for url: URL) async throws -> UIImage {
        try await cachedImage(key: url.absoluteString) { [fetchData] in
            try await Self.fetchAndDecode(fetchData: fetchData, url: url)
        }
    }

    func mediaImage(
        workspaceId: String,
        source: MediaTicketSource,
        mediaClient: MediaStreamClient,
        fallback: @escaping @Sendable () async throws -> Data
    ) async throws -> UIImage {
        try await cachedImage(key: Self.mediaKey(workspaceId: workspaceId, source: source)) {
            try await Self.fetchAndDecodeMedia(
                workspaceId: workspaceId,
                source: source,
                mediaClient: mediaClient,
                fallback: fallback
            )
        }
    }

    func forgetMediaFailure(workspaceId: String, source: MediaTicketSource) {
        failedKeys.remove(Self.mediaKey(workspaceId: workspaceId, source: source))
    }

    private static func mediaKey(workspaceId: String, source: MediaTicketSource) -> String {
        switch source {
        case .asset(let assetId):
            "media-asset\u{0}\(workspaceId)\u{0}\(assetId)"
        case let .file(path, gitRootId):
            "media-file\u{0}\(workspaceId)\u{0}\(path)\u{0}\(gitRootId ?? "")"
        }
    }

    private func cachedImage(
        key: String,
        load: @escaping @Sendable () async throws -> UIImage
    ) async throws -> UIImage {
        // swiftlint:disable:next legacy_objc_type
        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }
        if failedKeys.contains(key) {
            throw LoadError.previouslyFailed
        }
        if let task = inFlight[key] {
            return try await task.value
        }
        let task = Task<UIImage, Error> { [cache] in
            let image = try await load()
            cache.setObject(
                image,
                // swiftlint:disable:next legacy_objc_type
                forKey: key as NSString,
                cost: WorkspaceFileImageLoader.decodedCost(of: image)
            )
            return image
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        do {
            return try await task.value
        } catch {
            if Self.shouldNegativelyCache(error), !DiagnosticErrorOwnership.isConnectionLoss(error) {
                failedKeys.insert(key)
            }
            throw error
        }
    }

    nonisolated static func shouldNegativelyCache(_ error: any Error) -> Bool {
        if error is CancellationError { return false }
        if let urlError = error as? URLError, urlError.isTransientConnectivityError {
            return false
        }
        return true
    }

    @concurrent
    nonisolated private static func fetchAndDecodeMedia(
        workspaceId: String,
        source: MediaTicketSource,
        mediaClient: MediaStreamClient,
        fallback: @Sendable () async throws -> Data
    ) async throws -> UIImage {
        let data: Data
        do {
            data = try await mediaClient.fetchBytes(
                workspaceId: workspaceId,
                source: source,
                limit: maxFileBytes
            ).data
        } catch MediaStreamError.fileTooLarge {
            throw LoadError.fileTooLarge
        } catch MediaStreamError.httpStatus(let code) where !MediaStreamClient.shouldFallbackToRPC(MediaStreamError.httpStatus(code)) {
            throw LoadError.badStatus(code)
        } catch {
            guard MediaStreamClient.shouldFallbackToRPC(error) else { throw error }
            data = try await fallback()
        }
        guard data.count <= maxFileBytes else { throw LoadError.fileTooLarge }
        guard let image = WorkspaceFileImageLoader.decodeImage(data) else {
            throw LoadError.notAnImage
        }
        return image
    }

    @concurrent
    nonisolated private static func fetchAndDecode(
        fetchData: DataFetcher,
        url: URL
    ) async throws -> UIImage {
        let (data, response) = try await fetchData(url)
        if let http = response as? HTTPURLResponse,
           !Self.successfulHTTPStatusCodes.contains(http.statusCode) {
            throw LoadError.badStatus(http.statusCode)
        }
        guard data.count <= maxFileBytes else { throw LoadError.fileTooLarge }
        guard let image = WorkspaceFileImageLoader.decodeImage(data) else {
            throw LoadError.notAnImage
        }
        return image
    }

    @concurrent
    nonisolated static func streamCappedBytes(
        from url: URL,
        using session: URLSession = .shared,
        limit: Int = maxFileBytes
    ) async throws -> (Data, URLResponse) {
        let (bytes, response) = try await session.bytes(from: url)
        guard response.expectedContentLength <= Int64(limit) else {
            throw LoadError.fileTooLarge
        }
        var data = Data()
        data.reserveCapacity(min(Int(max(response.expectedContentLength, 0)), limit))
        for try await byte in bytes {
            guard data.count < limit else { throw LoadError.fileTooLarge }
            data.append(byte)
        }
        return (data, response)
    }
}

extension URLError {
    nonisolated var isTransientConnectivityError: Bool {
        switch code {
        case .cancelled,
             .timedOut,
             .cannotFindHost,
             .cannotConnectToHost,
             .networkConnectionLost,
             .dnsLookupFailed,
             .notConnectedToInternet,
             .internationalRoamingOff,
             .callIsActive,
             .dataNotAllowed:
            return true
        default:
            return false
        }
    }
}
