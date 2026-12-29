import AVFoundation
import Foundation
@testable import Intent
import os
import Security
import Testing
import UIKit

@MainActor
struct MediaStreamTests {
    nonisolated private static let samplePin =
        "fb:3b:01:08:d8:20:77:6e:34:31:21:25:24:64:3e:95:91:bf:b4:4a:3d:80:cf:77:e5:a8:46:a0:48:90:eb:aa"
    nonisolated private static let wrongPin =
        "aa:bb:cc:dd:ee:ff:00:11:22:33:44:55:66:77:88:99:aa:bb:cc:dd:ee:ff:00:11:22:33:44:55:66:77:88:99"
    nonisolated private static let fixtureCertDERBase64 = """
    MIIBrTCCAVOgAwIBAgIUR7S/oedy6Qg4laIDRfAbIuYBqn8wCgYIKoZIzj0EAwIw\
    LDEqMCgGA1UEAwwhQ2VydEZpbmdlcnByaW50UHJvYmUgVGVzdCBGaXh0dXJlMB4X\
    DTI2MDgyOTEwMTEyMloXDTM2MDgyNjEwMTEyMlowLDEqMCgGA1UEAwwhQ2VydEZp\
    bmdlcnByaW50UHJvYmUgVGVzdCBGaXh0dXJlMFkwEwYHKoZIzj0CAQYIKoZIzj0D\
    AQcDQgAEVkKimPx0hA3zbzxwyqiGHf0H49UX0KjPyUXVA+vr7f7mAxj2e95Ag40q\
    EfjVSlQ86fh6AKRVirbc8sBcc27OH6NTMFEwHQYDVR0OBBYEFKOd1uZkcxPWviCp\
    MGasqz4joZjIMB8GA1UdIwQYMBaAFKOd1uZkcxPWviCpMGasqz4joZjIMA8GA1Ud\
    EwEB/wQFMAMBAf8wCgYIKoZIzj0EAwIDSAAwRQIhAO+/RKPbc1iCKK/jXutrkiI3\
    slELtPaJNU4NbTHFHa2nAiAdM9J2cpWId3aYi3to72sTXOinhpR8SsRaqppIuuWw\
    0A==
    """
    private static let mediaCapabilities = ConnectionCapabilities(hello: [
        "server": ["protocolVersion": ProtocolFixtures.currentProtocolVersion, "capabilities": ["mediaStream": 1]]
    ])
    nonisolated private static let pinnedEndpoint = MediaStreamEndpoint(
        backendKey: "backend-lan",
        host: "192.168.1.42",
        port: 5181,
        tls: .pinned(fingerprint: samplePin)
    )
    nonisolated private static let cloudEndpoint = MediaStreamEndpoint(
        backendKey: "backend-cloud",
        host: "demo.cloud.intentapp.dev",
        port: 443,
        tls: .caVerified
    )
    nonisolated private static let okStatus = 200
    nonisolated private static let partialStatus = 206
    nonisolated private static let unauthorizedStatus = 401
    nonisolated private static let forbiddenStatus = 403
    nonisolated private static let notFoundStatus = 404
    nonisolated private static let unsupportedMediaStatus = 415
    nonisolated private static let notImplementedStatus = 501
    nonisolated private static let defaultPort = 5181
    nonisolated private static let httpsPort = 443
    nonisolated private static let tunnelPort = 41_234
    nonisolated private static let ticketTTLSeconds: TimeInterval = 900
    nonisolated private static let methodNotFoundCode = -32_601
    nonisolated private static let invalidParamsCode = -32_602

    // MARK: - Capability Gating

    @Test func capabilityRequiresExactMediaStreamVersionOne() {
        func capabilities(_ value: Any?) -> ConnectionCapabilities {
            var advertised: [String: Any] = [:]
            if let value { advertised["mediaStream"] = value }
            return ConnectionCapabilities(hello: [
                "server": ["protocolVersion": ProtocolFixtures.currentProtocolVersion, "capabilities": advertised]
            ])
        }
        #expect(capabilities(1).supportsMediaStream)
        #expect(!capabilities(nil).supportsMediaStream)
        #expect(!capabilities(0).supportsMediaStream)
        #expect(!capabilities(2).supportsMediaStream)
        #expect(!capabilities(true).supportsMediaStream)
        #expect(!capabilities(false).supportsMediaStream)
        #expect(!capabilities("1").supportsMediaStream)
        #expect(!capabilities(1.5).supportsMediaStream)
        #expect(!capabilities(NSNull()).supportsMediaStream)
        #expect(!ConnectionCapabilities.unknown.supportsMediaStream)
    }

    @Test func admissionResetsMediaStreamCapabilityOnDisconnect() {
        let manager = ConnectionManager(persistence: .ephemeral())
        defer { manager.disconnect() }
        let handshake = ConnectionHandshake(principal: .demoOwner, capabilities: Self.mediaCapabilities)
        manager.finishIdentityAdmission(handshake, token: "tok", fingerprint: Self.samplePin)
        #expect(manager.capabilities.supportsMediaStream)
        manager.disconnect()
        #expect(!manager.capabilities.supportsMediaStream)
    }

    // MARK: - Ticket Parsing, Caching & Refresh

    @Test func ticketParsesRFC3339AndRejectsInvalidPaths() {
        let validFractional = MediaTicket(rpcResult: [
            "ticket": "abc123",
            "path": "/media/abc123",
            "expiresAt": "2030-01-02T03:04:05.123456Z",
            "mimeType": "video/mp4",
            "size": 1024,
            "etag": "\"v1\""
        ])
        #expect(validFractional != nil)
        #expect(validFractional?.size == 1024)

        let validWholeSeconds = MediaTicket(rpcResult: [
            "ticket": "xyz789",
            "path": "/media/xyz789",
            "expiresAt": "2030-01-02T03:04:05Z",
            "mimeType": "image/png",
            "size": 0,
            "etag": "\"v2\""
        ])
        #expect(validWholeSeconds != nil)

        for badPath in ["/ws", "/media/", "/media/a/b", "/media/a?x=1", "/media/a#frag", "media/abc"] {
            #expect(MediaTicket(rpcResult: [
                "ticket": "abc",
                "path": badPath,
                "expiresAt": "2030-01-02T03:04:05Z",
                "mimeType": "image/png",
                "size": 10,
                "etag": "\"v1\""
            ]) == nil)
        }
        #expect(MediaTicket(rpcResult: [
            "ticket": "abc",
            "path": "/media/abc",
            "expiresAt": "2030-01-02T03:04:05Z",
            "mimeType": "image/png",
            "size": true,
            "etag": "\"v1\""
        ]) == nil)
    }

    @Test func ticketCacheReusesEvictsAndRefreshesBeforeExpiry() async {
        let clock = MutableClock(Date(timeIntervalSince1970: 1_700_000_000))
        let cache = MediaTicketCache(safetyMargin: 60, maxCapacity: 2) { clock.current }
        let expires = clock.current.addingTimeInterval(Self.ticketTTLSeconds)
        let first = MediaTicket(ticket: "t1", path: "/media/t1", expiresAt: expires, mimeType: "image/png", size: 10, etag: "\"e1\"")
        let second = MediaTicket(ticket: "t2", path: "/media/t2", expiresAt: expires, mimeType: "image/png", size: 10, etag: "\"e2\"")
        let third = MediaTicket(ticket: "t3", path: "/media/t3", expiresAt: expires, mimeType: "image/png", size: 10, etag: "\"e3\"")

        let key1 = MediaTicketCache.CacheKey(backendKey: "b1", workspaceId: "ws", source: .file(path: "a.png"))
        let key2 = MediaTicketCache.CacheKey(backendKey: "b1", workspaceId: "ws", source: .file(path: "b.png"))
        let key3 = MediaTicketCache.CacheKey(backendKey: "b2", workspaceId: "ws", source: .asset(assetId: "c.png"))

        await cache.store(first, for: key1)
        await cache.store(second, for: key2)
        #expect(await cache.cachedTicket(for: key1) == first)
        await cache.store(third, for: key3)
        #expect(await cache.cachedTicket(for: key1) == nil)
        #expect(await cache.cachedTicket(for: key2) == second)
        #expect(await cache.cachedTicket(for: key3) == third)

        clock.advance(by: Self.ticketTTLSeconds - 59)
        #expect(await cache.cachedTicket(for: key2) == nil)
    }

    @Test(arguments: [401, 403])
    func openStreamRefreshesTicketOnceOnUnauthorizedOrForbidden(_ failureStatus: Int) async throws {
        let fake = Self.makeStreamingConnection()
        let expires = Date().addingTimeInterval(Self.ticketTTLSeconds)
        fake.responseQueueMap["media.mintTicket"] = [
            Self.ticketDict("stale", expiresAt: expires, mimeType: "video/mp4", size: 4, etag: "\"e1\""),
            Self.ticketDict("fresh", expiresAt: expires, mimeType: "video/mp4", size: 4, etag: "\"e2\"")
        ]
        let payload = Data([1, 2, 3, 4])
        let transport = MockMediaStreamTransport { request, _ in
            if request.url.path == "/media/stale" {
                return MediaStreamHTTPResponse(statusCode: failureStatus)
            }
            return MediaStreamHTTPResponse(
                statusCode: Self.partialStatus,
                contentType: "video/mp4",
                contentLength: Int64(payload.count),
                contentRange: "bytes 0-3/4",
                etag: "\"e2\"",
                acceptRanges: "bytes",
                chunks: .preloaded([payload])
            )
        }
        let client = MediaStreamClient(connection: fake, transport: transport)
        let opened = try await client.openStream(
            workspaceId: "ws-1",
            source: .file(path: "clip.mp4"),
            method: .get,
            range: "bytes=0-3",
            ifRange: "\"e1\""
        )
        defer { opened.response.cancel() }

        #expect(opened.response.statusCode == Self.partialStatus)
        #expect(opened.ticket.ticket == "fresh")
        #expect(fake.paramsForMethod("media.mintTicket").count == 2)
        let recorded = transport.recordedRequests
        #expect(recorded.count == 2)
        #expect(recorded[0].url.path == "/media/stale")
        #expect(recorded[0].ifRange == "\"e1\"")
        #expect(recorded[1].url.path == "/media/fresh")
        #expect(recorded[1].ifRange == "\"e2\"")
        #expect(recorded[1].makeURLRequest().value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func openStreamDoesNotLoopWhenRefreshStillReturns401() async throws {
        let fake = Self.makeStreamingConnection()
        let expires = Date().addingTimeInterval(Self.ticketTTLSeconds)
        fake.responseQueueMap["media.mintTicket"] = [
            Self.ticketDict("t1", expiresAt: expires, mimeType: "image/png", size: 4, etag: "\"e1\""),
            Self.ticketDict("t2", expiresAt: expires, mimeType: "image/png", size: 4, etag: "\"e2\"")
        ]
        let transport = MockMediaStreamTransport { _, _ in
            MediaStreamHTTPResponse(statusCode: Self.unauthorizedStatus)
        }
        let client = MediaStreamClient(connection: fake, transport: transport)
        let opened = try await client.openStream(workspaceId: "ws-1", source: .file(path: "pic.png"), method: .get)
        defer { opened.response.cancel() }

        #expect(opened.response.statusCode == Self.unauthorizedStatus)
        #expect(fake.paramsForMethod("media.mintTicket").count == 2)
        #expect(transport.recordedRequests.count == 2)
    }
}

extension MediaStreamTests {
    // MARK: - Pinned TLS Enforcement & Endpoint Resolution

    @Test func endpointResolutionEnforcesPinningOnLANAndTailcatAndAllowsCACloud() {
        let lan = MediaStreamEndpoint.resolve(MediaStreamEndpoint.ResolutionContext(
            host: "10.0.0.5",
            port: Self.defaultPort,
            certFingerprint: Self.samplePin,
            tunnelLocalPort: nil,
            tcAddress: nil,
            generation: 1
        ))
        #expect(lan?.host == "10.0.0.5")
        #expect(lan?.port == Self.defaultPort)
        #expect(lan?.tls == .pinned(fingerprint: Self.samplePin))
        #expect(lan?.supportsDirectAVURLAsset == false)

        let tailcat = MediaStreamEndpoint.resolve(MediaStreamEndpoint.ResolutionContext(
            host: ConnectionManager.tunnelCandidateLabel,
            port: Self.defaultPort,
            certFingerprint: Self.samplePin,
            tunnelLocalPort: Self.tunnelPort,
            tcAddress: "tc-node-123",
            generation: 2
        ))
        #expect(tailcat?.host == "127.0.0.1")
        #expect(tailcat?.port == Self.tunnelPort)
        #expect(tailcat?.tls == .pinned(fingerprint: Self.samplePin))
        #expect(tailcat?.supportsDirectAVURLAsset == false)

        let cloud = MediaStreamEndpoint.resolve(MediaStreamEndpoint.ResolutionContext(
            host: "tenant-1.cloud.intentapp.dev",
            port: Self.httpsPort,
            certFingerprint: nil,
            tunnelLocalPort: nil,
            tcAddress: nil,
            generation: 3
        ))
        #expect(cloud?.tls == .caVerified)
        #expect(cloud?.supportsDirectAVURLAsset == true)
        #expect(cloud?.url(forPath: "/media/abc")?.absoluteString == "https://tenant-1.cloud.intentapp.dev/media/abc")

        let unpinnedLAN = MediaStreamEndpoint.resolve(MediaStreamEndpoint.ResolutionContext(
            host: "10.0.0.5",
            port: Self.defaultPort,
            certFingerprint: nil,
            tunnelLocalPort: nil,
            tcAddress: nil,
            generation: 4
        ))
        #expect(unpinnedLAN == nil)
    }

    @Test func sessionDelegateValidatesPinnedCertificateDigest() throws {
        let der = try #require(Data(base64Encoded: Self.fixtureCertDERBase64))
        let cert = try #require(SecCertificateCreateWithData(nil, der as CFData))
        var trust: SecTrust?
        let status = SecTrustCreateWithCertificates(cert, SecPolicyCreateBasicX509(), &trust)
        #expect(status == errSecSuccess)
        let serverTrust = try #require(trust)

        #expect(MediaStreamSessionDelegate.matchesPinnedCertificate(
            serverTrust: serverTrust,
            expectedFingerprint: Self.samplePin
        ))
        #expect(MediaStreamSessionDelegate.matchesPinnedCertificate(
            serverTrust: serverTrust,
            expectedFingerprint: Self.samplePin.uppercased()
        ))
        #expect(!MediaStreamSessionDelegate.matchesPinnedCertificate(
            serverTrust: serverTrust,
            expectedFingerprint: Self.wrongPin
        ))
        #expect(!MediaStreamSessionDelegate.matchesPinnedCertificate(
            serverTrust: nil,
            expectedFingerprint: Self.samplePin
        ))
    }

    @Test func videoPlaybackAssetUsesDirectAVURLAssetOnCloudAndResourceLoaderOnPinnedLAN() throws {
        let fake = Self.makeStreamingConnection()
        let client = MediaStreamClient(connection: fake, transport: MockMediaStreamTransport { _, _ in
            MediaStreamHTTPResponse(statusCode: Self.okStatus)
        })
        let ticket = MediaTicket(
            ticket: "tok123",
            path: "/media/tok123",
            expiresAt: Date().addingTimeInterval(Self.ticketTTLSeconds),
            mimeType: "video/mp4",
            size: 1000,
            etag: "\"e1\""
        )
        let descriptor = WorkspaceVideo.StreamDescriptor(
            workspaceId: "ws-1",
            source: .file(path: "clip.mp4"),
            path: "clip.mp4",
            mimeType: "video/mp4",
            client: client
        )

        let cloudPlayback = try WorkspaceVideo.makeStreamPlaybackAsset(
            descriptor: descriptor,
            ticket: ticket,
            endpoint: Self.cloudEndpoint
        )
        #expect(cloudPlayback.resourceLoader == nil)
        #expect(cloudPlayback.asset.url.absoluteString == "https://demo.cloud.intentapp.dev/media/tok123")

        let lanPlayback = try WorkspaceVideo.makeStreamPlaybackAsset(
            descriptor: descriptor,
            ticket: ticket,
            endpoint: Self.pinnedEndpoint
        )
        #expect(lanPlayback.resourceLoader != nil)
        #expect(lanPlayback.asset.url.scheme == MediaStreamURLScheme.scheme)
        #expect(lanPlayback.asset.url.pathExtension == "mp4")
    }

    // MARK: - Resource Loader Delegate Range / If-Range Streaming

    @Test func resourceLoaderDelegateStreamsRangesWithIfRangeAndHeadProbe() async {
        let fullPayload = Data(0..<20)
        let fake = Self.makeStreamingConnection()
        fake.responseMap["media.mintTicket"] = Self.ticketDict(
            "video-tok",
            expiresAt: Date().addingTimeInterval(Self.ticketTTLSeconds),
            mimeType: "video/mp4",
            size: fullPayload.count,
            etag: "\"etag-1\""
        )
        let transport = MockMediaStreamTransport { request, _ in
            if request.method == .head {
                return MediaStreamHTTPResponse(
                    statusCode: Self.okStatus,
                    contentType: "video/mp4",
                    contentLength: Int64(fullPayload.count),
                    etag: "\"etag-1\"",
                    acceptRanges: "bytes"
                )
            }
            if request.range == "bytes=4-11" {
                let slice = Data(fullPayload[4..<12])
                return MediaStreamHTTPResponse(
                    statusCode: Self.partialStatus,
                    contentType: "video/mp4",
                    contentLength: Int64(slice.count),
                    contentRange: "bytes 4-11/20",
                    etag: "\"etag-1\"",
                    acceptRanges: "bytes",
                    chunks: .preloaded([Data(slice.prefix(3)), Data(slice.dropFirst(3))])
                )
            }
            return MediaStreamHTTPResponse(statusCode: Self.notFoundStatus)
        }
        let client = MediaStreamClient(connection: fake, transport: transport)
        let delegate = MediaStreamResourceLoaderDelegate(
            workspaceId: "ws-1",
            source: .file(path: "clip.mp4"),
            path: "clip.mp4",
            client: client
        )

        let headAdapter = FakeLoadingRequestAdapter(hasContentInformationRequest: true, dataRange: nil)
        await delegate.serve(headAdapter)
        #expect(headAdapter.finished)
        #expect(headAdapter.error == nil)
        #expect(headAdapter.contentLength == 20)
        #expect(headAdapter.byteRangeSupport == .supported)
        #expect(headAdapter.contentType == AVFileType.mp4.rawValue)

        let rangeAdapter = FakeLoadingRequestAdapter(
            hasContentInformationRequest: true,
            dataRange: MediaDataRequestRange(offset: 4, length: 8, requestsAllDataToEnd: false)
        )
        await delegate.serve(rangeAdapter)
        #expect(rangeAdapter.finished)
        #expect(rangeAdapter.error == nil)
        #expect(rangeAdapter.receivedData == Data(fullPayload[4..<12]))
        #expect(rangeAdapter.contentLength == 20)
        #expect(transport.recordedRequests.last?.range == "bytes=4-11")
        #expect(transport.recordedRequests.last?.ifRange == "\"etag-1\"")
    }

    @Test func resourceLoaderDelegateRejects200OnNonZeroOffsetIfRangeMismatch() async {
        let fake = Self.makeStreamingConnection()
        fake.responseMap["media.mintTicket"] = Self.ticketDict(
            "video-tok",
            expiresAt: Date().addingTimeInterval(Self.ticketTTLSeconds),
            mimeType: "video/mp4",
            size: 20,
            etag: "\"etag-old\""
        )
        let transport = MockMediaStreamTransport { _, _ in
            MediaStreamHTTPResponse(
                statusCode: Self.okStatus,
                contentType: "video/mp4",
                contentLength: 20,
                etag: "\"etag-new\"",
                acceptRanges: "bytes",
                chunks: .preloaded([Data(repeating: 9, count: 20)])
            )
        }
        let client = MediaStreamClient(connection: fake, transport: transport)
        let delegate = MediaStreamResourceLoaderDelegate(
            workspaceId: "ws-1",
            source: .file(path: "clip.mp4"),
            path: "clip.mp4",
            client: client
        )
        let adapter = FakeLoadingRequestAdapter(
            hasContentInformationRequest: false,
            dataRange: MediaDataRequestRange(offset: 8, length: 8, requestsAllDataToEnd: false)
        )
        await delegate.serve(adapter)
        #expect(adapter.error as? MediaStreamError == .resourceModified)
        #expect(adapter.receivedData.isEmpty)
    }

    @Test func resourceLoaderDelegateSupportsOpenEndedRangeAndRefreshesOn401() async {
        let fullPayload = Data(0..<16)
        let fake = Self.makeStreamingConnection()
        let expires = Date().addingTimeInterval(Self.ticketTTLSeconds)
        fake.responseQueueMap["media.mintTicket"] = [
            Self.ticketDict("expired-tok", expiresAt: expires, mimeType: "video/mp4", size: fullPayload.count, etag: "\"e1\""),
            Self.ticketDict("refreshed-tok", expiresAt: expires, mimeType: "video/mp4", size: fullPayload.count, etag: "\"e2\"")
        ]
        let transport = MockMediaStreamTransport { request, _ in
            if request.url.path == "/media/expired-tok" {
                return MediaStreamHTTPResponse(statusCode: Self.unauthorizedStatus)
            }
            return Self.serveRangedBytes(fullPayload, mimeType: "video/mp4", etag: "\"e2\"", request: request)
        }
        let client = MediaStreamClient(connection: fake, transport: transport)
        let delegate = MediaStreamResourceLoaderDelegate(
            workspaceId: "ws-1",
            source: .file(path: "clip.mp4"),
            path: "clip.mp4",
            client: client
        )
        let adapter = FakeLoadingRequestAdapter(
            hasContentInformationRequest: true,
            dataRange: MediaDataRequestRange(offset: 6, length: 0, requestsAllDataToEnd: true)
        )
        await delegate.serve(adapter)
        #expect(adapter.finished)
        #expect(adapter.error == nil)
        #expect(adapter.receivedData == Data(fullPayload[6..<16]))
        #expect(transport.recordedRequests.last?.range == "bytes=6-")
        #expect(transport.recordedRequests.last?.ifRange == "\"e2\"")
        #expect(fake.paramsForMethod("media.mintTicket").count == 2)
    }

    @Test func streamedVideoExportsShareFileAndDataWithoutLeakingTicketURL() async throws {
        let mp4 = try await IntentFileVideoTests.videoBytes()
        let fake = Self.makeStreamingConnection()
        fake.responseMap["media.mintTicket"] = Self.ticketDict(
            "secret-ticket",
            expiresAt: Date().addingTimeInterval(Self.ticketTTLSeconds),
            mimeType: "video/mp4",
            size: mp4.count,
            etag: "\"e1\""
        )
        let transport = MockMediaStreamTransport { request, _ in
            Self.serveRangedBytes(mp4, mimeType: "video/mp4", etag: "\"e1\"", request: request)
        }
        let loader = WorkspaceFileImageLoader(connection: fake, mediaStreamTransport: transport)
        let video = try await loader.video(workspaceId: "ws-1", path: "demo.mp4")

        let exported = try await video.exportShareFile(named: "Demo walkthrough")
        defer { try? FileManager.default.removeItem(at: exported.deletingLastPathComponent()) }
        #expect(exported.isFileURL)
        #expect(exported.lastPathComponent == "Demo walkthrough.mp4")
        #expect(!exported.absoluteString.contains("secret-ticket"))
        #expect(try Data(contentsOf: exported) == mp4)
        #expect(try await video.exportData() == mp4)
    }

    @Test func streamedWorkspaceVideoPreparesPosterOverPinnedRangeDelegateWithoutDownloadingToDisk() async throws {
        let mp4 = try await IntentFileVideoTests.videoBytes()
        let fake = Self.makeStreamingConnection()
        fake.responseMap["media.mintTicket"] = Self.ticketDict(
            "mp4-tok",
            expiresAt: Date().addingTimeInterval(Self.ticketTTLSeconds),
            mimeType: "video/mp4",
            size: mp4.count,
            etag: "\"mp4-v1\""
        )
        let transport = MockMediaStreamTransport { request, _ in
            Self.serveRangedBytes(mp4, mimeType: "video/mp4", etag: "\"mp4-v1\"", request: request)
        }
        let loader = WorkspaceFileImageLoader(connection: fake, mediaStreamTransport: transport)
        let video = try await loader.video(workspaceId: "ws-1", path: "demo.mp4")

        #expect(video.isStreamed)
        #expect(video.url.scheme == MediaStreamURLScheme.scheme)
        #expect(video.byteCount == mp4.count)
        #expect(video.poster.size.width == 16)
        #expect(fake.paramsForMethod("file.readChunk").isEmpty)
        #expect(fake.paramsForMethod("media.mintTicket").count == 1)
        #expect(!transport.recordedRequests.isEmpty)
    }
}

extension MediaStreamTests {
    // MARK: - Image, Note Asset & Attachment Loaders + Fallback

    @Test func workspaceImageAndNoteAssetUseMediaStreamWithoutJSONRPCChunks() async throws {
        let png = Self.pngBytes()
        let fake = Self.makeStreamingConnection()
        fake.responseQueueMap["media.mintTicket"] = [
            Self.ticketDict("img-tok", expiresAt: Date().addingTimeInterval(Self.ticketTTLSeconds), mimeType: "image/png", size: png.count, etag: "\"i1\""),
            Self.ticketDict("asset-tok", expiresAt: Date().addingTimeInterval(Self.ticketTTLSeconds), mimeType: "image/png", size: png.count, etag: "\"a1\"")
        ]
        let transport = MockMediaStreamTransport { _, _ in
            MediaStreamHTTPResponse(
                statusCode: Self.okStatus,
                contentType: "image/png",
                contentLength: Int64(png.count),
                etag: "\"i1\"",
                acceptRanges: "bytes",
                chunks: .preloaded([png])
            )
        }
        let fileLoader = WorkspaceFileImageLoader(connection: fake, mediaStreamTransport: transport)
        let attachmentLoader = AttachmentImageLoader(connection: fake, fileLoader: fileLoader)
        fake.responseMap["file.getAttachmentInfo"] = ["path": ".intent/attachments/pic.png", "exists": true]

        let attachmentImage = try await attachmentLoader.image(workspaceId: "ws-1", attachmentId: "att-1")
        let assetImage = try await fileLoader.assetImage(workspaceId: "ws-1", assetId: "note-pic.png")

        #expect(attachmentImage.size.width > 0)
        #expect(assetImage.size.width > 0)
        #expect(fake.paramsForMethod("file.readChunk").isEmpty)
        #expect(fake.paramsForMethod("note.readAsset").isEmpty)
        #expect(fake.paramsForMethod("media.mintTicket").count == 2)
    }

    @Test(arguments: [404, 501, 415])
    func loadersFallBackToJSONRPCWhenMediaEndpointReturnsFallbackStatus(_ status: Int) async throws {
        let png = Self.pngBytes()
        let fake = Self.makeStreamingConnection()
        fake.responseMap["media.mintTicket"] = Self.ticketDict(
            "tok",
            expiresAt: Date().addingTimeInterval(Self.ticketTTLSeconds),
            mimeType: "image/png",
            size: png.count,
            etag: "\"e1\""
        )
        fake.responseMap["file.readChunk"] = [
            "content": png.base64EncodedString(),
            "bytesRead": png.count,
            "size": png.count
        ]
        fake.responseMap["note.readAsset"] = [
            "assetId": "a.png",
            "mimeType": "image/png",
            "data": png.base64EncodedString()
        ]
        let transport = MockMediaStreamTransport { _, _ in
            MediaStreamHTTPResponse(statusCode: status)
        }
        let fileLoader = WorkspaceFileImageLoader(connection: fake, mediaStreamTransport: transport)
        let remoteLoader = RemoteImageLoader()

        let fileImage = try await fileLoader.image(workspaceId: "ws-1", path: "pic.png")
        let assetImage = try await fileLoader.assetImage(workspaceId: "ws-1", assetId: "a.png")
        let remoteImage = try await remoteLoader.mediaImage(
            workspaceId: "ws-1",
            source: .file(path: "remote-pic.png"),
            mediaClient: fileLoader.mediaStreamClient
        ) { png }

        #expect(fileImage.size.width > 0)
        #expect(assetImage.size.width > 0)
        #expect(remoteImage.size.width > 0)
        #expect(fake.paramsForMethod("file.readChunk").count == 1)
        #expect(fake.paramsForMethod("note.readAsset").count == 1)
    }

    @Test func legacyDaemonWithoutMediaStreamCapabilityNeverCallsMintTicket() async throws {
        let png = Self.pngBytes()
        let fake = FakeConnectionManager()
        fake.capabilities = .unknown
        fake.mediaStreamEndpoint = Self.pinnedEndpoint
        fake.responseMap["file.readChunk"] = [
            "content": png.base64EncodedString(),
            "bytesRead": png.count,
            "size": png.count
        ]
        fake.responseMap["note.readAsset"] = [
            "assetId": "a.png",
            "mimeType": "image/png",
            "data": png.base64EncodedString()
        ]
        let transport = MockMediaStreamTransport { _, _ in
            Issue.record("Legacy daemon must not open /media/<ticket>")
            return MediaStreamHTTPResponse(statusCode: Self.notFoundStatus)
        }
        let loader = WorkspaceFileImageLoader(connection: fake, mediaStreamTransport: transport)

        _ = try await loader.image(workspaceId: "ws-1", path: "legacy.png")
        _ = try await loader.assetImage(workspaceId: "ws-1", assetId: "a.png")

        #expect(fake.paramsForMethod("media.mintTicket").isEmpty)
        #expect(fake.paramsForMethod("file.readChunk").count == 1)
        #expect(fake.paramsForMethod("note.readAsset").count == 1)
    }

    @Test func unsupportedMediaTypeFromMintTicketFallsBackForQuickTimeVideo() async throws {
        let movBytes = try await IntentFileVideoTests.videoBytes()
        let fake = Self.makeStreamingConnection()
        fake.errorMap["media.mintTicket"] = NSError(
            domain: "WebSocket",
            code: Self.invalidParamsCode,
            userInfo: [
                NSLocalizedDescriptionKey: "unsupported media type",
                NSError.intentErrorDataCodeKey: "unsupported-media-type"
            ]
        )
        fake.responseMap["file.readChunk"] = [
            "content": movBytes.base64EncodedString(),
            "bytesRead": movBytes.count,
            "size": movBytes.count
        ]
        let loader = WorkspaceFileImageLoader(connection: fake, mediaStreamTransport: MockMediaStreamTransport { _, _ in
            MediaStreamHTTPResponse(statusCode: Self.notFoundStatus)
        })

        let video = try await loader.video(workspaceId: "ws-1", path: "clip.mov")
        #expect(!video.isStreamed)
        #expect(video.byteCount == movBytes.count)
        #expect(fake.paramsForMethod("media.mintTicket").count == 1)
        #expect(fake.paramsForMethod("file.readChunk").count == 1)
    }

    @Test func certificateMismatchDoesNotSilentlyFallBackToJSONRPC() async {
        let png = Self.pngBytes()
        let fake = Self.makeStreamingConnection()
        fake.responseMap["media.mintTicket"] = Self.ticketDict(
            "tok",
            expiresAt: Date().addingTimeInterval(Self.ticketTTLSeconds),
            mimeType: "image/png",
            size: png.count,
            etag: "\"e1\""
        )
        fake.responseMap["file.readChunk"] = [
            "content": png.base64EncodedString(),
            "bytesRead": png.count,
            "size": png.count
        ]
        let transport = MockMediaStreamTransport { _, _ in
            throw MediaStreamError.certificateMismatch(host: "192.168.1.42", fingerprint: Self.wrongPin)
        }
        let loader = WorkspaceFileImageLoader(connection: fake, mediaStreamTransport: transport)

        await #expect(throws: MediaStreamError.certificateMismatch(host: "192.168.1.42", fingerprint: Self.wrongPin)) {
            _ = try await loader.image(workspaceId: "ws-1", path: "secret.png")
        }
        #expect(fake.paramsForMethod("file.readChunk").isEmpty)
    }

    @Test func methodNotFoundFromMintTicketTriggersFallback() {
        let methodNotFound = NSError(domain: "WebSocket", code: Self.methodNotFoundCode)
        #expect(MediaStreamClient.shouldFallbackToRPC(methodNotFound))
        #expect(MediaStreamClient.shouldFallbackToRPC(MediaStreamError.httpStatus(Self.notFoundStatus)))
        #expect(MediaStreamClient.shouldFallbackToRPC(MediaStreamError.httpStatus(Self.notImplementedStatus)))
        #expect(MediaStreamClient.shouldFallbackToRPC(MediaStreamError.httpStatus(Self.unsupportedMediaStatus)))
        #expect(!MediaStreamClient.shouldFallbackToRPC(MediaStreamError.httpStatus(Self.unauthorizedStatus)))
        #expect(!MediaStreamClient.shouldFallbackToRPC(MediaStreamError.httpStatus(Self.forbiddenStatus)))
        #expect(!MediaStreamClient.shouldFallbackToRPC(MediaStreamError.fileTooLarge))
        #expect(!MediaStreamClient.shouldFallbackToRPC(CancellationError()))
    }

    // MARK: - Helpers

    private static func makeStreamingConnection(
        endpoint: MediaStreamEndpoint = Self.pinnedEndpoint
    ) -> FakeConnectionManager {
        let fake = FakeConnectionManager()
        fake.capabilities = mediaCapabilities
        fake.mediaStreamEndpoint = endpoint
        return fake
    }

    private static func ticketDict(
        _ ticket: String,
        expiresAt: Date,
        mimeType: String,
        size: Int,
        etag: String
    ) -> [String: Any] {
        [
            "ticket": ticket,
            "path": "/media/\(ticket)",
            "expiresAt": expiresAt.ISO8601Format(),
            "mimeType": mimeType,
            "size": size,
            "etag": etag
        ]
    }

    private static let samplePNGSide: CGFloat = 4

    private static func pngBytes() -> Data {
        let size = CGSize(width: Self.samplePNGSide, height: Self.samplePNGSide)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.pngData { ctx in
            UIColor.blue.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }

    nonisolated private static func serveRangedBytes(
        _ payload: Data,
        mimeType: String,
        etag: String,
        request: MediaStreamHTTPRequest
    ) -> MediaStreamHTTPResponse {
        if request.method == .head {
            return MediaStreamHTTPResponse(
                statusCode: Self.okStatus,
                contentType: mimeType,
                contentLength: Int64(payload.count),
                etag: etag,
                acceptRanges: "bytes"
            )
        }
        if let range = request.range, range.hasPrefix("bytes=") {
            let spec = range.dropFirst("bytes=".count)
            let parts = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2, let start = Int(parts[0]), start < payload.count {
                let end = parts[1].isEmpty ? payload.count - 1 : min(Int(parts[1]) ?? (payload.count - 1), payload.count - 1)
                let slice = Data(payload[start...end])
                return MediaStreamHTTPResponse(
                    statusCode: Self.partialStatus,
                    contentType: mimeType,
                    contentLength: Int64(slice.count),
                    contentRange: "bytes \(start)-\(end)/\(payload.count)",
                    etag: etag,
                    acceptRanges: "bytes",
                    chunks: .preloaded([slice])
                )
            }
        }
        return MediaStreamHTTPResponse(
            statusCode: Self.okStatus,
            contentType: mimeType,
            contentLength: Int64(payload.count),
            etag: etag,
            acceptRanges: "bytes",
            chunks: .preloaded([payload])
        )
    }
}

nonisolated private final class MutableClock: Sendable {
    private let value: OSAllocatedUnfairLock<Date>

    init(_ initial: Date) {
        value = OSAllocatedUnfairLock(initialState: initial)
    }

    var current: Date {
        value.withLock { $0 }
    }

    func advance(by interval: TimeInterval) {
        value.withLock { $0 = $0.addingTimeInterval(interval) }
    }
}

nonisolated private final class MockMediaStreamTransport: MediaStreamHTTPTransport {
    private let handler: @Sendable (MediaStreamHTTPRequest, MediaStreamEndpoint) async throws -> MediaStreamHTTPResponse
    private let requests = OSAllocatedUnfairLock(initialState: [MediaStreamHTTPRequest]())

    init(handler: @escaping @Sendable (MediaStreamHTTPRequest, MediaStreamEndpoint) async throws -> MediaStreamHTTPResponse) {
        self.handler = handler
    }

    var recordedRequests: [MediaStreamHTTPRequest] {
        requests.withLock { $0 }
    }

    func open(
        _ request: MediaStreamHTTPRequest,
        endpoint: MediaStreamEndpoint
    ) async throws -> MediaStreamHTTPResponse {
        requests.withLock { $0.append(request) }
        return try await handler(request, endpoint)
    }

    func invalidate(backendKey _: String?) {}
}

nonisolated private final class FakeLoadingRequestAdapter: MediaLoadingRequestAdapting {
    enum ByteRangeSupport: Equatable {
        case supported
        case unset
        case unsupported
    }

    private struct State: @unchecked Sendable {
        var contentType: String?
        var contentLength: Int64?
        var byteRangeSupport: ByteRangeSupport = .unset
        var data = Data()
        var finished = false
        var error: (any Error)?
        var cancelled = false
    }

    let hasContentInformationRequest: Bool
    let dataRange: MediaDataRequestRange?
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(hasContentInformationRequest: Bool, dataRange: MediaDataRequestRange?) {
        self.hasContentInformationRequest = hasContentInformationRequest
        self.dataRange = dataRange
    }

    var isCancelled: Bool { state.withLock { $0.cancelled } }
    var contentType: String? { state.withLock { $0.contentType } }
    var contentLength: Int64? { state.withLock { $0.contentLength } }
    var byteRangeSupport: ByteRangeSupport { state.withLock { $0.byteRangeSupport } }
    var receivedData: Data { state.withLock { $0.data } }
    var finished: Bool { state.withLock { $0.finished } }
    var error: (any Error)? { state.withLock { $0.error } }

    func fillContentInformation(contentType: String, contentLength: Int64, isByteRangeAccessSupported: Bool) {
        state.withLock { current in
            current.contentType = contentType
            current.contentLength = contentLength
            current.byteRangeSupport = isByteRangeAccessSupported ? .supported : .unsupported
        }
    }

    func respond(with data: Data) {
        state.withLock { $0.data.append(data) }
    }

    func finishLoading() {
        state.withLock { $0.finished = true }
    }

    func finishLoading(with error: any Error) {
        state.withLock { current in
            current.error = error
            current.finished = true
        }
    }
}
