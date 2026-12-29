import AVFoundation
import Foundation
import os

nonisolated struct MediaDataRequestRange: Equatable, Sendable {
    let offset: Int64
    let length: Int
    let requestsAllDataToEnd: Bool
}

nonisolated protocol MediaLoadingRequestAdapting: AnyObject, Sendable {
    var hasContentInformationRequest: Bool { get }
    var dataRange: MediaDataRequestRange? { get }
    var isCancelled: Bool { get }

    func fillContentInformation(contentType: String, contentLength: Int64, isByteRangeAccessSupported: Bool)
    func respond(with data: Data)
    func finishLoading()
    func finishLoading(with error: any Error)
}

nonisolated private final class AVLoadingRequestAdapter: MediaLoadingRequestAdapting, @unchecked Sendable {
    let hasContentInformationRequest: Bool
    let dataRange: MediaDataRequestRange?
    private let request: AVAssetResourceLoadingRequest
    private let queue: DispatchQueue

    init(request: AVAssetResourceLoadingRequest, queue: DispatchQueue) {
        self.request = request
        self.queue = queue
        hasContentInformationRequest = request.contentInformationRequest != nil
        if let dataRequest = request.dataRequest {
            dataRange = MediaDataRequestRange(
                offset: dataRequest.currentOffset,
                length: dataRequest.requestedLength,
                requestsAllDataToEnd: dataRequest.requestsAllDataToEndOfResource
            )
        } else {
            dataRange = nil
        }
    }

    var isCancelled: Bool {
        queue.sync { request.isCancelled }
    }

    func fillContentInformation(contentType: String, contentLength: Int64, isByteRangeAccessSupported: Bool) {
        queue.sync {
            guard !request.isCancelled, !request.isFinished,
                  let info = request.contentInformationRequest else { return }
            info.contentType = contentType
            info.contentLength = contentLength
            info.isByteRangeAccessSupported = isByteRangeAccessSupported
        }
    }

    func respond(with data: Data) {
        guard !data.isEmpty else { return }
        queue.sync {
            guard !request.isCancelled, !request.isFinished else { return }
            request.dataRequest?.respond(with: data)
        }
    }

    func finishLoading() {
        queue.sync {
            guard !request.isCancelled, !request.isFinished else { return }
            request.finishLoading()
        }
    }

    func finishLoading(with error: any Error) {
        queue.sync {
            guard !request.isCancelled, !request.isFinished else { return }
            request.finishLoading(with: error)
        }
    }
}

nonisolated final class MediaStreamResourceLoaderDelegate: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private static let okStatus = 200
    private static let partialContentStatus = 206

    let workspaceId: String
    let source: MediaTicketSource
    let path: String
    let client: MediaStreamClient
    let queue: DispatchQueue
    private let activeTasks = OSAllocatedUnfairLock(initialState: [ObjectIdentifier: Task<Void, Never>]())
    private let recordedError = OSAllocatedUnfairLock<(any Error)?>(initialState: nil)
    private let pinnedETag = OSAllocatedUnfairLock<String?>(initialState: nil)

    var lastError: (any Error)? {
        recordedError.withLock { $0 }
    }

    init(
        workspaceId: String,
        source: MediaTicketSource,
        path: String,
        client: MediaStreamClient,
        queue: DispatchQueue = DispatchQueue(label: "com.cloudlands.intent.media-stream-resource-loader")
    ) {
        self.workspaceId = workspaceId
        self.source = source
        self.path = path
        self.client = client
        self.queue = queue
    }

    deinit {
        cancelAll()
    }

    func resourceLoader(
        _: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        let key = ObjectIdentifier(loadingRequest)
        let adapter = AVLoadingRequestAdapter(request: loadingRequest, queue: queue)
        let task = Task { [weak self] in
            guard let self else { return }
            await serve(adapter)
            removeTask(for: key)
        }
        activeTasks.withLock { $0[key] = task }
        return true
    }

    func resourceLoader(
        _: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        let key = ObjectIdentifier(loadingRequest)
        let task = activeTasks.withLock { $0.removeValue(forKey: key) }
        task?.cancel()
    }

    func cancelAll() {
        let tasks = activeTasks.withLock { current -> [Task<Void, Never>] in
            let all = Array(current.values)
            current.removeAll()
            return all
        }
        for task in tasks { task.cancel() }
    }

    static func rangeHeader(for range: MediaDataRequestRange) -> String? {
        guard range.offset >= 0 else { return nil }
        if range.requestsAllDataToEnd {
            return "bytes=\(range.offset)-"
        }
        guard range.length > 0 else { return nil }
        let end = range.offset + Int64(range.length) - 1
        return "bytes=\(range.offset)-\(end)"
    }

    func serve(_ adapter: any MediaLoadingRequestAdapting) async {
        do {
            try Task.checkCancellation()
            guard !adapter.isCancelled else { return }
            if let dataRange = adapter.dataRange, let rangeValue = Self.rangeHeader(for: dataRange) {
                try await serveDataRange(adapter, dataRange: dataRange, rangeHeader: rangeValue)
            } else if adapter.hasContentInformationRequest {
                try await serveContentInfoHead(adapter)
            } else {
                adapter.finishLoading()
            }
        } catch is CancellationError {
            return
        } catch {
            recordedError.withLock { $0 = error }
            guard !adapter.isCancelled else { return }
            adapter.finishLoading(with: error)
        }
    }

    private func serveContentInfoHead(_ adapter: any MediaLoadingRequestAdapting) async throws {
        let opened = try await client.openStream(workspaceId: workspaceId, source: source, method: .head)
        let response = opened.response
        defer { response.cancel() }
        guard response.statusCode == Self.okStatus else {
            throw MediaStreamError.httpStatus(response.statusCode)
        }
        let mimeType = response.contentType ?? opened.ticket.mimeType
        let contentLength = response.contentLength ?? opened.ticket.size
        let responseETag = response.etag ?? opened.ticket.etag
        if let pinned = pinnedETag.withLock({ $0 }), responseETag != pinned {
            await client.invalidateTicket(workspaceId: workspaceId, source: source)
            throw MediaStreamError.resourceModified
        }
        pinETagIfUnset(responseETag)
        adapter.fillContentInformation(
            contentType: MediaStreamURLScheme.uniformTypeIdentifier(forMimeType: mimeType, path: path),
            contentLength: contentLength,
            isByteRangeAccessSupported: response.supportsByteRanges
        )
        adapter.finishLoading()
    }

    private func serveDataRange(
        _ adapter: any MediaLoadingRequestAdapting,
        dataRange: MediaDataRequestRange,
        rangeHeader: String
    ) async throws {
        let expectedETag: String
        if let pinned = pinnedETag.withLock({ $0 }) {
            expectedETag = pinned
        } else {
            let initial = try await client.resolveTicket(workspaceId: workspaceId, source: source)
            expectedETag = initial.ticket.etag
        }
        let opened = try await client.openStream(
            workspaceId: workspaceId,
            source: source,
            method: .get,
            range: rangeHeader,
            ifRange: expectedETag
        )
        let response = opened.response
        defer { response.cancel() }
        switch response.statusCode {
        case Self.partialContentStatus:
            try await servePartialResponse(
                opened,
                to: adapter,
                dataRange: dataRange,
                expectedETag: expectedETag
            )
        case Self.okStatus:
            try await serveFullResponse(
                opened,
                to: adapter,
                dataRange: dataRange,
                expectedETag: expectedETag
            )
        default:
            throw MediaStreamError.httpStatus(response.statusCode)
        }
    }

    private func servePartialResponse(
        _ opened: OpenedMediaStream,
        to adapter: any MediaLoadingRequestAdapting,
        dataRange: MediaDataRequestRange,
        expectedETag: String
    ) async throws {
        let response = opened.response
        if let responseETag = response.etag,
           let pinned = pinnedETag.withLock({ $0 }),
           responseETag != pinned {
            await client.invalidateTicket(workspaceId: workspaceId, source: source)
            throw MediaStreamError.resourceModified
        }
        let parsedRange = ContentRangeHeader.parse(response.contentRange)
        if let parsedRange, parsedRange.start != dataRange.offset {
            throw MediaStreamError.resourceModified
        }
        pinETagIfUnset(response.etag ?? expectedETag)
        let totalLength = parsedRange?.total ?? opened.ticket.size
        if adapter.hasContentInformationRequest {
            adapter.fillContentInformation(
                contentType: MediaStreamURLScheme.uniformTypeIdentifier(
                    forMimeType: response.contentType ?? opened.ticket.mimeType,
                    path: path
                ),
                contentLength: totalLength,
                isByteRangeAccessSupported: true
            )
        }
        try await forwardChunks(from: response, to: adapter, maxBytes: dataRange.requestsAllDataToEnd ? nil : dataRange.length)
        adapter.finishLoading()
    }

    private func serveFullResponse(
        _ opened: OpenedMediaStream,
        to adapter: any MediaLoadingRequestAdapting,
        dataRange: MediaDataRequestRange,
        expectedETag: String
    ) async throws {
        let response = opened.response
        if let responseETag = response.etag {
            if let pinned = pinnedETag.withLock({ $0 }), responseETag != pinned {
                await client.invalidateTicket(workspaceId: workspaceId, source: source)
                throw MediaStreamError.resourceModified
            }
            if responseETag != expectedETag {
                await client.invalidateTicket(workspaceId: workspaceId, source: source)
            }
        }
        guard dataRange.offset == 0 else {
            throw MediaStreamError.resourceModified
        }
        pinETagIfUnset(response.etag ?? opened.ticket.etag)
        let totalLength = response.contentLength ?? opened.ticket.size
        if adapter.hasContentInformationRequest {
            adapter.fillContentInformation(
                contentType: MediaStreamURLScheme.uniformTypeIdentifier(
                    forMimeType: response.contentType ?? opened.ticket.mimeType,
                    path: path
                ),
                contentLength: totalLength,
                isByteRangeAccessSupported: response.supportsByteRanges
            )
        }
        try await forwardChunks(from: response, to: adapter, maxBytes: dataRange.requestsAllDataToEnd ? nil : dataRange.length)
        adapter.finishLoading()
    }

    private func pinETagIfUnset(_ etag: String) {
        pinnedETag.withLock { current in
            if current == nil { current = etag }
        }
    }

    private func forwardChunks(
        from response: MediaStreamHTTPResponse,
        to adapter: any MediaLoadingRequestAdapting,
        maxBytes: Int?
    ) async throws {
        var remaining = maxBytes
        while let chunk = try await response.chunks.next() {
            try Task.checkCancellation()
            guard !adapter.isCancelled else { return }
            if let budget = remaining {
                if budget <= 0 { return }
                let slice = chunk.count > budget ? chunk.prefix(budget) : chunk
                adapter.respond(with: Data(slice))
                remaining = budget - slice.count
                if remaining == 0 { return }
            } else {
                adapter.respond(with: chunk)
            }
        }
    }

    private func removeTask(for key: ObjectIdentifier) {
        _ = activeTasks.withLock { $0.removeValue(forKey: key) }
    }
}
