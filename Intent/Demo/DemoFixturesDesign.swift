#if DEBUG
import Foundation

extension DemoFixtures {
    static let designScenario = DemoDesignScenario.requested(by: LaunchOptions.current.arguments)
        .map { DemoDesignFixtures(scenario: $0) }
}

enum DemoDesignScenario: String, CaseIterable {
    case agentGroups = "agent-groups"
    case agentGroupsLarge = "agent-groups-large"
    case agentGroupsRetry = "agent-groups-retry"
    case automatedMessages = "automated-messages"
    case blocker
    case claudeTools = "claude-tools"
    case composer
    case context
    case conversation
    case empty
    case errorRow = "error-row"
    case goal
    case history
    case inlineVisual = "inline-visual"
    case mermaid
    case mermaidHistory = "mermaid-history"
    case questionCards = "question-cards"
    case questionFlow = "question-flow"
    case questions
    case queue
    case streaming
    case tables
    case tools
    case turnFailure = "turn-failure"
    case watcher

    static func requested(by arguments: [String]) -> Self? {
        let prefix = "--demo-design-scenario="
        guard DemoMode.demoDataRequested(by: arguments),
              let argument = arguments.last(where: { $0.hasPrefix(prefix) }) else { return nil }
        return Self(rawValue: String(argument.dropFirst(prefix.count)))
    }
}

@MainActor
final class DemoDesignFixtures {
    static let workspaceId = "demo-ws-agent-design"
    static let agentId = "demo-agent-design"
    static let agentName = "Continue Spec Writer"
    static let questionMessageId = "demo-design-questions"
    static let monitorId = "demo-design-pr-56"
    private static let archivedMessageCount = 100

    let scenario: DemoDesignScenario
    private(set) var isStreaming: Bool
    private(set) var questionsResolved = false
    private(set) var questionsDismissed = false
    private(set) var monitorCancelled = false
    private(set) var modelId = "default-model"
    private(set) var providerId = "auggie"
    private(set) var reasoningEffort: String?
    var goal: String?
    var pendingGoalEvent: String??
    var sentMessages: [[String: Any]] = []
    private var queuedMessages: [[String: Any]] = []
    private var sequence = 0
    private var failedBackgroundRead = false
    private let attachments = DemoDesignAttachments()

    init(scenario: DemoDesignScenario) {
        self.scenario = scenario
        isStreaming = scenario == .streaming || scenario == .queue
        if scenario == .goal { goal = Self.initialGoal }
        if scenario == .queue {
            queuedMessages = ["Hmm all these graders seem to be", "Keep the existing composer unchanged"].enumerated().map { index, text in
                ["id": "demo-queue-\(index)", "content": text, "queuedAt": Self.timestamp, "position": index]
            }
        }
    }

    var hasQuestions: Bool { scenario == .questions || scenario == .questionFlow || scenario == .questionCards }
    var pendingQuestionId: String { hasQuestions && !questionsResolved ? Self.questionMessageId : "" }
    var messages: [[String: Any]] { initialMessages + sentMessages }
    private var historyIsTruncated: Bool { scenario == .history }
    private var totalMessageCount: Int { messages.count + (historyIsTruncated ? Self.archivedMessageCount : 0) }

    func response(for method: String, params: [String: Any]) -> Any? {
        if let response = attachments.response(for: method, params: params) { return response }
        let ownsAgent = params["agentId"] as? String == Self.agentId
        let ownsWorkspace = params["workspaceId"] as? String == Self.workspaceId
        if ownsAgent, let response = queueResponse(for: method, params: params) { return response }
        if ownsAgent, let response = agentResponse(for: method, params: params) { return response }
        if ownsWorkspace, let response = monitorResponse(for: method, params: params) { return response }
        if ownsWorkspace, let response = noteResponse(for: method, params: params) { return response }
        switch method {
        case "skill.list" where ownsWorkspace:
            return [
                ["name": "code-review", "description": "Review changes for bugs, regressions, and missing tests.", "location": "/demo/code-review/SKILL.md", "scope": "project"],
                ["name": "ios-device-build", "description": "Build and run the iOS app on a connected device.", "location": "/demo/ios-device-build/SKILL.md", "scope": "user"],
                ["name": "release-notes", "description": "Write release notes from recent changes.", "location": "/demo/release-notes/SKILL.md", "scope": "project"]
            ]
        case "workspace.list":
            return ["workspaces": [workspace] + (scenario == .mermaidHistory ? DemoFixtures.workspaces : [])]
        case "agent.list" where ownsWorkspace:
            return agentListResponse(params: params)
        default:
            return nil
        }
    }

    private func noteResponse(for method: String, params: [String: Any]) -> Any? {
        let notes: [[String: Any]]
        switch scenario {
        case .context: notes = contextNotes
        case .inlineVisual: notes = inlineVisualNotes
        default: return nil
        }
        switch method {
        case "note.list": return ["notes": notes]
        case "note.get":
            return notes.first { $0["id"] as? String == params["noteId"] as? String }.map { ["note": $0] }
        default: return nil
        }
    }

    private func agentResponse(for method: String, params: [String: Any]) -> Any? {
        switch method {
        case "agent.get": return ["agent": agent]
        case "agent.setModel", "agent.update":
            return modelResponse(for: method, params: params)
        case "agent.getConversation":
            return ["messages": messages, "truncated": historyIsTruncated, "totalMessages": totalMessageCount]
        case "chat.subscribe":
            sequence = 0
            return ["subscriptionId": DemoFixtures.chatSubscriptionId(agentId: Self.agentId)]
        case "agent.sendMessage":
            return goalCommandResponse(params: params) ?? sendMessageResponse(params: params)
        case "agent.setGoal":
            return setGoalResponse(params: params)
        case "agent.stop":
            isStreaming = false
            return ["success": true]
        case "agent.dismissQuestions":
            guard params["messageId"] as? String == Self.questionMessageId, hasQuestions else { return nil }
            questionsResolved = true
            questionsDismissed = true
            return ["success": true, "dismissedQuestionsMessageId": Self.questionMessageId]
        default:
            return nil
        }
    }

    private func modelResponse(for method: String, params: [String: Any]) -> Any? {
        guard params["workspaceId"] as? String == Self.workspaceId else { return nil }
        switch method {
        case "agent.setModel":
            guard let modelId = params["modelId"] as? String else { return nil }
            self.modelId = modelId
            if let provider = params["providerId"] as? String { providerId = provider }
            return ["success": true]
        case "agent.update":
            if let changes = params["changes"] as? [String: Any] { reasoningEffort = changes["reasoningEffort"] as? String }
            return ["success": true]
        default:
            return nil
        }
    }

    private func sendMessageResponse(params: [String: Any]) -> Any? {
        guard let messageId = params["messageId"] as? String,
              let content = params["content"] as? String else { return nil }
        let images = params["imageBlocks"] as? [[String: Any]] ?? []
        let files = params["fileBlocks"] as? [[String: Any]] ?? []
        var row = Self.message(id: messageId, role: "user", blocks: [DemoFixtures.textBlock(content)] + images + files)
        if let metadata = params["messageMetadata"] as? [String: Any] {
            row["metadata"] = metadata
            if metadata["type"] as? String == "question_answers",
               metadata["answeredQuestionsMessageId"] as? String == pendingQuestionId {
                questionsResolved = true
            }
        }
        if !sentMessages.contains(where: { $0["id"] as? String == messageId }) { sentMessages.append(row) }
        isStreaming = true
        return ["success": true, "queued": false, "messageId": messageId]
    }

    private func monitorResponse(for method: String, params: [String: Any]) -> Any? {
        switch method {
        case "prMonitor.list":
            let matchesAgent = params["agentId"] == nil || params["agentId"] as? String == Self.agentId
            return ["monitors": matchesAgent && (scenario == .conversation || scenario == .goal) && !monitorCancelled ? [monitor] : []]
        case "prMonitor.cancel" where params["monitorId"] as? String == Self.monitorId:
            monitorCancelled = true
            return ["success": true]
        case "prMonitor.flush" where params["monitorId"] as? String == Self.monitorId:
            return ["success": true]
        default:
            return nil
        }
    }

    private func agentListResponse(params: [String: Any]) -> [String: Any] {
        if scenario == .agentGroupsLarge {
            return DemoAgentListFixtures.response(rows: DemoAgentListFixtures.largeGroupRows, params: params)
        }
        if scenario == .agentGroupsRetry, params["scope"] as? String == "background", !failedBackgroundRead {
            failedBackgroundRead = true
            return ["error": "Temporary demo failure"]
        }
        let rows = [.agentGroups, .agentGroupsRetry].contains(scenario) ? DemoAgentListFixtures.groupRows : [agent]
        return DemoAgentListFixtures.response(rows: rows, params: params)
    }

    private func queueResponse(for method: String, params: [String: Any]) -> Any? {
        switch method {
        case "agent.getQueue":
            return ["queue": queuedMessages]
        case "agent.editQueuedMessage":
            guard let index = queuedMessages.firstIndex(where: { $0["id"] as? String == params["messageId"] as? String }),
                  let content = params["content"] as? String else { return nil }
            queuedMessages[index]["content"] = content
            return ["success": true]
        case "agent.removeQueuedMessage", "agent.sendQueuedMessageNow":
            guard let index = queuedMessages.firstIndex(where: { $0["id"] as? String == params["messageId"] as? String }) else { return nil }
            let row = queuedMessages.remove(at: index)
            if method == "agent.sendQueuedMessageNow", let messageId = row["id"] as? String, let content = row["content"] as? String {
                sentMessages.append(Self.message(id: messageId, role: "user", blocks: [DemoFixtures.textBlock(content)]))
            }
            return ["success": true, "queued": false]
        default: return nil
        }
    }

    func subscriptionPush(for method: String, params: [String: Any]) -> SubscriptionPush? {
        guard params["agentId"] as? String == Self.agentId,
              ["chat.subscribe", "agent.sendMessage", "agent.sendQueuedMessageNow", "agent.stop", "agent.setGoal"].contains(method) else { return nil }
        if method != "chat.subscribe" { sequence += 1 }
        return SubscriptionPush(
            subscriptionId: DemoFixtures.chatSubscriptionId(agentId: Self.agentId),
            seq: sequence,
            conversationSnapshot: messages,
            metadata: ["truncated": historyIsTruncated, "totalMessages": totalMessageCount, "isResponding": isStreaming]
        )
    }

    func events(for method: String, params: [String: Any]) -> [[String: Any]] {
        if let written = pendingGoalEvent {
            pendingGoalEvent = nil
            let data: [String: Any] = ["agentId": Self.agentId, "goal": written as Any? ?? NSNull()]
            return [["type": "agent:updated", "data": data]]
        }
        if params["agentId"] as? String == Self.agentId,
           ["agent.sendMessage", "agent.dismissQuestions"].contains(method) {
            let data: [String: Any] = [
                "agentId": Self.agentId,
                "pendingQuestionsMessageId": pendingQuestionId,
                "dismissedQuestionsMessageId": questionsDismissed ? Self.questionMessageId : ""
            ]
            return [["type": "agent:updated", "data": data]]
        }
        guard params["workspaceId"] as? String == Self.workspaceId,
              params["monitorId"] as? String == Self.monitorId,
              ["prMonitor.cancel", "prMonitor.flush"].contains(method) else { return [] }
        return [["type": method == "prMonitor.cancel" ? "prMonitor:cancelled" : "prMonitor:emitted", "data": monitor]]
    }
}
#endif
