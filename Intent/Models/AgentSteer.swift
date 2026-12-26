import Foundation

nonisolated enum AgentSteerSupport: Equatable, Sendable {
    case supported
    case unsupported
}

nonisolated enum MessageSendPriority: String, Equatable, Sendable {
    case normal
    case steer

    func apply(to params: inout [String: Any]) {
        if self == .steer { params["priority"] = rawValue }
    }
}

nonisolated enum QueuedMessageSendMode: String, Equatable, Sendable {
    case interrupt
    case steer

    func apply(to params: inout [String: Any]) {
        if self == .steer { params["mode"] = rawValue }
    }
}

nonisolated enum SteerByDefaultPreference {
    static let key = "conversation.steerByDefault"
    static let defaultValue = true

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: key) != nil else { return defaultValue }
        return defaults.bool(forKey: key)
    }
}

nonisolated enum AgentSteerPolicy {
    static func canSteer(
        serverSupportsSteer: Bool,
        agentSteerSupport: AgentSteerSupport,
        isStreaming: Bool
    ) -> Bool {
        serverSupportsSteer && agentSteerSupport == .supported && isStreaming
    }

    static func defaultPriority(canSteer: Bool, steerByDefault: Bool) -> MessageSendPriority {
        canSteer && steerByDefault ? .steer : .normal
    }

    static func alternatePriority(canSteer: Bool, steerByDefault: Bool) -> MessageSendPriority {
        canSteer && !steerByDefault ? .steer : .normal
    }
}
