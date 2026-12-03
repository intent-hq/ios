#if os(iOS)
import ActivityKit
import Foundation

nonisolated struct LiveActivityRecord: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case active
        case dismissed
        case ended
        case pending
        case stale

        var isLive: Bool {
            switch self {
            case .active, .pending, .stale: true
            case .dismissed, .ended: false
            }
        }
    }

    let id: String
    let state: State
    let updatedAt: Double
    let pushToken: String?

    init(id: String, state: State, updatedAt: Double, pushToken: String? = nil) {
        self.id = id
        self.state = state
        self.updatedAt = updatedAt
        self.pushToken = pushToken
    }

    init(_ activity: Activity<AgentActivityAttributes>) {
        let mappedState: State = switch activity.activityState {
        case .active: .active
        case .dismissed: .dismissed
        case .ended: .ended
        case .pending: .pending
        case .stale: .stale
        @unknown default: .ended
        }
        self.init(
            id: activity.id,
            state: mappedState,
            updatedAt: activity.content.state.updatedAt,
            pushToken: activity.pushToken?.hexString
        )
    }
}

nonisolated struct LiveActivityReconcilePlan: Equatable, Sendable {
    let kept: LiveActivityRecord?
    let toEnd: [String]
}

nonisolated enum LiveActivityReconciler {
    private static let activeStateRank = 3
    private static let staleStateRank = 2
    private static let pendingStateRank = 1
    private static let inactiveStateRank = 0

    static func reconcile(
        _ activities: [LiveActivityRecord],
        preferredID: String? = nil,
        keepEnded: Bool = false,
        retiredIDs: Set<String> = []
    ) -> LiveActivityReconcilePlan {
        let visible = activities.filter { $0.state != .dismissed }
        let candidates = visible.filter { !retiredIDs.contains($0.id) }
        let live = candidates.filter(\.state.isLive)

        let kept: LiveActivityRecord?
        if let preferredID, let preferred = live.first(where: { $0.id == preferredID }) {
            kept = preferred
        } else if !live.isEmpty {
            kept = live.max(by: Self.isOlder)
        } else if keepEnded {
            kept = candidates.max(by: Self.isOlder)
        } else {
            kept = nil
        }

        let toEnd = visible.compactMap { $0.id == kept?.id ? nil : $0.id }
        return LiveActivityReconcilePlan(kept: kept, toEnd: toEnd)
    }

    static func currentRecords() -> [LiveActivityRecord] {
        Activity<AgentActivityAttributes>.activities.map(LiveActivityRecord.init)
    }

    static func end(ids: [String]) async {
        guard !ids.isEmpty else { return }
        let targets = Set(ids)
        for activity in Activity<AgentActivityAttributes>.activities where targets.contains(activity.id) {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    static func endAll() async {
        for activity in Activity<AgentActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private static func isOlder(_ lhs: LiveActivityRecord, _ rhs: LiveActivityRecord) -> Bool {
        if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt < rhs.updatedAt }
        let lhsRank = Self.stateRank(lhs.state)
        let rhsRank = Self.stateRank(rhs.state)
        if lhsRank != rhsRank { return lhsRank < rhsRank }
        if (lhs.pushToken != nil) != (rhs.pushToken != nil) { return lhs.pushToken == nil }
        return lhs.id < rhs.id
    }

    private static func stateRank(_ state: LiveActivityRecord.State) -> Int {
        switch state {
        case .active: Self.activeStateRank
        case .stale: Self.staleStateRank
        case .pending: Self.pendingStateRank
        case .ended, .dismissed: Self.inactiveStateRank
        }
    }
}

nonisolated enum LiveActivityTokenReport: Equatable, Sendable {
    case ended
    case token(String)

    var payload: String? {
        switch self {
        case .ended: nil
        case .token(let hex): hex
        }
    }
}

nonisolated struct LiveActivityTokenSync: Equatable, Sendable {
    private(set) var desired: LiveActivityTokenReport?
    private(set) var acknowledged: LiveActivityTokenReport?

    var nextReport: LiveActivityTokenReport? {
        guard let desired, desired != acknowledged else { return nil }
        return desired
    }

    @discardableResult
    mutating func reportToken(_ token: String, force: Bool = false) -> Bool {
        let next = LiveActivityTokenReport.token(token)
        if force { acknowledged = nil }
        desired = next
        return nextReport != nil
    }

    @discardableResult
    mutating func reportEnded() -> Bool {
        guard desired != nil || acknowledged != nil else { return false }
        desired = .ended
        return nextReport != nil
    }

    mutating func markAcknowledged(_ report: LiveActivityTokenReport) {
        acknowledged = report
    }

    mutating func reset() {
        desired = nil
        acknowledged = nil
    }
}

extension Data {
    nonisolated var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
#endif
