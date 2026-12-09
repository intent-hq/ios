import Foundation

nonisolated enum UserFacingErrorText {
    static let hostComputer = "the computer running Intent"

    private enum RPCCode {
        static let invalidRequest = -32_600
        static let methodNotFound = -32_601
        static let invalidParams = -32_602
        static let parseError = -32_700
    }

    private enum HTTPStatus {
        static let unauthorized = 401
        static let forbidden = 403
        static let notFound = 404
        static let tooManyRequests = 429
        static let serverErrors = 500...599
    }

    static func remote(message: String, code: Int?, dataCode: String?) -> String {
        if let known = dataCode.flatMap(knownDataCodeText) { return known }
        let peeled = peelWrappers(message)
        let text = EmbeddedError(peeledText: peeled).humanText(peeledText: peeled, fallback: nil) ?? peeled
        if let status = httpStatusText(in: text) { return status }
        if isProtocolBoilerplate(text) { return protocolText(code: code) }
        return sentence(text)
    }

    static func connection(host: String, failure: DiagnosticFailure) -> String {
        networkText(host: host, code: failure.code)
            ?? classificationText(host: host, classification: failure.classification)
    }

    private static func networkText(host: String, code: DiagnosticFailure.Code) -> String? {
        let place = displayHost(host)
        switch code {
        case .connectionRefused:
            return "Intent isn’t accepting connections at \(place). Make sure Intent is open on that computer."
        case .timedOut:
            return timedOut(host: host)
        case .unreachable:
            return "Couldn’t reach \(place). Make sure this device and \(hostComputer) are both online."
        case .dns:
            return "Couldn’t find \(place) on the network. Check the address and this device’s connection."
        case .tls:
            return "Couldn’t make a secure connection to \(place). If this keeps happening, pair this device again."
        case .connectionReset, .abnormalClose, .goingAway:
            return dropped(host: host)
        default:
            return nil
        }
    }

    private static func classificationText(host: String, classification: DiagnosticFailure.Classification) -> String {
        let place = displayHost(host)
        switch classification {
        case .connectionClosed, .notConnected:
            return dropped(host: host)
        case .requestTimeout:
            return timedOut(host: host)
        case .noCertificate:
            return "Intent didn’t connect because \(place) didn’t offer a security certificate. "
                + "Check that the address belongs to \(hostComputer)."
        case .httpFailure:
            return "The connection was refused by \(place). Check the address and port. "
                + "If they’re right, pair this device again."
        case .malformedResponse:
            return "Couldn’t set up a connection with \(place). Check the address and port, "
                + "and make sure Intent is up to date on that computer."
        case .encodingFailed:
            return "Intent couldn’t send this request. Try again."
        case .unavailable:
            return "Secure tunnels aren’t available on this device, so Intent can’t reach \(place)."
        default:
            return "Couldn’t connect to \(place). Try again."
        }
    }

    static func timedOut(host: String) -> String {
        "Intent didn’t hear back from \(displayHost(host)) in time. Make sure that computer is awake and online."
    }

    static func dropped(host: String) -> String {
        "The connection to \(displayHost(host)) dropped. Try again."
    }

    static func displayHost(_ host: String) -> String {
        host == ConnectionManager.tunnelCandidateLabel || host.isEmpty ? hostComputer : host
    }

    static func peelWrappers(_ text: String) -> String {
        var remainder = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        let prefix = #/^\s*(?:internal error|session/prompt failed|json-rpc error\s*-?\d+|api error)\s*:\s*/#.ignoresCase()
        while let match = remainder.prefixMatch(of: prefix), !match.output.isEmpty {
            remainder = remainder[match.range.upperBound...]
        }
        return remainder.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func sentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return trimmed }
        let capitalizedText = capitalized(trimmed)
        return last.isLetter || last.isNumber ? capitalizedText + "." : capitalizedText
    }

    private static func capitalized(_ text: String) -> String {
        guard let first = text.first, first.isLowercase else { return text }
        return first.uppercased() + text.dropFirst()
    }

    private static func knownDataCodeText(_ code: String) -> String? {
        switch code {
        case "not-found": "This was deleted or moved on \(hostComputer)."
        case "access-revoked": "Your access to this computer was removed."
        case "rate-limited": "Too many requests. Wait a moment, then try again."
        case "source-control-unauthorized":
            "Your GitHub or GitLab account needs to be reconnected on \(hostComputer)."
        case "github-unreachable":
            "\(capitalized(hostComputer)) couldn’t reach GitHub. Check that computer’s internet connection, then try again."
        default: nil
        }
    }

    private static func isProtocolBoilerplate(_ text: String) -> Bool {
        let normalized = text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        return [
            "", "internal error", "unknown error", "server error", "invalid params", "invalid request",
            "method not found", "parse error", "error"
        ].contains(normalized)
    }

    private static func protocolText(code: Int?) -> String {
        switch code {
        case RPCCode.methodNotFound:
            "This needs a newer version of Intent on \(hostComputer). Update Intent there, then try again."
        case RPCCode.invalidParams, RPCCode.invalidRequest, RPCCode.parseError:
            "\(capitalized(hostComputer)) didn’t accept this request. Updating Intent on both devices may fix it."
        default:
            "Something went wrong on \(hostComputer). Try again."
        }
    }

    private static func httpStatusText(in text: String) -> String? {
        let pattern = #/(?<service>[a-z][a-z ]*?)\s+api error\s*:?\s*(?<status>[1-5]\d\d)\b/#.ignoresCase()
        guard let match = text.firstMatch(of: pattern), let status = Int(match.output.status) else { return nil }
        let service = serviceName(String(match.output.service))
        switch status {
        case HTTPStatus.unauthorized, HTTPStatus.forbidden:
            return "\(service) rejected the request. Reconnect your account on \(hostComputer), then try again."
        case HTTPStatus.notFound:
            return "\(service) couldn’t find what was requested. It may have been deleted or renamed."
        case HTTPStatus.tooManyRequests:
            return "\(service) is limiting requests right now. Wait a moment, then try again."
        case HTTPStatus.serverErrors:
            return "\(service) is having problems right now. Try again in a few minutes."
        default:
            return nil
        }
    }

    private static func serviceName(_ raw: String) -> String {
        let lowered = raw.lowercased()
        if lowered.contains("github") { return "GitHub" }
        if lowered.contains("gitlab") { return "GitLab" }
        if lowered.contains("source control") { return "Your Git host" }
        return "The service"
    }
}
