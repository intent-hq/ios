import AVFoundation
import Foundation
import UniformTypeIdentifiers

nonisolated enum MediaTicketSource: Hashable, Sendable {
    case asset(assetId: String)
    case file(path: String, gitRootId: String? = nil)

    var rpcParameters: [String: Any] {
        switch self {
        case .asset(let assetId):
            return ["kind": "asset", "assetId": assetId]
        case let .file(path, gitRootId):
            var payload: [String: Any] = ["kind": "file", "path": path]
            if let gitRootId, !gitRootId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                payload["gitRootId"] = gitRootId
            }
            return payload
        }
    }
}

nonisolated struct MediaTicket: Equatable, Sendable {
    private static let mediaPathPrefix = "/media/"
    private static let isoWithFractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let isoWithoutFractional = Date.ISO8601FormatStyle(includingFractionalSeconds: false)

    let ticket: String
    let path: String
    let expiresAt: Date
    let mimeType: String
    let size: Int64
    let etag: String

    init(
        ticket: String,
        path: String,
        expiresAt: Date,
        mimeType: String,
        size: Int64,
        etag: String
    ) {
        self.ticket = ticket
        self.path = path
        self.expiresAt = expiresAt
        self.mimeType = mimeType
        self.size = size
        self.etag = etag
    }

    init?(rpcResult: Any) {
        guard let dict = rpcResult as? [String: Any],
              let ticket = dict["ticket"] as? String, !ticket.isEmpty,
              let path = dict["path"] as? String, Self.isValidMediaPath(path),
              let expiresRaw = dict["expiresAt"] as? String,
              let expiresAt = Self.parseISO8601Date(expiresRaw),
              let mimeType = dict["mimeType"] as? String, !mimeType.isEmpty,
              let sizeNumber = ConnectionPrincipal.number(dict["size"]),
              sizeNumber.isFinite, sizeNumber >= 0, sizeNumber <= ConnectionPrincipal.maximumClock,
              sizeNumber.rounded(.down) == sizeNumber,
              let etag = dict["etag"] as? String, !etag.isEmpty
        else { return nil }
        self.ticket = ticket
        self.path = path
        self.expiresAt = expiresAt
        self.mimeType = mimeType
        self.size = Int64(sizeNumber)
        self.etag = etag
    }

    static func isValidMediaPath(_ path: String) -> Bool {
        guard path.hasPrefix(mediaPathPrefix), path.count > mediaPathPrefix.count else { return false }
        let remainder = path.dropFirst(mediaPathPrefix.count)
        return !remainder.contains("/") && !remainder.contains("?") && !remainder.contains("#")
    }

    static func parseISO8601Date(_ raw: String) -> Date? {
        if let parsed = try? isoWithFractional.parse(raw) { return parsed }
        return try? isoWithoutFractional.parse(raw)
    }
}

nonisolated struct MediaStreamEndpoint: Equatable, Hashable, Sendable {
    enum TLSMode: Equatable, Hashable, Sendable {
        case caVerified
        #if DEBUG
        case insecureLoopback
        #endif
        case pinned(fingerprint: String)
    }

    private static let cloudHostSuffix = ".cloud.intentapp.dev"
    private static let defaultHTTPSPort = 443

    let backendKey: String
    let sessionScope: String
    let host: String
    let port: Int
    let tls: TLSMode

    init(
        backendKey: String,
        host: String,
        port: Int,
        tls: TLSMode,
        sessionScope: String? = nil
    ) {
        self.backendKey = backendKey
        self.sessionScope = sessionScope ?? backendKey
        self.host = host
        self.port = port
        self.tls = tls
    }

    var supportsDirectAVURLAsset: Bool {
        tls == .caVerified
    }

    var scheme: String {
        switch tls {
        case .caVerified, .pinned:
            "https"
        #if DEBUG
        case .insecureLoopback:
            "http"
        #endif
        }
    }

    func url(forPath path: String) -> URL? {
        guard MediaTicket.isValidMediaPath(path),
              (1...Int(UInt16.max)).contains(port), !host.isEmpty,
              host.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\?#@")
                .union(.whitespacesAndNewlines)) == nil
        else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        if !(tls == .caVerified && port == Self.defaultHTTPSPort) {
            components.port = port
        }
        components.path = path
        return components.url
    }

    static func isCloudHost(_ host: String) -> Bool {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.hasSuffix(cloudHostSuffix) && normalized.count > cloudHostSuffix.count
    }

    struct ResolutionContext: Sendable {
        let host: String?
        let port: Int?
        let certFingerprint: String?
        let tunnelLocalPort: Int?
        let tcAddress: String?
        let generation: Int
        let sessionScope: String

        init(
            host: String?,
            port: Int?,
            certFingerprint: String?,
            tunnelLocalPort: Int?,
            tcAddress: String?,
            generation: Int,
            sessionScope: String = "default"
        ) {
            self.host = host
            self.port = port
            self.certFingerprint = certFingerprint
            self.tunnelLocalPort = tunnelLocalPort
            self.tcAddress = tcAddress
            self.generation = generation
            self.sessionScope = sessionScope
        }
    }

    static func resolve(_ context: ResolutionContext) -> Self? {
        guard let port = context.port, (1...Int(UInt16.max)).contains(port) else { return nil }
        let pinned = WebSocketConnection.trustedPin(context.certFingerprint)
        if let tunnelLocalPort = context.tunnelLocalPort, (1...Int(UInt16.max)).contains(tunnelLocalPort) {
            let key = "gen:\(context.generation)|tunnel:\(context.tcAddress ?? context.host ?? ""):\(port)|fp:\(pinned ?? "")"
            if let pinned {
                return Self(
                    backendKey: key,
                    host: "127.0.0.1",
                    port: tunnelLocalPort,
                    tls: .pinned(fingerprint: pinned),
                    sessionScope: context.sessionScope
                )
            }
            #if DEBUG
            if WebSocketConnection.plaintextLoopbackOverrideActive {
                return Self(
                    backendKey: key,
                    host: "127.0.0.1",
                    port: tunnelLocalPort,
                    tls: .insecureLoopback,
                    sessionScope: context.sessionScope
                )
            }
            #endif
            return nil
        }
        guard let host = context.host, !host.isEmpty else { return nil }
        let key = "gen:\(context.generation)|direct:\(host):\(port)|fp:\(pinned ?? "")"
        if let pinned {
            return Self(
                backendKey: key,
                host: host,
                port: port,
                tls: .pinned(fingerprint: pinned),
                sessionScope: context.sessionScope
            )
        }
        if isCloudHost(host) {
            return Self(
                backendKey: key,
                host: host,
                port: port,
                tls: .caVerified,
                sessionScope: context.sessionScope
            )
        }
        #if DEBUG
        if WebSocketConnection.plaintextLoopbackOverrideActive, WebSocketConnection.isLoopbackHost(host) {
            return Self(
                backendKey: key,
                host: host,
                port: port,
                tls: .insecureLoopback,
                sessionScope: context.sessionScope
            )
        }
        #endif
        return nil
    }
}

nonisolated enum MediaStreamError: Error, Equatable, Sendable {
    case certificateMismatch(host: String, fingerprint: String)
    case fileTooLarge
    case httpStatus(Int)
    case invalidEndpoint
    case malformedTicket
    case resourceModified
    case unsupported
}

nonisolated struct ContentRangeHeader: Equatable, Sendable {
    private static let bytesPrefix = "bytes "

    let start: Int64
    let end: Int64
    let total: Int64?

    static func parse(_ raw: String?) -> Self? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix(bytesPrefix) else { return nil }
        let body = trimmed.dropFirst(bytesPrefix.count)
        let parts = body.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let bounds = parts[0].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard bounds.count == 2,
              let start = Int64(bounds[0]), let end = Int64(bounds[1]),
              start >= 0, end >= start
        else { return nil }
        let totalPart = parts[1]
        let total: Int64?
        if totalPart == "*" {
            total = nil
        } else {
            guard let parsedTotal = Int64(totalPart), parsedTotal > end else { return nil }
            total = parsedTotal
        }
        return Self(start: start, end: end, total: total)
    }
}

nonisolated enum MediaStreamURLScheme {
    static let scheme = "intent-media"
    private static let streamHost = "stream"

    static func makeStreamURL(path: String, mimeType: String?, id: UUID = UUID()) -> URL {
        let preferredExtension = mimeType
            .flatMap { $0.split(separator: ";").first.map { String($0).trimmingCharacters(in: .whitespaces) } }
            .flatMap { UTType(mimeType: $0)?.preferredFilenameExtension }
        let pathExtension = URL(fileURLWithPath: path).pathExtension.lowercased()
        let resolvedExtension = preferredExtension ?? (pathExtension.isEmpty ? "mp4" : pathExtension)
        var components = URLComponents()
        components.scheme = scheme
        components.host = streamHost
        components.path = "/\(id.uuidString).\(resolvedExtension)"
        if let url = components.url {
            return url
        }
        return URL(fileURLWithPath: "/\(id.uuidString).\(resolvedExtension)")
    }

    static func uniformTypeIdentifier(forMimeType mimeType: String?, path: String) -> String {
        if let normalized = mimeType?.split(separator: ";").first.map({ String($0).trimmingCharacters(in: .whitespaces) }),
           let type = UTType(mimeType: normalized) {
            return type.identifier
        }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        if !ext.isEmpty, let type = UTType(filenameExtension: ext) {
            return type.identifier
        }
        return AVFileType.mp4.rawValue
    }
}
