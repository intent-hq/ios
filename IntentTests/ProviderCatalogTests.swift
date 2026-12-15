import Foundation
@testable import Intent
import Testing

@MainActor
struct ProviderCatalogTests {
    // MARK: - Provider display names

    @Test func providerDisplayNames() {
        #expect(ProviderInfo.displayName(for: "auggie") == "Auggie")
        #expect(ProviderInfo.displayName(for: "claude-code") == "Claude Code")
        #expect(ProviderInfo.displayName(for: "codex") == "Codex")
        #expect(ProviderInfo.displayName(for: "opencode") == "OpenCode")
        #expect(ProviderInfo.displayName(for: "droid") == "Droid")
        #expect(ProviderInfo.displayName(for: "grok") == "Grok")
        #expect(ProviderInfo.displayName(for: "pi") == "Pi")
        #expect(ProviderInfo.displayName(for: "cursor") == "Cursor")
        #expect(ProviderInfo.displayName(for: "antigravity") == "Antigravity")
        #expect(ProviderInfo.displayName(for: "dsh") == "DeepSeek Harness")
        #expect(ProviderInfo.displayName(for: "gemini") == "Gemini")
        #expect(ProviderInfo.displayName(for: "claude-code@p3k9x2m4q7t1a") == "Claude Code")
        #expect(ProviderInfo.baseProviderId(for: "claude-code@p3k9x2m4q7t1a") == "claude-code")
        #expect(ProviderInfo.isProfileReference("claude-code@p3k9x2m4q7t1a"))
        #expect(!ProviderInfo.isProfileReference("claude-code"))
        #expect(ProviderInfo(id: "grok", authenticated: .unknown).displayName == "Grok")
        #expect(ProviderInfo(id: "codex@p1", authenticated: .signedIn, displayName: "Codex · Work").displayName == "Codex · Work")
    }

    // MARK: - createAgent provider/model params (agent.create)

    private func configureCreateAgent(_ fake: FakeConnectionManager) {
        fake.responseMap["agent.create"] = [
            "agent": ["id": "agent-1", "name": "Implementor"]
        ]
        fake.responseMap["agent.list"] = ["agents": [] as [[String: Any]]]
    }

    @Test func createAgentIncludesProviderAndModelWhenSet() async throws {
        let fake = FakeConnectionManager()
        let store = AgentStore(connectionManager: fake)
        configureCreateAgent(fake)

        let agent = try await store.createAgent(
            workspaceId: "ws-1",
            specialistId: "implementor",
            provider: "claude-code",
            model: "opus-4.5"
        )

        #expect(agent?.id == "agent-1")
        let params = fake.paramsForMethod("agent.create")
        #expect(params.count == 1)
        #expect(params[0]["workspaceId"] as? String == "ws-1")
        #expect(params[0]["specialistId"] as? String == "implementor")
        #expect(params[0]["provider"] as? String == "claude-code")
        #expect(params[0]["model"] as? String == "opus-4.5")
    }

    @Test func createAgentOmitsProviderAndModelWhenNil() async throws {
        let fake = FakeConnectionManager()
        let store = AgentStore(connectionManager: fake)
        configureCreateAgent(fake)

        _ = try await store.createAgent(workspaceId: "ws-1", specialistId: nil)

        let params = fake.paramsForMethod("agent.create")
        #expect(params.count == 1)
        #expect(params[0]["provider"] == nil)
        #expect(params[0]["model"] == nil)
        #expect(params[0]["specialistId"] == nil)
    }
}
