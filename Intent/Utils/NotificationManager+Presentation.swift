import Foundation
import SwiftUI

extension NotificationManager {
    // MARK: - Window visibility (connection-scoped)

    func conversationOpened(agentId: String, connectionId: UUID) {
        openAgentIds[connectionId, default: [:]][agentId, default: 0] += 1
        localNotificationService.removeDeliveredNotifications(
            forAgentId: agentId,
            connectionId: connectionId
        )
    }

    func conversationClosed(agentId: String, connectionId: UUID) {
        decrement(&openAgentIds, id: agentId, connectionId: connectionId)
    }

    func workspaceOpened(workspaceId: String, connectionId: UUID) {
        openWorkspaceIds[connectionId, default: [:]][workspaceId, default: 0] += 1
    }

    func workspaceClosed(workspaceId: String, connectionId: UUID) {
        decrement(&openWorkspaceIds, id: workspaceId, connectionId: connectionId)
    }

    private func decrement(
        _ counts: inout [UUID: [String: Int]],
        id: String,
        connectionId: UUID
    ) {
        guard let count = counts[connectionId]?[id] else { return }
        counts[connectionId]?[id] = count > 1 ? count - 1 : nil
    }

    private func isAgentOpen(_ agentId: String, connectionId: UUID) -> Bool {
        (openAgentIds[connectionId]?[agentId] ?? 0) > 0
    }

    private func isWorkspaceOpen(_ workspaceId: String, connectionId: UUID) -> Bool {
        (openWorkspaceIds[connectionId]?[workspaceId] ?? 0) > 0
    }

    struct AlertPresentation {
        let kind: AgentNotificationKind
        let agentId: String
        let workspaceId: String
        let agentName: String
        let connectionId: UUID
        let sourceBackendID: BackendID?
        let reason: String?

        init(
            kind: AgentNotificationKind,
            agentId: String,
            workspaceId: String,
            agentName: String,
            connectionId: UUID,
            sourceBackendID: BackendID? = nil,
            reason: String? = nil
        ) {
            self.kind = kind
            self.agentId = agentId
            self.workspaceId = workspaceId
            self.agentName = agentName
            self.connectionId = connectionId
            self.sourceBackendID = sourceBackendID
            self.reason = reason
        }
    }

    // MARK: - Alert presentation

    func presentIdleAlert(
        agentId: String,
        workspaceId: String,
        agentName: String,
        connectionId: UUID,
        sourceBackendID: BackendID?
    ) {
        presentAlert(AlertPresentation(
            kind: .completed,
            agentId: agentId,
            workspaceId: workspaceId,
            agentName: agentName,
            connectionId: connectionId,
            sourceBackendID: sourceBackendID
        ))
    }

    func presentAlert(_ alert: AlertPresentation) {
        guard sourceStillCurrent(alert.sourceBackendID, connectionId: alert.connectionId) else { return }
        guard !relayDeliversAlerts(alert.connectionId) else { return }
        let workspaceName = workspaceStore(for: alert.sourceBackendID).workspaces
            .first { $0.id == alert.workspaceId }?.title ?? "Workspace"

        let isForeground = applicationState() == .active
        if isForeground {
            guard presentForegroundAlert(
                alert,
                workspaceName: workspaceName
            ) else { return }
            guard !windowEmitsFeedbackSound else { return }
        }

        localNotificationService.postAgentNotification(AgentNotificationRequest(
            kind: alert.kind,
            agentId: alert.agentId,
            workspaceId: alert.workspaceId,
            agentName: alert.agentName,
            workspaceName: workspaceName,
            connectionId: alert.connectionId,
            reason: alert.reason,
            foregroundPresentationHandled: isForeground
        ))
    }

    @discardableResult
    func presentForegroundAlert(
        _ alert: AlertPresentation,
        workspaceName: String? = nil
    ) -> Bool {
        let sourceBackendID = BackendID(alert.connectionId)
        guard canPresentForegroundAlert(connectionId: alert.connectionId) else { return false }
        let workspaceName = workspaceName ?? workspaceStore(for: sourceBackendID).workspaces
            .first { $0.id == alert.workspaceId }?.title ?? "Workspace"
        if isAgentOpen(alert.agentId, connectionId: alert.connectionId) {
            playFeedback(source: sourceBackendID, workspaceId: alert.workspaceId)
        } else if isWorkspaceOpen(alert.workspaceId, connectionId: alert.connectionId) {
            playFeedback(source: sourceBackendID, workspaceId: alert.workspaceId)
        } else {
            playFeedback(source: sourceBackendID, workspaceId: alert.workspaceId)
            showToast(ToastInfo(
                agentId: alert.agentId,
                workspaceId: alert.workspaceId,
                agentName: alert.agentName,
                workspaceName: workspaceName,
                sourceBackendID: sourceBackendID,
                kind: alert.kind
            ))
        }
        return true
    }

    func canPresentForegroundAlert(connectionId: UUID) -> Bool {
        Self.alertPresents(
            source: BackendID(connectionId),
            registeredBackends: Set(agentSelectionHandlers.keys),
            supportsMultipleWindows: supportsMultipleWindows
        )
    }

    private func playFeedback(source: BackendID, workspaceId: String) {
        if let cueCenter = observedSessions[source]?.session.attentionCueCenter,
           !cueCenter.noteAlertChimeWillPlay(workspaceId: workspaceId) {
            return
        }
        if windowEmitsFeedbackSound {
            windowFeedbackEvent = FeedbackEvent(sourceBackendID: source)
        } else {
            presentFeedback()
        }
    }

    private func showToast(_ toast: ToastInfo) {
        dismissTask?.cancel()

        withAnimation(.spring(
            response: Constants.Notification.presentationSpringResponse,
            dampingFraction: Constants.Notification.presentationSpringDamping
        )) {
            currentToast = toast
        }

        dismissTask = Task { @MainActor in
            try? await Task.sleep(for: Constants.Notification.displayDuration)
            guard !Task.isCancelled else { return }
            dismissToast()
        }
    }

    func dismissToast() {
        dismissTask?.cancel()
        withAnimation(.easeOut(duration: Constants.Notification.dismissalAnimationDuration)) {
            currentToast = nil
        }
    }
}
