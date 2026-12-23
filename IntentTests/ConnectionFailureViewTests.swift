import Foundation
@testable import Intent
import SwiftUI
import Testing
import UIKit

struct ConnectionFailureViewTests {
    @Test @MainActor func accessibilityTextKeepsFailureContentScrollable() async throws {
        let fixtures = try BackendSessionRegistryTests()
        let session = fixtures.makeRegistry().makePairingSession()
        let view = ConnectionFailureView(
            errorMessage: "Your saved connection and settings were kept so you can retry disconnecting.",
            retryPolicy: .manualLogOff
        )
        .environment(session)
        .environment(session.makeCoordinator())
        .environment(\.dynamicTypeSize, .accessibility5)
        try await SyntheticBadgeHost.render(view, width: 320, height: 568) { host, _ in
            let scroll = try #require(Self.scrollView(in: host))
            #expect(scroll.contentSize.height > scroll.bounds.height)
            #expect(scroll.contentSize.width <= scroll.bounds.width)
            scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentSize.height - scroll.bounds.height), animated: false)
            #expect(scroll.contentOffset.y > 0)
        }
    }

    @Test(.enabled("The host must publish accessible controls") {
        await SyntheticBadgeHost.publishesAccessibilityTree()
    }, arguments: [CGFloat(0), CGFloat(10), CGFloat(24), CGFloat(59)])
    @MainActor func connectingBackButtonKeepsMinimumTopClearance(topSafeArea: CGFloat) async throws {
        let fixtures = try BackendSessionRegistryTests()
        let session = fixtures.makeRegistry().makePairingSession()
        let coordinator = session.makeCoordinator()
        coordinator.connectionScreen = .connecting(startedByLaunch: false)
        coordinator.lifecycleState.hasReturnedToSavedMachines = true
        let view = ConnectingView()
            .environment(session)
            .environment(coordinator)
            .safeAreaPadding(.top, topSafeArea)
        try await assertConnectionBackButtonFrame(
            in: view,
            identifier: "connecting.home",
            topSafeArea: topSafeArea
        )
    }

    @Test(.enabled("The host must publish accessible controls") {
        await SyntheticBadgeHost.publishesAccessibilityTree()
    })
    @MainActor func coldLaunchConnectingViewRevealsBackButtonAfterDelay() async throws {
        let fixtures = try BackendSessionRegistryTests()
        let session = fixtures.makeRegistry().makePairingSession()
        let coordinator = session.makeCoordinator()
        coordinator.connectionScreen = .connecting(startedByLaunch: true)
        coordinator.lifecycleState.hasReturnedToSavedMachines = true
        let view = ConnectingView(launchBackButtonDelay: .milliseconds(50))
            .environment(session)
            .environment(coordinator)
        try await SyntheticBadgeHost.render(view, width: 390, height: 844) { host, _ in
            try await waitUntil("the stalled cold-launch connecting screen reveals Back to Home") {
                SyntheticBadgeHost.accessibilityElements(in: host).contains { element in
                    SyntheticBadgeHost.accessibilityIdentifier(of: element) == "connecting.home"
                }
            }
        }
    }

    @Test(.enabled("The host must publish accessible controls") {
        await SyntheticBadgeHost.publishesAccessibilityTree()
    }, arguments: [CGFloat(0), CGFloat(10), CGFloat(24), CGFloat(59)])
    @MainActor func failureBackButtonKeepsMinimumTopClearance(topSafeArea: CGFloat) async throws {
        let fixtures = try BackendSessionRegistryTests()
        let session = fixtures.makeRegistry().makePairingSession()
        let view = ConnectionFailureView(
            errorMessage: "Timed out",
            retryPolicy: .manualLogOff
        )
        .environment(session)
        .environment(session.makeCoordinator())
        .safeAreaPadding(.top, topSafeArea)
        try await assertConnectionBackButtonFrame(
            in: view,
            identifier: "connection-failure.home",
            topSafeArea: topSafeArea
        )
    }

    @MainActor private func assertConnectionBackButtonFrame<Content: View>(
        in view: Content,
        identifier: String,
        topSafeArea: CGFloat
    ) async throws {
        let expectedTop = max(Constants.ConnectionSheet.inset, topSafeArea)
        try await SyntheticBadgeHost.render(view, width: 960, height: 675, safeAreaRegions: []) { host, _ in
            let hostFrame = host.convert(host.bounds, to: nil)
            try await waitUntil("the connection back button settles at top inset \(expectedTop)") {
                let back = SyntheticBadgeHost.accessibilityElements(in: host).first { element in
                    SyntheticBadgeHost.accessibilityIdentifier(of: element) == identifier
                }
                guard let back else { return false }
                return abs((back.accessibilityFrame.minY - hostFrame.minY) - expectedTop) <= 1
            }
            let back = try #require(SyntheticBadgeHost.accessibilityElements(in: host).first { element in
                SyntheticBadgeHost.accessibilityIdentifier(of: element) == identifier
            })
            #expect(abs((back.accessibilityFrame.minX - hostFrame.minX) - Constants.ConnectionSheet.inset) <= 1)
            #expect(abs((back.accessibilityFrame.minY - hostFrame.minY) - expectedTop) <= 1)
        }
    }

    @MainActor private static func scrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    @Test func aggregateRaceErrorRoutesToCertPath() {
        let error = WebSocketTransportError.certificateMismatches(mismatches: [
            HostCertMismatch(host: "h1", fingerprint: "aa:bb"),
            HostCertMismatch(host: "h2", fingerprint: "cc:dd")
        ])
        #expect(ConnectionFailureView.isCertificateMismatchMessage(error.localizedDescription))
    }

    @Test func singleMismatchErrorRoutesToCertPath() {
        let error = WebSocketTransportError.certificateMismatch(
            host: "h1",
            fingerprint: "aa:bb"
        )
        #expect(ConnectionFailureView.isCertificateMismatchMessage(error.localizedDescription))
    }

    @Test func repairPromptRoutesToCertPath() {
        #expect(ConnectionFailureView.isCertificateMismatchMessage(
            "Server certificate has changed. Please re-pair your device."
        ))
    }

    @Test func missingPinRefusalRoutesToCertPath() {
        let error = WebSocketTransportError.missingCertificatePin(host: "10.0.0.1")
        #expect(ConnectionFailureView.isCertificateMismatchMessage(error.localizedDescription))
    }

    @Test func genericFailuresDoNotRouteToCertPath() {
        #expect(!ConnectionFailureView.isCertificateMismatchMessage(
            "Connection to 192.168.1.42 timed out"
        ))
        #expect(!ConnectionFailureView.isCertificateMismatchMessage(
            "The server at 192.168.1.42:5179 is not responding."
        ))
    }

    // MARK: - Auto-retry decision

    @Test func shouldAutoRetryOnlyForOrdinaryAutomaticFailures() {
        #expect(ConnectionFailureView.shouldAutoRetry(
            retryPolicy: .automaticConnection,
            isCertMismatch: false
        ))
        #expect(!ConnectionFailureView.shouldAutoRetry(
            retryPolicy: .automaticConnection,
            isCertMismatch: true
        ))
        #expect(!ConnectionFailureView.shouldAutoRetry(
            retryPolicy: .manualLogOff,
            isCertMismatch: false
        ))
        #expect(!ConnectionFailureView.shouldAutoRetry(
            retryPolicy: .manualLogOff,
            isCertMismatch: true
        ))
    }

    @Test func retryBackoffIsExponentialAndCapped() {
        #expect(ConnectionFailureView.retryBackoff(attempt: 1) == .seconds(2))
        #expect(ConnectionFailureView.retryBackoff(attempt: 2) == .seconds(4))
        #expect(ConnectionFailureView.retryBackoff(attempt: 4) == .seconds(16))
        #expect(ConnectionFailureView.retryBackoff(attempt: 5) == .seconds(30))
        #expect(ConnectionFailureView.retryBackoff(attempt: 10) == .seconds(30))
    }

    // MARK: - Auto-retry dial target (window model v2)

    private static func makeConnection(port: Int) -> StoredConnection {
        StoredConnection(
            server: PairedServer(
                hosts: ["10.0.0.1"],
                port: port,
                name: "daemon-\(port)",
                pairedAt: Date()
            ),
            token: "tok-\(port)"
        )
    }

    @Test func autoRetryDialsWindowBoundRecordNotAnotherSaved() {
        let lastUsed = Self.makeConnection(port: 1)
        let bound = Self.makeConnection(port: 2)

        let result = ConnectionFailureView.autoRetryConnection(
            connections: [lastUsed, bound],
            windowConnectionID: bound.id
        )

        #expect(result?.id == bound.id)
    }

    @Test func autoRetryHasNoTargetWhenBoundRecordDeleted() {
        let survivor = Self.makeConnection(port: 1)

        let result = ConnectionFailureView.autoRetryConnection(
            connections: [survivor],
            windowConnectionID: UUID()
        )

        #expect(result == nil)
    }

    @Test func autoRetryHasNoTargetInUnboundWindow() {
        let saved = Self.makeConnection(port: 1)

        #expect(ConnectionFailureView.autoRetryConnection(
            connections: [saved],
            windowConnectionID: nil
        ) == nil)
    }
}
