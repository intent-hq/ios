import Foundation

nonisolated struct HostCertMismatch: Equatable, Hashable, Sendable {
    let host: String
    let fingerprint: String
}

nonisolated enum WebSocketTransportError: LocalizedError, Sendable {
    case certificateMismatch(host: String, fingerprint: String)
    case certificateMismatches(mismatches: [HostCertMismatch])
    case disconnected(host: String, code: Int, reason: String)
    case failed(host: String, message: String,
                diagnosticFailure: DiagnosticFailure = DiagnosticFailure(origin: .transport, classification: .transportUnknown))
    case invalidURL(host: String)
    case missingCertificatePin(host: String)
    case timedOut(host: String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let host):
            "“\(host)” isn’t a valid address. Check it, then try again."
        case .missingCertificatePin(let host):
            "No trusted certificate is saved for \(UserFacingErrorText.displayHost(host)). "
                + "Pair this device again to connect securely."
        case .timedOut(let host):
            UserFacingErrorText.timedOut(host: host)
        case let .failed(host, _, _), let .disconnected(host, _, _):
            UserFacingErrorText.connection(host: host, failure: TransportDiagnosticFailure.classify(self))
        case let .certificateMismatch(host, fingerprint):
            Self.mismatchText(hosts: [host]) + " New fingerprint: \(fingerprint)."
        case .certificateMismatches(let mismatches):
            Self.mismatchText(hosts: mismatches.map(\.host)) + " New fingerprints: "
                + mismatches.map { "\($0.host) \($0.fingerprint)" }.joined(separator: ", ") + "."
        }
    }

    private static func mismatchText(hosts: [String]) -> String {
        let names = hosts.map(UserFacingErrorText.displayHost).joined(separator: ", ")
        return "The security certificate for \(names) changed, so Intent didn’t connect. "
            + "If Intent was reinstalled or reset on that computer, pair this device again."
    }

    var isCertificateMismatch: Bool {
        switch self {
        case .certificateMismatch, .certificateMismatches: true
        default: false
        }
    }

    var isMissingCertificatePin: Bool {
        if case .missingCertificatePin = self { return true }
        return false
    }

    func relabeled(host: String) -> Self {
        switch self {
        case .certificateMismatch(_, let fingerprint):
            .certificateMismatch(host: host, fingerprint: fingerprint)
        case .invalidURL:
            .invalidURL(host: host)
        case .missingCertificatePin:
            .missingCertificatePin(host: host)
        case .timedOut:
            .timedOut(host: host)
        case let .failed(_, message, failure):
            .failed(host: host, message: message, diagnosticFailure: failure)
        case let .disconnected(_, code, reason):
            .disconnected(host: host, code: code, reason: reason)
        case .certificateMismatches:
            self
        }
    }
}
