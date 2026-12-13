import Foundation
@testable import Intent
import Testing

struct SuggestedPromptsEscapedTests {
    private let failoverReply = """
        Report back when the PR is ready to merge.

        &lt;!-- suggested-prompts
        Run the full sizing report tomorrow and then start the job-size declarations.
        Raise Type Check &amp; Lint's timeout to 45 minutes.
        What are WarpBuild's per-minute prices for 8x and 16x?
        --&gt;
        """

    @Test func stripsEscapedBlockAndDecodesPrompts() {
        #expect(SuggestedPrompts.stripBlocks(from: failoverReply) == "Report back when the PR is ready to merge.\n")
        #expect(SuggestedPrompts.parse(failoverReply) == [
            "Run the full sizing report tomorrow and then start the job-size declarations.",
            "Raise Type Check & Lint's timeout to 45 minutes.",
            "What are WarpBuild's per-minute prices for 8x and 16x?"
        ])
    }

    @Test func stripsEscapedBlockFromContentBlocks() {
        let blocks = [
            ContentBlock(type: .text, text: "Done.\n\n&lt;!-- sugg"),
            ContentBlock(type: .text, text: "ested-prompts\nRun Type Check &amp; Lint.\n--&gt;")
        ]
        let result = SuggestedPrompts.parse(contentBlocks: blocks)
        #expect(result.prompts == ["Run Type Check & Lint."])
        #expect(result.contentBlocks.compactMap(\.resolvedText).joined() == "Done.\n\n")
    }

    @Test func acceptsFusedEscapedCloser() {
        let text = "Done.\n\n&lt;!-- suggested-prompts\nRun the tests.\nOpen the PR. --&gt;"
        #expect(SuggestedPrompts.parse(text) == ["Run the tests.", "Open the PR."])
        #expect(SuggestedPrompts.stripBlocks(from: text) == "Done.\n")
    }

    @Test func gatesEscapedBodyShapedLines() {
        let text = "Done.\n\n&lt;!-- suggested-prompts\nA --&gt; B\n--&gt;"
        #expect(SuggestedPrompts.parse(text).isEmpty)
        #expect(SuggestedPrompts.stripBlocks(from: text) == "Done.\n")
    }

    @Test func leavesFencedEscapedBlockUntouched() {
        let text = "```\n&lt;!-- suggested-prompts\nRun tests.\n--&gt;\n```"
        #expect(SuggestedPrompts.stripBlocks(from: text) == text)
        #expect(SuggestedPrompts.parse(text).isEmpty)
    }

    @Test func leavesInlineEscapedOpenerUntouched() {
        let text = "Write &lt;!-- suggested-prompts at the end of a line to start a block."
        #expect(SuggestedPrompts.stripBlocks(from: text) == text)
    }

    @Test func spellingsDoNotCloseEachOther() {
        let escapedOpener = "Done.\n\n&lt;!-- suggested-prompts\nRun the tests.\n-->"
        #expect(SuggestedPrompts.stripBlocks(from: escapedOpener) == escapedOpener)
        #expect(SuggestedPrompts.parse(escapedOpener).isEmpty)

        let literalOpener = "Done.\n\n<!-- suggested-prompts\nExplain the escaped closer.\n--&gt;\nRun tests\n-->"
        #expect(SuggestedPrompts.parse(literalOpener) == ["Explain the escaped closer.", "--&gt;", "Run tests"])
        #expect(SuggestedPrompts.stripBlocks(from: literalOpener) == "Done.\n")
    }
}
