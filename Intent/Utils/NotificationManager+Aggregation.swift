import Foundation

extension NotificationManager {
    private struct EventEnvelope {
        let fields: [String: Any]
    }

    private struct EventIdentity {
        let agentId: String
        let workspaceId: String
        let connectionId: UUID
    }

    private struct AttentionEventContext {
        let kind: AgentNotificationKind
        let agentId: String
        let workspaceId: String
        let agentName: String
        let reason: String?
        let connectionId: UUID
    }

    private struct IdleEventContext {
        let agentId: String
        let workspaceId: String
        let agentName: String
        let connectionId: UUID
    }

    private struct QuestionEventContext {
        let agentId: String
        let workspaceId: String
        let messageId: String
        let connectionId: UUID
    }

    private enum IncomingNotificationEvent {
        case attention(AttentionEventContext)
        case idle(IdleEventContext)
        case question(QuestionEventContext)
    }

    // MARK: - Cross-session aggregation

    func attachSessionObserver(for session: BackendSession) {
        guard let backendID = session.backendID else { return }
        guard observedSessions[backendID] == nil else { return }
        let handlerId = session.connection.onEvent { [weak self] _, params in
            Task { @MainActor in
                self?.handleEvent(params, from: backendID)
            }
        }
        observedSessions[backendID] = (session, handlerId)
    }

    func detachSessionObserver(for backendID: BackendID) {
        guard let observed = observedSessions.removeValue(forKey: backendID) else { return }
        observed.session.connection.removeEventHandler(id: observed.handlerId)
    }

    func handleEvent(_ params: Any, from sourceBackendID: BackendID?) {
        guard let incoming = incomingNotificationEvent(params, sourceBackendID: sourceBackendID) else { return }

        switch incoming {
        case let .idle(context):
            handleIdleNotification(context, sourceBackendID: sourceBackendID)
        case let .attention(context):
            handleAttentionNotification(context, sourceBackendID: sourceBackendID)
        case let .question(context):
            handleQuestionNotification(context, sourceBackendID: sourceBackendID)
        }
    }

    private func handleIdleNotification(
        _ context: IdleEventContext,
        sourceBackendID: BackendID?
    ) {
        guard !isRecentlyAttentionNotified(agentId: context.agentId, connectionId: context.connectionId) else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let agents = await fetchWorkspaceAgents(
                workspaceId: context.workspaceId,
                from: sourceBackendID
            )
            guard sourceStillCurrent(sourceBackendID, connectionId: context.connectionId),
                  !isWorkspaceArchived(workspaceId: context.workspaceId, sourceBackendID: sourceBackendID),
                  !isRecentlyAttentionNotified(agentId: context.agentId, connectionId: context.connectionId)
            else { return }
            if Self.shouldSuppressIdleAlert(idleAgentId: context.agentId, agentList: agents) {
                AppLog.notifications.debug(
                    "[NotificationManager] Suppressing idle alert — ineligible agent or workspace active"
                )
                return
            }
            presentAlert(AlertPresentation(
                kind: .completed,
                agentId: context.agentId,
                workspaceId: context.workspaceId,
                agentName: context.agentName,
                connectionId: context.connectionId,
                sourceBackendID: sourceBackendID
            ))
        }
    }

    private func handleAttentionNotification(
        _ context: AttentionEventContext,
        sourceBackendID: BackendID?
    ) {
        recordRecentAttentionAlert(agentId: context.agentId, connectionId: context.connectionId)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let agent = await fetchAgentSession(
                agentId: context.agentId,
                workspaceId: context.workspaceId,
                from: sourceBackendID
            )
            guard sourceStillCurrent(sourceBackendID, connectionId: context.connectionId),
                  !isWorkspaceArchived(workspaceId: context.workspaceId, sourceBackendID: sourceBackendID),
                  let agent, agent.isTopLevelNotifiable,
                  matchesPendingAttention(agent, context: context)
            else { return }
            presentAlert(AlertPresentation(
                kind: context.kind,
                agentId: context.agentId,
                workspaceId: context.workspaceId,
                agentName: context.agentName.isEmpty ? agent.name : context.agentName,
                connectionId: context.connectionId,
                sourceBackendID: sourceBackendID,
                reason: agent.attentionRequestReason ?? context.reason
            ))
        }
    }

    private func matchesPendingAttention(
        _ agent: AgentSession,
        context: AttentionEventContext
    ) -> Bool {
        let expectedKind = context.kind == .blocker ? "blocker" : "discussion"
        guard agent.attentionRequestKind?.lowercased() == expectedKind else { return false }
        if let eventReason = context.reason, !eventReason.isEmpty {
            return agent.attentionRequestReason == eventReason
        }
        return true
    }

    private func handleQuestionNotification(
        _ context: QuestionEventContext,
        sourceBackendID: BackendID?
    ) {
        recordRecentAttentionAlert(agentId: context.agentId, connectionId: context.connectionId)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let agent = await fetchAgentSession(
                agentId: context.agentId,
                workspaceId: context.workspaceId,
                from: sourceBackendID
            )
            guard sourceStillCurrent(sourceBackendID, connectionId: context.connectionId),
                  !isWorkspaceArchived(workspaceId: context.workspaceId, sourceBackendID: sourceBackendID),
                  let agent, agent.isTopLevelNotifiable,
                  agent.hasPendingQuestions,
                  agent.pendingQuestionsMessageId == context.messageId
            else { return }
            presentAlert(AlertPresentation(
                kind: .question,
                agentId: context.agentId,
                workspaceId: context.workspaceId,
                agentName: agent.name,
                connectionId: context.connectionId,
                sourceBackendID: sourceBackendID
            ))
        }
    }

    private func incomingNotificationEvent(
        _ params: Any,
        sourceBackendID: BackendID?
    ) -> IncomingNotificationEvent? {
        guard let envelope = unwrappedEvent(params),
              let eventType = envelope.fields["type"] as? String,
              let data = envelope.fields["data"] as? [String: Any],
              let identity = eventIdentity(
                  event: envelope.fields,
                  data: data,
                  sourceBackendID: sourceBackendID
              )
        else { return nil }
        guard !isWorkspaceArchived(workspaceId: identity.workspaceId, sourceBackendID: sourceBackendID) else { return nil }

        switch eventType {
        case "agent:idle":
            return parseIdleEvent(event: envelope.fields, data: data, identity: identity)
        case "agent:attention-requested":
            return parseAttentionEvent(event: envelope.fields, data: data, identity: identity)
        case "agent:updated":
            return parseQuestionEvent(data: data, identity: identity)
        default:
            return nil
        }
    }

    private func eventIdentity(
        event: [String: Any],
        data: [String: Any],
        sourceBackendID: BackendID?
    ) -> EventIdentity? {
        guard let agentId = data["agentId"] as? String,
              let workspaceId = (event["workspaceId"] ?? data["workspaceId"]) as? String
        else { return nil }
        guard let connectionId = sourceBackendID?.connectionID ?? activeConnectionId() else { return nil }
        return EventIdentity(agentId: agentId, workspaceId: workspaceId, connectionId: connectionId)
    }

    private func parseIdleEvent(
        event: [String: Any],
        data: [String: Any],
        identity: EventIdentity
    ) -> IncomingNotificationEvent? {
        guard !Self.shouldSkipIdleEventFastPath(data) else { return nil }
        return .idle(IdleEventContext(
            agentId: identity.agentId,
            workspaceId: identity.workspaceId,
            agentName: Self.resolvedAgentName(event: event, data: data),
            connectionId: identity.connectionId
        ))
    }

    private func parseAttentionEvent(
        event: [String: Any],
        data: [String: Any],
        identity: EventIdentity
    ) -> IncomingNotificationEvent? {
        guard !Self.shouldSkipAttentionEventFastPath(data),
              let rawKind = data["kind"] as? String
        else { return nil }
        let kind: AgentNotificationKind
        switch rawKind {
        case "blocker": kind = .blocker
        case "discussion": kind = .discussion
        default: return nil
        }
        return .attention(AttentionEventContext(
            kind: kind,
            agentId: identity.agentId,
            workspaceId: identity.workspaceId,
            agentName: Self.resolvedAgentName(event: event, data: data),
            reason: data["reason"] as? String,
            connectionId: identity.connectionId
        ))
    }

    private func parseQuestionEvent(
        data: [String: Any],
        identity: EventIdentity
    ) -> IncomingNotificationEvent? {
        guard data["dismissedQuestionsMessageId"] == nil,
              let pendingMessageId = data["pendingQuestionsMessageId"] as? String,
              !pendingMessageId.isEmpty,
              !Self.shouldSkipAttentionEventFastPath(data)
        else { return nil }
        return .question(QuestionEventContext(
            agentId: identity.agentId,
            workspaceId: identity.workspaceId,
            messageId: pendingMessageId,
            connectionId: identity.connectionId
        ))
    }

    nonisolated private static func resolvedAgentName(
        event: [String: Any],
        data: [String: Any]
    ) -> String {
        data["agentName"] as? String
            ?? event["actor"].flatMap { ($0 as? [String: Any])?["name"] as? String }
            ?? "Agent"
    }

    private func unwrappedEvent(_ params: Any) -> EventEnvelope? {
        guard let dict = params as? [String: Any] else { return nil }
        return EventEnvelope(fields: dict["event"] as? [String: Any] ?? dict)
    }

    func sourceStillCurrent(_ sourceBackendID: BackendID?, connectionId: UUID) -> Bool {
        if let sourceBackendID { return observedSessions[sourceBackendID] != nil }
        return activeConnectionId() == connectionId
    }

    func workspaceStore(for sourceBackendID: BackendID?) -> WorkspaceStore {
        guard let sourceBackendID,
              let observed = observedSessions[sourceBackendID] else { return workspaceStore }
        return observed.session.workspaceStore
    }

    private func isWorkspaceArchived(workspaceId: String, sourceBackendID: BackendID?) -> Bool {
        workspaceStore(for: sourceBackendID).workspaces
            .first { $0.id == workspaceId }?.status?.lowercased() == "archived"
    }

    func isKnownSuppressedAgent(agentId: String, workspaceId: String, connectionId: UUID) -> Bool {
        let backendID = BackendID(connectionId)
        guard let session = observedSessions[backendID]?.session else { return false }
        if session.workspaceStore.workspaces.first(where: { $0.id == workspaceId })?.status?.lowercased() == "archived" {
            return true
        }
        let cachedSummary = session.agentSummaries.cached(agentId: agentId)
        if !cachedSummary.isEmpty {
            return Self.isSummaryRowSuppressed(cachedSummary)
        }
        if let cachedDetail = session.agentDetails.cached(agentId: agentId)?.values,
           let parsed = AgentSession.parseAgent(cachedDetail) {
            return !parsed.isTopLevelNotifiable
        }
        if let summaryAgent = session.workspaceStore.workspaces
            .first(where: { $0.id == workspaceId })?
            .agentSummaryAgents.first(where: { $0.id == agentId }) {
            return summaryAgent.notificationsMuted || !summaryAgent.isTopLevel
        }
        return false
    }

    nonisolated private static func isSummaryRowSuppressed(_ row: [String: Any]) -> Bool {
        guard !row.isEmpty else { return false }
        let metadata = row["metadata"] as? [String: Any]
        if row["notificationsMuted"] as? Bool == true || metadata?["notificationsMuted"] as? Bool == true {
            return true
        }
        if let parent = row["parentAgentId"] as? String, !parent.isEmpty { return true }
        if let creator = metadata?["createdByAgentId"] as? String, !creator.isEmpty { return true }
        if row["isBackground"] as? Bool == true || metadata?["isBackground"] as? Bool == true { return true }
        if let retiredAt = row["retiredAt"] as? String, !retiredAt.isEmpty { return true }
        if (row["status"] as? String)?.lowercased() == "deleted" { return true }
        return false
    }

    private func recentAttentionKey(agentId: String, connectionId: UUID) -> String {
        "\(connectionId.uuidString)/\(agentId)"
    }

    private func recordRecentAttentionAlert(agentId: String, connectionId: UUID) {
        let timestamp = now()
        pruneRecentAttentionAlerts(asOf: timestamp)
        recentAttentionAlerts[recentAttentionKey(agentId: agentId, connectionId: connectionId)] = timestamp
    }

    private func isRecentlyAttentionNotified(agentId: String, connectionId: UUID) -> Bool {
        let timestamp = now()
        pruneRecentAttentionAlerts(asOf: timestamp)
        guard let alertAt = recentAttentionAlerts[recentAttentionKey(agentId: agentId, connectionId: connectionId)] else {
            return false
        }
        return timestamp.timeIntervalSince(alertAt) < Self.attentionIdleDedupInterval
    }

    private func pruneRecentAttentionAlerts(asOf timestamp: Date) {
        recentAttentionAlerts = recentAttentionAlerts.filter { _, alertAt in
            timestamp.timeIntervalSince(alertAt) < Self.attentionIdleDedupInterval
        }
    }

    nonisolated static func shouldSkipAttentionEventFastPath(_ data: [String: Any]) -> Bool {
        if data["workspaceArchived"] as? Bool ?? false { return true }
        if data["isBackground"] as? Bool ?? false { return true }
        if data["notificationsMuted"] as? Bool ?? false { return true }
        if let parentId = data["parentAgentId"] as? String, !parentId.isEmpty { return true }
        return false
    }

    nonisolated static func shouldSkipIdleEventFastPath(_ data: [String: Any]) -> Bool {
        if shouldSkipAttentionEventFastPath(data) { return true }
        if data["isWaitingForOtherAgents"] as? Bool ?? false { return true }
        if let waitingIds = data["waitingForAgentIds"] as? [String], !waitingIds.isEmpty { return true }
        if let hooks = data["waitingOnHooks"] as? [Any], !hooks.isEmpty { return true }
        if let monitors = data["waitingOnPrMonitors"] as? [Any], !monitors.isEmpty { return true }
        if let scripts = data["waitingOnScriptMonitors"] as? [Any], !scripts.isEmpty { return true }
        return false
    }

    static func shouldSuppressIdleAlert(idleAgentId: String, agentList: AgentListFetchResult) -> Bool {
        guard case let .sessions(agents) = agentList else { return true }
        guard let idleAgent = agents.first(where: { $0.id == idleAgentId }) else { return true }
        if !idleAgent.isTopLevelNotifiable || idleAgent.isWaitingForWork { return true }
        return agents.contains { agent in
            agent.id != idleAgentId && agent.isActive && agent.isTopLevelNotifiable
        }
    }

    private func connectionForSource(_ sourceBackendID: BackendID?) -> ConnectionManagerRouting? {
        if let sourceBackendID {
            return observedSessions[sourceBackendID]?.session.connection
        }
        return connection
    }

    private func fetchAgentSession(
        agentId: String,
        workspaceId: String,
        from sourceBackendID: BackendID?
    ) async -> AgentSession? {
        guard let sourceConnection = connectionForSource(sourceBackendID) else { return nil }
        do {
            let result = try await sourceConnection.request(
                "agent.get",
                params: ["agentId": agentId, "workspaceId": workspaceId]
            )
            if let dict = result as? [String: Any],
               let row = dict["agent"] as? [String: Any] {
                return AgentSession.parseAgent(row)
            }
            return nil
        } catch {
            AppLog.notifications.warning("[NotificationManager] agent.get failed, suppressing alert: \(error)")
            return nil
        }
    }

    private func fetchWorkspaceAgents(
        workspaceId: String,
        from sourceBackendID: BackendID?
    ) async -> AgentListFetchResult {
        guard let sourceConnection = connectionForSource(sourceBackendID) else { return .unavailable }
        do {
            let result = try await PagedReads.requestAgentList(["workspaceId": workspaceId], connection: sourceConnection)
            if let dict = result as? [String: Any],
               let items = dict["agents"] as? [[String: Any]] {
                return .sessions(items.compactMap { AgentSession.parseAgent($0) })
            }
            return .unavailable
        } catch {
            AppLog.notifications.warning("[NotificationManager] agent.list failed, suppressing alert: \(error)")
            return .unavailable
        }
    }
}
