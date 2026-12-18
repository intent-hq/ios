import Foundation
@testable import Intent
import Testing

extension AppCoordinatorTests {
    @MainActor private func appLinkCoordinator(
        workspaces: [Workspace],
        role: ConnectionPrincipal.HostRole = .owner
    ) -> AppCoordinator {
        let connection = FakeConnectionManager()
        connection.connectionState = .connected
        connection.currentPrincipal = InvitedSessionFixtures.principal("user", role: role)
        let store = WorkspaceStore(forTesting: true)
        store.publishFetchedWorkspaces(workspaces)
        return AppCoordinator(workspaceStore: store, connection: connection, persistence: persistence)
    }

    @Test @MainActor func openAppLinkSelectsQualifiedAgentWithCachedSummaryName() {
        let coordinator = appLinkCoordinator(workspaces: [Self.makeWorkspace(id: "operating-clean")])
        let boundary = coordinator.agentDetails.summaries.beginRead()
        coordinator.agentDetails.summaries.seed(
            [["id": "agent-1", "name": "Product & Design", "workspaceId": "operating-clean"]],
            workspaceId: "operating-clean",
            since: boundary
        )

        let opened = coordinator.openAppLink(
            .agent(workspaceId: "operating-clean", agentId: "agent-1", messageId: nil),
            fallbackWorkspaceId: "operating-clean"
        )

        #expect(opened)
        #expect(coordinator.selectedSection == .workspaces)
        #expect(coordinator.selectedWorkspaceId == "operating-clean")
        if case let .agentConversation(agentId, workspaceId, agentName) = coordinator.currentScreen {
            #expect(agentId == "agent-1")
            #expect(workspaceId == "operating-clean")
            #expect(agentName == "Product & Design")
        } else {
            Issue.record("Expected agentConversation, got \(coordinator.currentScreen)")
        }
    }

    @Test @MainActor func openAppLinkUsesFallbackWorkspaceAndPlaceholderNameWhenUncached() {
        let coordinator = appLinkCoordinator(workspaces: [Self.makeWorkspace(id: "operating-clean")])

        let opened = coordinator.openAppLink(
            .agent(workspaceId: nil, agentId: "agent-2", messageId: "msg-9"),
            fallbackWorkspaceId: "operating-clean"
        )

        #expect(opened)
        if case let .agentConversation(agentId, workspaceId, agentName) = coordinator.currentScreen {
            #expect(agentId == "agent-2")
            #expect(workspaceId == "operating-clean")
            #expect(agentName == "Agent")
        } else {
            Issue.record("Expected agentConversation, got \(coordinator.currentScreen)")
        }
    }

    @Test @MainActor func openAppLinkSwitchesWorkspaceForCrossWorkspaceAgent() {
        let coordinator = appLinkCoordinator(workspaces: [
            Self.makeWorkspace(id: "workspace-a"),
            Self.makeWorkspace(id: "workspace-b")
        ])
        coordinator.onSelectAgent("agent-a", workspaceId: "workspace-a", agentName: "Alpha")

        let opened = coordinator.openAppLink(
            .agent(workspaceId: "workspace-b", agentId: "agent-b", messageId: nil),
            fallbackWorkspaceId: "workspace-a"
        )

        #expect(opened)
        #expect(coordinator.selectedWorkspaceId == "workspace-b")
        if case let .agentConversation(agentId, workspaceId, _) = coordinator.currentScreen {
            #expect(agentId == "agent-b")
            #expect(workspaceId == "workspace-b")
        } else {
            Issue.record("Expected cross-workspace agentConversation, got \(coordinator.currentScreen)")
        }
    }

    @Test @MainActor func openAppLinkRoutesChiefAgentToAssistantOnlyForOwners() {
        let owner = appLinkCoordinator(workspaces: [Self.makeWorkspace(id: "workspace-a")], role: .owner)
        #expect(owner.openAppLink(
            .agent(workspaceId: Workspace.chiefWorkspaceId, agentId: "chief-42", messageId: nil),
            fallbackWorkspaceId: "workspace-a"
        ))
        #expect(owner.selectedSection == .assistant)
        #expect(owner.assistantAgentId == "chief-42")

        let member = appLinkCoordinator(workspaces: [Self.makeWorkspace(id: "workspace-a")], role: .member)
        #expect(!member.openAppLink(
            .agent(workspaceId: Workspace.chiefWorkspaceId, agentId: "chief-42", messageId: nil),
            fallbackWorkspaceId: "workspace-a"
        ))
        #expect(member.selectedSection == .workspaces)
        #expect(member.assistantAgentId == nil)
    }

    @Test @MainActor func openAppLinkRejectsMissingDeletedAndHiddenArchivedWorkspaces() {
        let coordinator = appLinkCoordinator(workspaces: [
            Self.makeWorkspace(id: "active-ws"),
            Self.makeWorkspace(id: "deleted-ws", status: "deleted"),
            Self.makeWorkspace(id: "archived-ws", status: "archived")
        ])
        coordinator.onSelectAgent("ceo", workspaceId: "active-ws", agentName: "CEO")

        #expect(!coordinator.openAppLink(
            .agent(workspaceId: "missing-ws", agentId: "agent-1", messageId: nil),
            fallbackWorkspaceId: "active-ws"
        ))
        #expect(!coordinator.openAppLink(.workspace(id: "deleted-ws"), fallbackWorkspaceId: "active-ws"))
        #expect(!coordinator.openAppLink(.workspace(id: "archived-ws"), fallbackWorkspaceId: "active-ws"))
        #expect(coordinator.selectedWorkspaceId == "active-ws")
    }

    @Test @MainActor func openAppLinkOpensKnownWorkspace() {
        let coordinator = appLinkCoordinator(workspaces: [
            Self.makeWorkspace(id: "workspace-a"),
            Self.makeWorkspace(id: "workspace-b")
        ])
        coordinator.onSelectAgent("ceo", workspaceId: "workspace-a", agentName: "CEO")

        #expect(coordinator.openAppLink(.workspace(id: "workspace-b"), fallbackWorkspaceId: "workspace-a"))
        #expect(coordinator.selectedWorkspaceId == "workspace-b")
        if case let .workspaceDetail(workspaceId) = coordinator.currentScreen {
            #expect(workspaceId == "workspace-b")
        } else {
            Issue.record("Expected workspaceDetail, got \(coordinator.currentScreen)")
        }
    }
}
