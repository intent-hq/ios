import Foundation
import UserNotifications

@MainActor
protocol LocalNotificationCenter: AnyObject {
    var delegate: (any UNUserNotificationCenterDelegate)? { get set }

    func getAuthorizationStatus(
        completionHandler: @escaping @MainActor @Sendable (UNAuthorizationStatus) -> Void
    )
    func requestAuthorization(
        options: UNAuthorizationOptions,
        completionHandler: @escaping @Sendable (Bool, (any Error)?) -> Void
    )
    func add(
        _ request: UNNotificationRequest,
        withCompletionHandler completionHandler: (@Sendable ((any Error)?) -> Void)?
    )
    func removeDeliveredNotifications(withIdentifiers identifiers: [String])
    func soundIsEnabled() async -> Bool
}

@MainActor
private final class SystemLocalNotificationCenter: LocalNotificationCenter {
    private let center = UNUserNotificationCenter.current()

    var delegate: (any UNUserNotificationCenterDelegate)? {
        get { center.delegate }
        set { center.delegate = newValue }
    }

    func getAuthorizationStatus(
        completionHandler: @escaping @MainActor @Sendable (UNAuthorizationStatus) -> Void
    ) {
        center.getNotificationSettings { settings in
            let status = settings.authorizationStatus
            Task { @MainActor in
                completionHandler(status)
            }
        }
    }

    func requestAuthorization(
        options: UNAuthorizationOptions,
        completionHandler: @escaping @Sendable (Bool, (any Error)?) -> Void
    ) {
        center.requestAuthorization(options: options, completionHandler: completionHandler)
    }

    func add(
        _ request: UNNotificationRequest,
        withCompletionHandler completionHandler: (@Sendable ((any Error)?) -> Void)?
    ) {
        center.add(request, withCompletionHandler: completionHandler)
    }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    func soundIsEnabled() async -> Bool {
        let settings = await center.notificationSettings()
        return settings.soundSetting == .enabled
    }
}

enum AgentNotificationKind: String, Equatable, Sendable {
    case blocker
    case completed
    case discussion
    case needsAttention = "needs_attention"
    case question

    var accessibilityActionDescription: String {
        switch self {
        case .blocker: "reported a blocker"
        case .completed: "completed"
        case .discussion: "requested a discussion"
        case .needsAttention: "needs your input"
        case .question: "asked a question"
        }
    }

    func notificationBody(workspaceName: String, reason: String? = nil) -> String {
        let trimmedReason = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyReason = trimmedReason.flatMap { $0.isEmpty ? nil : $0 }
        switch self {
        case .blocker:
            if let nonEmptyReason { return "Blocker in \(workspaceName): \(nonEmptyReason)" }
            return "Reported a blocker in \(workspaceName)"
        case .completed:
            return "Finished in \(workspaceName)"
        case .discussion:
            if let nonEmptyReason { return "Discussion in \(workspaceName): \(nonEmptyReason)" }
            return "Requested a discussion in \(workspaceName)"
        case .needsAttention:
            return "Needs your input in \(workspaceName)"
        case .question:
            return "Asked a question in \(workspaceName)"
        }
    }
}

struct AgentNotificationRequest: Equatable, Sendable {
    let kind: AgentNotificationKind
    let agentId: String
    let workspaceId: String
    let agentName: String
    let workspaceName: String
    let connectionId: UUID
    let reason: String?
    let foregroundPresentationHandled: Bool

    init(
        kind: AgentNotificationKind,
        agentId: String,
        workspaceId: String,
        agentName: String,
        workspaceName: String,
        connectionId: UUID,
        reason: String? = nil,
        foregroundPresentationHandled: Bool = false
    ) {
        self.kind = kind
        self.agentId = agentId
        self.workspaceId = workspaceId
        self.agentName = agentName
        self.workspaceName = workspaceName
        self.connectionId = connectionId
        self.reason = reason
        self.foregroundPresentationHandled = foregroundPresentationHandled
    }
}

@MainActor
final class LocalNotificationService: NSObject {
    struct Response: Equatable, Sendable {
        let actionIdentifier: String
        let agentId: String?
        let workspaceId: String?
        let agentName: String?
        let connectionId: UUID?
        let foregroundPresentationHandled: Bool
        let kind: AgentNotificationKind
        let isUnsupportedRemoteKind: Bool
    }

    static let shared = LocalNotificationService()

    var onWillPresentNotification: ((Response) -> UNNotificationPresentationOptions)?
    var onNotificationResponse: ((Response) -> Void)?
    var onAuthorized: (() -> Void)?

    private let center: any LocalNotificationCenter
    private let soundPolicy: NotificationSoundPolicy
    private let playForegroundSound: () async -> Void
    private(set) var foregroundSoundTask: Task<Void, Never>?

    init(
        center: any LocalNotificationCenter = SystemLocalNotificationCenter(),
        playForegroundSound: @escaping () async -> Void = { await NotificationChime.playForegroundSound() },
        outputVolume: @escaping () -> Float = NotificationSoundPolicy.system.outputVolume
    ) {
        self.center = center
        soundPolicy = NotificationSoundPolicy(outputVolume: outputVolume) {
            await center.soundIsEnabled()
        }
        self.playForegroundSound = playForegroundSound
        super.init()
        center.delegate = self
    }

    func requestAuthorizationIfNeeded() {
        center.getAuthorizationStatus { [weak self] status in
            switch status {
            case .notDetermined:
                self?.center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    guard granted else { return }
                    Task { @MainActor in self?.onAuthorized?() }
                }
            case .denied:
                return
            default:
                self?.onAuthorized?()
            }
        }
    }

    func postAgentIdleNotification(
        agentId: String,
        workspaceId: String,
        agentName: String,
        workspaceName: String,
        connectionId: UUID,
        foregroundPresentationHandled: Bool = false
    ) {
        postAgentNotification(AgentNotificationRequest(
            kind: .completed,
            agentId: agentId,
            workspaceId: workspaceId,
            agentName: agentName,
            workspaceName: workspaceName,
            connectionId: connectionId,
            foregroundPresentationHandled: foregroundPresentationHandled
        ))
    }

    func postAgentNotification(_ request: AgentNotificationRequest) {
        let content = UNMutableNotificationContent()
        content.title = request.agentName
        content.body = request.kind.notificationBody(
            workspaceName: request.workspaceName,
            reason: request.reason
        )
        content.sound = soundPolicy.scheduledNotificationPlaysSound() ? .default : nil
        content.interruptionLevel = .active
        content.userInfo = [
            "agentId": request.agentId,
            "workspaceId": request.workspaceId,
            "agentName": request.agentName,
            "connectionId": request.connectionId.uuidString,
            "kind": request.kind.rawValue,
            "foregroundPresentationHandled": request.foregroundPresentationHandled
        ]

        let notificationRequest = UNNotificationRequest(
            identifier: Self.notificationIdentifier(
                forAgentId: request.agentId,
                connectionId: request.connectionId
            ),
            content: content,
            trigger: nil
        )
        center.add(notificationRequest, withCompletionHandler: nil)
    }

    func removeDeliveredNotifications(forAgentId agentId: String, connectionId: UUID) {
        center.removeDeliveredNotifications(
            withIdentifiers: [
                Self.notificationIdentifier(
                    forAgentId: agentId,
                    connectionId: connectionId
                )
            ]
        )
    }

    nonisolated static func notificationIdentifier(
        forAgentId agentId: String,
        connectionId: UUID
    ) -> String {
        "agent-idle-\(connectionId.uuidString)-\(agentId)"
    }

    nonisolated static func response(
        actionIdentifier: String,
        userInfo: [AnyHashable: Any]
    ) -> Response {
        let rawKind = userInfo["kind"] as? String
        let kind: AgentNotificationKind
        let isUnsupportedRemoteKind: Bool
        switch rawKind {
        case nil, "completed", "done":
            kind = .completed
            isUnsupportedRemoteKind = false
        case "question":
            kind = .question
            isUnsupportedRemoteKind = false
        case "blocker":
            kind = .blocker
            isUnsupportedRemoteKind = false
        case "discussion":
            kind = .discussion
            isUnsupportedRemoteKind = false
        case "needs_attention":
            kind = .needsAttention
            isUnsupportedRemoteKind = false
        default:
            kind = .completed
            isUnsupportedRemoteKind = true
        }
        return Response(
            actionIdentifier: actionIdentifier,
            agentId: userInfo["agentId"] as? String,
            workspaceId: userInfo["workspaceId"] as? String,
            agentName: userInfo["agentName"] as? String,
            connectionId: (userInfo["connectionId"] as? String).flatMap(UUID.init(uuidString:)),
            foregroundPresentationHandled: userInfo["foregroundPresentationHandled"] as? Bool ?? false,
            kind: kind,
            isUnsupportedRemoteKind: isUnsupportedRemoteKind
        )
    }

    nonisolated func deliverForegroundNotification(
        _ response: Response,
        completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        Task { @MainActor [weak self] in
            var options = self?.onWillPresentNotification?(response) ?? []
            let requestsSound = options.contains(.sound)
            options.remove(.sound)
            completionHandler(options)
            guard let self else { return }
            let soundPolicy = soundPolicy
            let playForegroundSound = playForegroundSound
            foregroundSoundTask = Task {
                if await soundPolicy.foregroundBannerPlaysSound(requested: requestsSound) {
                    await playForegroundSound()
                }
            }
        }
    }

    nonisolated func deliverNotificationResponse(
        _ response: Response,
        completionHandler: @escaping @Sendable () -> Void
    ) {
        Task { @MainActor [weak self] in
            self?.onNotificationResponse?(response)
            completionHandler()
        }
    }
}

extension LocalNotificationService: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler:
            @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        let forwardedResponse = Self.response(
            actionIdentifier: UNNotificationDefaultActionIdentifier,
            userInfo: notification.request.content.userInfo
        )
        deliverForegroundNotification(
            forwardedResponse,
            completionHandler: completionHandler
        )
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        let forwardedResponse = Self.response(
            actionIdentifier: response.actionIdentifier,
            userInfo: userInfo
        )
        deliverNotificationResponse(
            forwardedResponse,
            completionHandler: completionHandler
        )
    }
}
