import Foundation

nonisolated actor MediaTicketCache {
    struct CacheKey: Hashable, Sendable {
        let backendKey: String
        let workspaceId: String
        let source: MediaTicketSource
    }

    static let defaultSafetyMargin: TimeInterval = 60
    static let maxEntries = 256

    private var entries: [CacheKey: MediaTicket] = [:]
    private var insertionOrder: [CacheKey] = []
    private let safetyMargin: TimeInterval
    private let maxCapacity: Int
    private let now: @Sendable () -> Date

    init(
        safetyMargin: TimeInterval = MediaTicketCache.defaultSafetyMargin,
        maxCapacity: Int = MediaTicketCache.maxEntries,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.safetyMargin = safetyMargin
        self.maxCapacity = maxCapacity
        self.now = now
    }

    func cachedTicket(for key: CacheKey) -> MediaTicket? {
        guard let ticket = entries[key] else { return nil }
        if now() < ticket.expiresAt.addingTimeInterval(-safetyMargin) {
            return ticket
        }
        remove(key)
        return nil
    }

    func store(_ ticket: MediaTicket, for key: CacheKey) {
        if entries[key] != nil {
            insertionOrder.removeAll { $0 == key }
        } else if entries.count >= maxCapacity, !insertionOrder.isEmpty {
            let oldest = insertionOrder.removeFirst()
            entries.removeValue(forKey: oldest)
        }
        entries[key] = ticket
        insertionOrder.append(key)
    }

    func invalidate(_ key: CacheKey) {
        remove(key)
    }

    func clear(backendKey: String? = nil) {
        guard let backendKey else {
            entries.removeAll()
            insertionOrder.removeAll()
            return
        }
        let matching = insertionOrder.filter { $0.backendKey == backendKey }
        for key in matching {
            entries.removeValue(forKey: key)
        }
        insertionOrder.removeAll { $0.backendKey == backendKey }
    }

    var count: Int { entries.count }

    private func remove(_ key: CacheKey) {
        entries.removeValue(forKey: key)
        insertionOrder.removeAll { $0 == key }
    }
}

nonisolated struct OpenedMediaStream: Sendable {
    let response: MediaStreamHTTPResponse
    let ticket: MediaTicket
    let endpoint: MediaStreamEndpoint
}

nonisolated final class MediaStreamClient: Sendable {
    private static let unauthorizedStatus = 401
    private static let forbiddenStatus = 403
    private static let notFoundStatus = 404
    private static let unsupportedMediaStatus = 415
    private static let notImplementedStatus = 501
    private static let okStatus = 200
    private static let partialContentStatus = 206

    let cache: MediaTicketCache
    let transport: any MediaStreamHTTPTransport
    private let readEndpoint: @Sendable () async -> MediaStreamEndpoint?
    private let mintTicketRPC: @Sendable (String, MediaTicketSource) async throws -> MediaTicket

    init(
        connection: any ConnectionManagerRouting,
        cache: MediaTicketCache = MediaTicketCache(),
        transport: any MediaStreamHTTPTransport = URLSessionMediaStreamTransport()
    ) {
        self.cache = cache
        self.transport = transport
        readEndpoint = {
            await Self.currentEndpoint(on: connection)
        }
        mintTicketRPC = { workspaceId, source in
            try await Self.mintTicket(on: connection, workspaceId: workspaceId, source: source)
        }
    }

    @MainActor
    private static func currentEndpoint(on connection: any ConnectionManagerRouting) -> MediaStreamEndpoint? {
        guard connection.capabilities.supportsMediaStream else { return nil }
        return connection.mediaStreamEndpoint
    }

    @MainActor
    private static func mintTicket(
        on connection: any ConnectionManagerRouting,
        workspaceId: String,
        source: MediaTicketSource
    ) async throws -> MediaTicket {
        let result = try await connection.request("media.mintTicket", params: [
            "workspaceId": workspaceId,
            "source": source.rpcParameters
        ])
        guard let ticket = MediaTicket(rpcResult: result) else {
            throw MediaStreamError.malformedTicket
        }
        return ticket
    }

    func currentEndpointIfSupported() async -> MediaStreamEndpoint? {
        await readEndpoint()
    }

    func resolveTicket(
        workspaceId: String,
        source: MediaTicketSource,
        forceRefresh: Bool = false
    ) async throws -> (ticket: MediaTicket, endpoint: MediaStreamEndpoint) {
        guard let endpoint = await readEndpoint() else {
            throw MediaStreamError.unsupported
        }
        let key = MediaTicketCache.CacheKey(
            backendKey: endpoint.backendKey,
            workspaceId: workspaceId,
            source: source
        )
        if !forceRefresh, let cached = await cache.cachedTicket(for: key) {
            return (cached, endpoint)
        }
        await cache.invalidate(key)
        let minted = try await mintTicketRPC(workspaceId, source)
        await cache.store(minted, for: key)
        return (minted, endpoint)
    }

    func openStream(
        workspaceId: String,
        source: MediaTicketSource,
        method: MediaStreamHTTPRequest.Method,
        range: String? = nil,
        ifRange: String? = nil,
        ifNoneMatch: String? = nil
    ) async throws -> OpenedMediaStream {
        let initial = try await resolveTicket(workspaceId: workspaceId, source: source, forceRefresh: false)
        guard let firstURL = initial.endpoint.url(forPath: initial.ticket.path) else {
            throw MediaStreamError.invalidEndpoint
        }
        let firstRequest = MediaStreamHTTPRequest(
            method: method,
            url: firstURL,
            range: range,
            ifRange: ifRange,
            ifNoneMatch: ifNoneMatch
        )
        let firstResponse = try await transport.open(firstRequest, endpoint: initial.endpoint)
        if !Self.shouldRefreshTicket(statusCode: firstResponse.statusCode) {
            return OpenedMediaStream(response: firstResponse, ticket: initial.ticket, endpoint: initial.endpoint)
        }
        firstResponse.cancel()
        let refreshed = try await resolveTicket(workspaceId: workspaceId, source: source, forceRefresh: true)
        guard let retryURL = refreshed.endpoint.url(forPath: refreshed.ticket.path) else {
            throw MediaStreamError.invalidEndpoint
        }
        let effectiveIfRange = ifRange == initial.ticket.etag ? refreshed.ticket.etag : ifRange
        let retryRequest = MediaStreamHTTPRequest(
            method: method,
            url: retryURL,
            range: range,
            ifRange: effectiveIfRange,
            ifNoneMatch: ifNoneMatch
        )
        let retryResponse = try await transport.open(retryRequest, endpoint: refreshed.endpoint)
        return OpenedMediaStream(response: retryResponse, ticket: refreshed.ticket, endpoint: refreshed.endpoint)
    }

    func fetchBytes(
        workspaceId: String,
        source: MediaTicketSource,
        limit: Int
    ) async throws -> (data: Data, mimeType: String?) {
        let opened = try await openStream(workspaceId: workspaceId, source: source, method: .get)
        let response = opened.response
        defer { response.cancel() }
        guard response.statusCode == Self.okStatus || response.statusCode == Self.partialContentStatus else {
            throw MediaStreamError.httpStatus(response.statusCode)
        }
        if opened.ticket.size > Int64(limit) {
            throw MediaStreamError.fileTooLarge
        }
        if let contentLength = response.contentLength, contentLength > Int64(limit) {
            throw MediaStreamError.fileTooLarge
        }
        var data = Data()
        if let contentLength = response.contentLength, contentLength > 0 {
            data.reserveCapacity(min(Int(contentLength), limit))
        }
        while let chunk = try await response.chunks.next() {
            try Task.checkCancellation()
            guard data.count <= limit - chunk.count else {
                throw MediaStreamError.fileTooLarge
            }
            data.append(chunk)
        }
        return (data, response.contentType ?? opened.ticket.mimeType)
    }

    func invalidateTicket(workspaceId: String, source: MediaTicketSource) async {
        guard let endpoint = await readEndpoint() else { return }
        let key = MediaTicketCache.CacheKey(
            backendKey: endpoint.backendKey,
            workspaceId: workspaceId,
            source: source
        )
        await cache.invalidate(key)
    }

    func invalidateBackend(_ backendKey: String? = nil) async {
        await cache.clear(backendKey: backendKey)
        await transport.invalidate(backendKey: backendKey)
    }

    static func shouldRefreshTicket(statusCode: Int) -> Bool {
        statusCode == unauthorizedStatus || statusCode == forbiddenStatus
    }

    static func shouldFallbackToRPC(_ error: any Error) -> Bool {
        if error is CancellationError { return false }
        if let mediaError = error as? MediaStreamError {
            switch mediaError {
            case .unsupported, .invalidEndpoint:
                return true
            case .httpStatus(let code):
                return code == notFoundStatus || code == notImplementedStatus || code == unsupportedMediaStatus
            case .certificateMismatch, .fileTooLarge, .malformedTicket, .resourceModified:
                return false
            }
        }
        let nsError = error as NSError
        if nsError.isMethodNotFound || nsError.isUnsupportedMediaType {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? any Error {
            return shouldFallbackToRPC(underlying)
        }
        return false
    }
}
