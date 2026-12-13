import Foundation
@testable import Intent
import Observation
import Synchronization
import Testing
import UIKit

@MainActor
struct ConversationViewModelTests {
    // MARK: - Helpers

    func makeVM(workspaceId: String = "test-ws") -> ConversationViewModel {
        let connection = FakeConnectionManager()
        let suiteName = "ConversationViewModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        let persistence = PersistenceManager(defaults: defaults, keychainStorage: EphemeralKeychainStorage())
        return ConversationViewModel(
            agentId: "test-agent",
            workspaceId: workspaceId,
            agentName: "Test",
            connection: connection,
            uploadService: AttachmentUploadService(connection: connection),
            optionsStore: CreationOptionsStore(connectionManager: connection),
            persistence: persistence
        )
    }

    func textMessage(
        role: MessageRole,
        text: String,
        id: String = UUID().uuidString,
        metadata: [String: AnyCodable] = [:]
    ) -> ConversationMessage {
        ConversationMessage(
            id: id,
            role: role,
            contentBlocks: [ContentBlock(type: .text, text: text)],
            metadata: metadata
        )
    }

    func questionResourceBlock(
        attachmentId: String = "tar-0123456789ab",
        question: String = "Which auth method?"
    ) -> ContentBlock {
        let json = """
        {"attachmentId": "\(attachmentId)", "header": "Auth", \
        "question": "\(question)", \
        "options": [{"label": "OAuth"}, {"label": "API key"}]}
        """
        return ContentBlock(
            type: .resource,
            resource: ResourceContents(
                uri: "intent-question://q",
                mimeType: Question.resourceMimeType,
                text: json
            )
        )
    }

    func questionMessage(
        id: String = "a1",
        extraBlocks: [ContentBlock] = []
    ) -> ConversationMessage {
        ConversationMessage(
            id: id,
            role: .assistant,
            contentBlocks: [questionResourceBlock()] + extraBlocks
        )
    }

    // MARK: - Transcript membership & observation

    @Test func usageLimitFallbackOnlyHidesExactRawEcho() throws {
        let viewModel = makeVM()
        let reason = #"{"codexErrorInfo":"usageLimitExceeded"}"#
        let card = try #require(ConversationMessage.parseMessage([
            "id": "card", "role": "system",
            "contentBlocks": [["type": "text", "text": reason, "meta": ["kind": "turn-failure"]]]
        ]))
        let fallback = try #require(TurnFailureCategory.usageLimit.fallbackMessage)
        viewModel.store.messages = [
            textMessage(role: .assistant, text: reason, id: "raw"),
            card,
            textMessage(role: .assistant, text: fallback, id: "fallback")
        ]
        #expect(viewModel.filteredMessages.map(\.id) == ["card", "fallback"])
    }

    @Test func usageLimitEchoIsHiddenAcrossHistoryReplacement() throws {
        let viewModel = makeVM()
        let message = "You've hit your usage limit. Visit https://chatgpt.com/settings/usage or try again at 8:07 AM."
        let reason = #"Internal error: {"message":"\#(message)","codexErrorInfo":"usageLimitExceeded"}"#
        let card = try #require(ConversationMessage.parseMessage([
            "id": "card", "role": "system",
            "contentBlocks": [["type": "text", "text": reason, "meta": ["kind": "turn-failure"]]]
        ]))
        let echo = textMessage(role: .assistant, text: message, id: "echo")
        let transcript = viewModel.store.liveTranscript
        transcript.messages = [echo]
        #expect(viewModel.filteredMessageIDs == ["echo"])
        transcript.messages.append(card)
        #expect(viewModel.filteredMessages.map(\.id) == ["card"])
        #expect(viewModel.filteredMessageIDs == ["card"])
        #expect(transcript.messages.count == 2)

        let distinct = textMessage(role: .assistant, text: message + " More details.", id: "distinct")
        transcript.replaceHistory(with: [distinct, card, echo], metadata: [:])
        #expect(viewModel.filteredMessages.map(\.id) == ["distinct", "card"])
        #expect(viewModel.filteredMessages.last?.attentionNotice?.reason == reason)
        var earlier = echo
        earlier.turnNumber = 1
        var later = card
        later.turnNumber = 2
        let user = textMessage(role: .user, text: message, id: "user")
        transcript.messages = [earlier, later, user]
        #expect(viewModel.filteredMessageIDs == ["echo", "card", "user"])
    }

    @Test func transcriptMembershipTracksMutationsAndReset() {
        let viewModel = makeVM()
        viewModel.store.messages = [textMessage(role: .assistant, text: "First", id: "first")]
        #expect(viewModel.filteredMessageIDs == ["first"])
        viewModel.store.messages[0].contentBlocks = [ContentBlock(type: .text, text: "Updated")]
        #expect(viewModel.filteredMessageIDs == ["first"])
        viewModel.store.messages.insert(textMessage(role: .user, text: "Older", id: "older"), at: 0)
        #expect(viewModel.filteredMessageIDs == ["older", "first"])
        viewModel.store.messages.append(textMessage(role: .assistant, text: "Live", id: "live"))
        #expect(viewModel.filteredMessageIDs == ["older", "first", "live"])
        let retainedIDs = viewModel.filteredMessageIDs
        viewModel.store.messages[1].contentBlocks = [ContentBlock(type: .text, text: "Another token")]
        #expect(viewModel.filteredMessageIDs == retainedIDs)
        viewModel.store.messages[1] = textMessage(role: .assistant, text: "Replacement", id: "replacement")
        #expect(viewModel.filteredMessageIDs == ["older", "replacement", "live"])
        #expect(retainedIDs == ["older", "first", "live"])
        viewModel.store.messages.removeFirst()
        #expect(viewModel.filteredMessageIDs == ["replacement", "live"])
        viewModel.store.reset()
        #expect(viewModel.filteredMessageIDs.isEmpty)
    }

    @Test func cachedTranscriptMembershipRemainsObservableAcrossStoreChanges() {
        let viewModel = makeVM()
        viewModel.store.messages = [textMessage(role: .user, text: "Old", id: "old")]
        #expect(viewModel.filteredMessageIDs == ["old"])
        let changes = Mutex(0)
        withObservationTracking { _ = viewModel.filteredMessageIDs } onChange: {
            changes.withLock { $0 += 1 }
        }
        viewModel.store.messages[0] = textMessage(role: .user, text: "New", id: "new")
        #expect(changes.withLock { $0 } == 1)
        #expect(viewModel.filteredMessageIDs == ["new"])
        withObservationTracking { _ = viewModel.filteredMessageIDs } onChange: {
            changes.withLock { $0 += 1 }
        }
        let replacement = ConversationStore()
        replacement.messages = [textMessage(role: .user, text: "Other conversation", id: "other")]
        viewModel.store = replacement
        #expect(changes.withLock { $0 } == 2)
        #expect(viewModel.filteredMessageIDs == ["other"])
    }

    // MARK: - queuedMessages display filter

    func queuedEntry(
        id: String,
        content: String = "c",
        metadata: [String: AnyCodable] = [:]
    ) -> QueuedMessage {
        QueuedMessage(
            id: id,
            content: content,
            queuedAt: "2025-01-01T00:00:00Z",
            position: 0,
            messageMetadata: metadata
        )
    }

    @Test func queuedMessagesHidesNonUserEntries() {
        let viewModel = makeVM()
        viewModel.store.queuedMessages = [
            queuedEntry(id: "q-user"),
            queuedEntry(id: "q-agent-bad", metadata: ["type": AnyCodable("agent_message")]),
            queuedEntry(id: "q-system", metadata: ["source": AnyCodable("system")]),
            queuedEntry(id: "q-benign", metadata: ["userAppMessageId": AnyCodable("uam-1")])
        ]
        #expect(viewModel.queuedMessages.map(\.id) == ["q-user", "q-benign"])
        #expect(viewModel.store.queuedMessages.count == 4)
    }

    // MARK: - suggestedPrompts

    @Test func suggestedPromptsParsesSinglePrompt() {
        let viewModel = makeVM()
        viewModel.store.messages = [
            textMessage(
                role: .assistant,
                text: "Here you go\n<!-- suggested-prompts\nRun the tests\n-->"
            )
        ]
        #expect(viewModel.suggestedPrompts == ["Run the tests"])
    }
}

extension ConversationViewModelTests {
    @Test func suggestedPromptsEmptyWhenLastIsUser() {
        let viewModel = makeVM()
        viewModel.store.messages = [
            textMessage(role: .assistant, text: "<!-- suggested-prompts\nA\n-->"),
            textMessage(role: .user, text: "thanks")
        ]
        #expect(viewModel.suggestedPrompts.isEmpty)
    }

    @Test func suggestedPromptsEmptyWhenNoMessages() {
        let viewModel = makeVM()
        #expect(viewModel.suggestedPrompts.isEmpty)
    }

    #if DEBUG
    @Test func repeatedImagePromptOpenerUpdatesWhenStreamCloses() throws {
        let viewModel = makeVM()
        let partial = "![Preview](workspace-asset://ws/image.png)\n<!-- suggested-prompts\n<!-- suggested-"
        let block = ContentBlock(type: .text, text: partial)
        var message = ConversationMessage(id: "image-response", role: .assistant, contentBlocks: [block])
        message.isStreaming = true
        viewModel.store.messages = [message]
        #expect(viewModel.suggestedPrompts.isEmpty)
        let before = SuggestedPrompts.parse(contentBlocks: message.contentBlocks).contentBlocks
        #expect(before.first?.resolvedText == partial)

        message.contentBlocks.append(ContentBlock(
            type: .text,
            text: "prompts\nShow the recording screen.\nShow the mobile layout.\n-->"
        ))
        message.isStreaming = false
        viewModel.store.messages = [message]
        #expect(viewModel.suggestedPrompts == DemoFixtures.inlineImageSuggestedPrompts)
        let after = SuggestedPrompts.parse(contentBlocks: message.contentBlocks).contentBlocks
        let oldBlock = try #require(before.first)
        let newBlock = try #require(after.first)
        #expect(oldBlock.id == newBlock.id)
        #expect(newBlock.resolvedText == "![Preview](workspace-asset://ws/image.png)\n")
        #expect(ContentBlockBody(block: oldBlock, toolResult: nil, workspaceId: "ws")
            != ContentBlockBody(block: newBlock, toolResult: nil, workspaceId: "ws"))

        viewModel.store.messages = []
        viewModel.store.messages = [message]
        #expect(viewModel.suggestedPrompts == DemoFixtures.inlineImageSuggestedPrompts)
    }
    #endif
}
