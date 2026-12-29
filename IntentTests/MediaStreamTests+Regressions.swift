import AVFoundation
import Foundation
@testable import Intent
import os
import Testing
import UIKit

extension MediaStreamTests {
    // MARK: - Review Regressions

    @Test func byteChannelSerializesSuspendAndResumeUnderConcurrentDrain() async throws {
        let channel = MediaStreamByteChannel()
        let events = OSAllocatedUnfairLock(initialState: [String]())
        let suspendEntered = TestGate()
        let allowSuspendExit = DispatchSemaphore(value: 0)
        channel.attachControls(
            cancel: { events.withLock { $0.append("cancel") } },
            suspend: {
                events.withLock { $0.append("suspend") }
                suspendEntered.open()
                allowSuspendExit.wait()
            },
            resume: { events.withLock { $0.append("resume") } }
        )

        let chunk = Data(repeating: 7, count: MediaStreamByteChannel.highWaterBytes)
        let producerDone = TestGate()
        DispatchQueue.global(qos: .userInitiated).async {
            channel.push(chunk)
            producerDone.open()
        }
        await suspendEntered.wait()

        let consumer = Task.detached {
            try await channel.next()
        }
        try await Task.sleep(for: .milliseconds(25))
        allowSuspendExit.signal()

        let received = try await consumer.value
        await producerDone.wait()
        #expect(received == chunk)
        #expect(events.withLock { $0 } == ["suspend", "resume"])

        let trailing = Data([9, 8, 7])
        channel.push(trailing)
        channel.finish()
        #expect(try await channel.next() == trailing)
        #expect(try await channel.next() == nil)
    }

    @Test func sessionDelegateHandlesCancellationBeforeRegistration() async {
        let delegate = MediaStreamSessionDelegate(tls: .pinned(fingerprint: Self.samplePin))
        let taskID = 77
        delegate.cancelRegistration(taskID: taskID)
        let channel = MediaStreamByteChannel()

        await #expect(throws: CancellationError.self) {
            _ = try await withCheckedThrowingContinuation { continuation in
                delegate.register(taskID: taskID, channel: channel, continuation: continuation)
            }
        }
    }

    @Test func sessionDelegateIsolatesPinMismatchPerTask() async throws {
        let delegate = MediaStreamSessionDelegate(tls: .pinned(fingerprint: Self.samplePin))
        let firstID = 101
        let secondID = 102
        let firstChannel = MediaStreamByteChannel()
        let secondChannel = MediaStreamByteChannel()

        let firstTask = Task {
            try await withCheckedThrowingContinuation { continuation in
                delegate.register(taskID: firstID, channel: firstChannel, continuation: continuation)
            }
        }
        let secondTask = Task {
            try await withCheckedThrowingContinuation { continuation in
                delegate.register(taskID: secondID, channel: secondChannel, continuation: continuation)
            }
        }
        try await waitUntil("both tasks registered with delegate") {
            delegate.hasRegistration(taskID: firstID) && delegate.hasRegistration(taskID: secondID)
        }

        delegate.recordPinMismatch(taskID: firstID, host: "192.168.1.42", fingerprint: Self.wrongPin)
        delegate.completeTask(taskID: secondID, error: URLError(.cancelled))
        delegate.completeTask(taskID: firstID, error: URLError(.serverCertificateUntrusted))

        await #expect(throws: URLError.self) {
            _ = try await secondTask.value
        }
        await #expect(throws: MediaStreamError.certificateMismatch(host: "192.168.1.42", fingerprint: Self.wrongPin)) {
            _ = try await firstTask.value
        }
    }

    @Test func transportEvictsStaleSessionsAcrossReconnectGenerations() async {
        let transport = URLSessionMediaStreamTransport()
        for generation in 1...3 {
            let endpoint = MediaStreamEndpoint.resolve(MediaStreamEndpoint.ResolutionContext(
                host: "10.0.0.5",
                port: Self.defaultPort,
                certFingerprint: Self.samplePin,
                tunnelLocalPort: nil,
                tcAddress: nil,
                generation: generation,
                sessionScope: "shared-connection"
            ))
            if let endpoint {
                await transport.prepareSession(for: endpoint)
            }
        }
        #expect(await transport.pooledSessionCount == 1)
        await transport.invalidate(backendKey: "shared-connection")
        #expect(await transport.pooledSessionCount == 0)
    }

    @Test func fileLoaderInvalidatesMediaStreamOnDisconnect() async throws {
        let png = Self.pngBytes()
        let fake = Self.makeStreamingConnection()
        fake.simulateConnect()
        fake.responseMap["media.mintTicket"] = Self.ticketDict(
            "cached-tok",
            expiresAt: Date().addingTimeInterval(Self.ticketTTLSeconds),
            mimeType: "image/png",
            size: png.count,
            etag: "\"e1\""
        )
        let transport = MockMediaStreamTransport { _, _ in
            MediaStreamHTTPResponse(
                statusCode: Self.okStatus,
                contentType: "image/png",
                contentLength: Int64(png.count),
                etag: "\"e1\"",
                acceptRanges: "bytes",
                chunks: .preloaded([png])
            )
        }
        let loader = WorkspaceFileImageLoader(connection: fake, mediaStreamTransport: transport)
        _ = try await loader.image(workspaceId: "ws-1", path: "cached.png")
        #expect(await loader.mediaStreamClient.cache.count == 1)

        fake.simulateDisconnect()
        for _ in 0..<40 {
            if await loader.mediaStreamClient.cache.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await loader.mediaStreamClient.cache.isEmpty)
    }

    @Test func streamedVideoAssetPreservesCertificateMismatchAndTransientErrors() async {
        let fake = Self.makeStreamingConnection()
        fake.responseMap["media.mintTicket"] = Self.ticketDict(
            "asset-vid",
            expiresAt: Date().addingTimeInterval(Self.ticketTTLSeconds),
            mimeType: "video/mp4",
            size: 1024,
            etag: "\"e1\""
        )
        let mismatchTransport = MockMediaStreamTransport { _, _ in
            throw MediaStreamError.certificateMismatch(host: "192.168.1.42", fingerprint: Self.wrongPin)
        }
        let mismatchLoader = WorkspaceFileImageLoader(connection: fake, mediaStreamTransport: mismatchTransport)
        await #expect(throws: MediaStreamError.certificateMismatch(host: "192.168.1.42", fingerprint: Self.wrongPin)) {
            _ = try await mismatchLoader.assetMedia(workspaceId: "ws-1", assetId: "clip.mp4")
        }

        let transientTransport = MockMediaStreamTransport { _, _ in
            throw URLError(.networkConnectionLost)
        }
        let transientLoader = WorkspaceFileImageLoader(connection: fake, mediaStreamTransport: transientTransport)
        await #expect(throws: URLError.self) {
            _ = try await transientLoader.assetMedia(workspaceId: "ws-1", assetId: "clip.mp4")
        }
        #expect(transientLoader.failedKeys.isEmpty)
    }

    @Test func resourceLoaderDelegatePinsInitialETagAcrossTicketRefresh() async {
        let fullPayload = Data(0..<20)
        let fake = Self.makeStreamingConnection()
        let expires = Date().addingTimeInterval(Self.ticketTTLSeconds)
        fake.responseQueueMap["media.mintTicket"] = [
            Self.ticketDict("v1-tok", expiresAt: expires, mimeType: "video/mp4", size: fullPayload.count, etag: "\"e1\""),
            Self.ticketDict("v2-tok", expiresAt: expires, mimeType: "video/mp4", size: fullPayload.count, etag: "\"e2\"")
        ]
        let transport = MockMediaStreamTransport { request, _ in
            if request.method == .head {
                return MediaStreamHTTPResponse(
                    statusCode: Self.okStatus,
                    contentType: "video/mp4",
                    contentLength: Int64(fullPayload.count),
                    etag: "\"e1\"",
                    acceptRanges: "bytes"
                )
            }
            if request.url.path == "/media/v1-tok" {
                return MediaStreamHTTPResponse(statusCode: Self.unauthorizedStatus)
            }
            if request.ifRange == "\"e1\"" {
                return MediaStreamHTTPResponse(
                    statusCode: Self.okStatus,
                    contentType: "video/mp4",
                    contentLength: Int64(fullPayload.count),
                    etag: "\"e2\"",
                    acceptRanges: "bytes",
                    chunks: .preloaded([fullPayload])
                )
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

        let headAdapter = FakeLoadingRequestAdapter(hasContentInformationRequest: true, dataRange: nil)
        await delegate.serve(headAdapter)
        #expect(headAdapter.finished && headAdapter.error == nil)

        let rangeAdapter = FakeLoadingRequestAdapter(
            hasContentInformationRequest: false,
            dataRange: MediaDataRequestRange(offset: 8, length: 8, requestsAllDataToEnd: false)
        )
        await delegate.serve(rangeAdapter)
        #expect(rangeAdapter.error as? MediaStreamError == .resourceModified)
        #expect(transport.recordedRequests.last?.url.path == "/media/v2-tok")
        #expect(transport.recordedRequests.last?.ifRange == "\"e1\"")
    }

    @Test func resourceLoaderDelegateRejectsOffsetZero200WhenPinnedETagChanges() async {
        let fullPayload = Data(0..<20)
        let fake = Self.makeStreamingConnection()
        fake.responseMap["media.mintTicket"] = Self.ticketDict(
            "v1-tok",
            expiresAt: Date().addingTimeInterval(Self.ticketTTLSeconds),
            mimeType: "video/mp4",
            size: fullPayload.count,
            etag: "\"e1\""
        )
        let transport = MockMediaStreamTransport { request, _ in
            if request.method == .head {
                return MediaStreamHTTPResponse(
                    statusCode: Self.okStatus,
                    contentType: "video/mp4",
                    contentLength: Int64(fullPayload.count),
                    etag: "\"e1\"",
                    acceptRanges: "bytes"
                )
            }
            return MediaStreamHTTPResponse(
                statusCode: Self.okStatus,
                contentType: "video/mp4",
                contentLength: Int64(fullPayload.count),
                etag: "\"e2\"",
                acceptRanges: "bytes",
                chunks: .preloaded([fullPayload])
            )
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
        #expect(headAdapter.finished && headAdapter.error == nil)

        let seekToZeroAdapter = FakeLoadingRequestAdapter(
            hasContentInformationRequest: false,
            dataRange: MediaDataRequestRange(offset: 0, length: 8, requestsAllDataToEnd: false)
        )
        await delegate.serve(seekToZeroAdapter)
        #expect(seekToZeroAdapter.error as? MediaStreamError == .resourceModified)
        #expect(seekToZeroAdapter.receivedData.isEmpty)
        #expect(transport.recordedRequests.last?.ifRange == "\"e1\"")
    }

    @Test func transientURLErrorAnd503DoNotPoisonNegativeCache() async throws {
        let png = Self.pngBytes()
        let fake = Self.makeStreamingConnection()
        fake.responseMap["media.mintTicket"] = Self.ticketDict(
            "tok",
            expiresAt: Date().addingTimeInterval(Self.ticketTTLSeconds),
            mimeType: "image/png",
            size: png.count,
            etag: "\"e1\""
        )
        let attempt = OSAllocatedUnfairLock(initialState: 0)
        let transport = MockMediaStreamTransport { _, _ in
            let current = attempt.withLock { value -> Int in
                value += 1
                return value
            }
            if current == 1 {
                return MediaStreamHTTPResponse(statusCode: Self.serviceUnavailableStatus)
            }
            if current == 2 {
                throw URLError(.networkConnectionLost)
            }
            return MediaStreamHTTPResponse(
                statusCode: Self.okStatus,
                contentType: "image/png",
                contentLength: Int64(png.count),
                etag: "\"e1\"",
                acceptRanges: "bytes",
                chunks: .preloaded([png])
            )
        }
        let loader = WorkspaceFileImageLoader(connection: fake, mediaStreamTransport: transport)

        await #expect(throws: MediaStreamError.httpStatus(Self.serviceUnavailableStatus)) {
            _ = try await loader.image(workspaceId: "ws-1", path: "busy.png")
        }
        #expect(loader.failedKeys.isEmpty)

        await #expect(throws: URLError.self) {
            _ = try await loader.image(workspaceId: "ws-1", path: "busy.png")
        }
        #expect(loader.failedKeys.isEmpty)

        let image = try await loader.image(workspaceId: "ws-1", path: "busy.png")
        #expect(image.size.width > 0)
        #expect(WorkspaceFileImageLoader.shouldNegativelyCache(URLError(.timedOut)))
    }

    @Test func cloudStreamedVideoHidesTicketFromURLWhileDirectPlaybackUsesHTTPS() async throws {
        let mp4 = try await IntentFileVideoTests.videoBytes()
        let fake = Self.makeStreamingConnection(endpoint: Self.cloudEndpoint)
        fake.responseMap["media.mintTicket"] = Self.ticketDict(
            "secret-cloud-tok",
            expiresAt: Date().addingTimeInterval(Self.ticketTTLSeconds),
            mimeType: "video/mp4",
            size: mp4.count,
            etag: "\"c1\""
        )
        let client = MediaStreamClient(connection: fake, transport: MockMediaStreamTransport { _, _ in
            MediaStreamHTTPResponse(statusCode: Self.okStatus)
        })
        let descriptor = WorkspaceVideo.StreamDescriptor(
            workspaceId: "ws-1",
            source: .file(path: "clip.mp4"),
            path: "clip.mp4",
            mimeType: "video/mp4",
            client: client
        )
        let syntheticURL = MediaStreamURLScheme.makeStreamURL(path: descriptor.path, mimeType: descriptor.mimeType)
        #expect(syntheticURL.scheme == MediaStreamURLScheme.scheme)
        #expect(!syntheticURL.absoluteString.contains("secret-cloud-tok"))

        let playback = try WorkspaceVideo.makeStreamPlaybackAsset(
            descriptor: descriptor,
            ticket: MediaTicket(
                ticket: "secret-cloud-tok",
                path: "/media/secret-cloud-tok",
                expiresAt: Date().addingTimeInterval(Self.ticketTTLSeconds),
                mimeType: "video/mp4",
                size: Int64(mp4.count),
                etag: "\"c1\""
            ),
            endpoint: Self.cloudEndpoint
        )
        #expect(playback.resourceLoader == nil)
        #expect(playback.asset.url.absoluteString == "https://demo.cloud.intentapp.dev/media/secret-cloud-tok")
    }
}
