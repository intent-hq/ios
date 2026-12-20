import Foundation
@testable import Intent
import Testing

struct IntentAppLinkTests {
    // MARK: - Agent links

    @Test(arguments: [
        ("intent://local/agent/agent-123", nil, "agent-123", nil),
        ("intent://local/agent/agent-123/", nil, "agent-123", nil),
        ("intent://local/agent/agent%20123?tab=1#top", nil, "agent 123", nil),
        ("INTENT://LOCAL/agent/agent-123", nil, "agent-123", nil),
        (
            "intent://local/operating-clean/agent/agent-cc51d239-9e05-4e08-8441-75cc-ca5c3afa",
            "operating-clean",
            "agent-cc51d239-9e05-4e08-8441-75cc-ca5c3afa",
            nil
        ),
        ("intent://local/operating-clean/agent/agent-123/", "operating-clean", "agent-123", nil),
        ("intent://local/__chief__/agent/chief-1", "__chief__", "chief-1", nil),
        ("intent://local/my%20ws/agent/agent%201", "my ws", "agent 1", nil),
        ("intent://local/agent/agent-123/message/msg-456", nil, "agent-123", "msg-456"),
        ("intent://local/agent/agent-123/message/msg-456/", nil, "agent-123", "msg-456"),
        ("intent://local/operating-clean/agent/agent-123/message/msg-456", "operating-clean", "agent-123", "msg-456"),
        ("intent://local/__chief__/agent/chief-1/message/msg-456/", "__chief__", "chief-1", "msg-456")
    ])
    func parsesValidAgentAndMessageLinks(
        address: String,
        expectedWorkspace: String?,
        expectedAgent: String,
        expectedMessage: String?
    ) throws {
        let url = try #require(URL(string: address))
        #expect(IntentAppLink.parse(url) == .agent(
            workspaceId: expectedWorkspace,
            agentId: expectedAgent,
            messageId: expectedMessage
        ))
    }

    // MARK: - Workspace links

    @Test(arguments: [
        ("intent://local/workspace/operating-clean", "operating-clean"),
        ("intent://local/workspace/operating-clean/", "operating-clean"),
        ("intent://local/workspace/my%20workspace?ref=1#section", "my workspace")
    ])
    func parsesValidWorkspaceLinks(address: String, expectedWorkspace: String) throws {
        let url = try #require(URL(string: address))
        #expect(IntentAppLink.parse(url) == .workspace(id: expectedWorkspace))
    }

    // MARK: - Rejected links

    @Test(arguments: [
        "https://example.com/operating-clean/agent/agent-123",
        "intent://remote/operating-clean/agent/agent-123",
        "intent://pair?token=t&host=h&port=1",
        "intent://local/agent",
        "intent://local/agent/",
        "intent://local/agent//agent-123",
        "intent://local/agent/agent-123//",
        "intent://local/agent/agent-123/extra",
        "intent://local/agent/agent-123/message",
        "intent://local/agent/agent-123/message/",
        "intent://local/operating-clean/agent",
        "intent://local/operating-clean/agent/",
        "intent://local/operating-clean/agent/agent-123/other/msg-1",
        "intent://local/new/agent/agent-123",
        "intent://local/new/agent/agent-123/message/msg-1",
        "intent://local/workspace",
        "intent://local/workspace/",
        "intent://local/workspace/__chief__",
        "intent://local/workspace/new",
        "intent://local/workspace/operating-clean/extra",
        "intent://local/agent/..",
        "intent://local/agent/%2E%2E",
        "intent://local/agent/a%2Fb",
        "intent://local/agent/a%5Cb",
        "intent://local/agent/%20",
        "intent://local/note/spec",
        "intent://local/file/README.md",
        "intent://local/file/agent/foo.swift",
        "intent://local/file/agent/foo/message/bar.txt",
        "intent://local/settings"
    ])
    func rejectsMalformedOrNonAppLinks(_ address: String) throws {
        let url = try #require(URL(string: address))
        #expect(IntentAppLink.parse(url) == nil)
    }
}
