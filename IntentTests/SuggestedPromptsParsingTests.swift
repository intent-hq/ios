import Foundation
@testable import Intent
import Testing

// MARK: - SuggestedPrompts Tests

struct SuggestedPromptsTests {
    // MARK: - Valid formats

    @Test func lengthLimitAppliesAfterPrefixStripping() {
        let label = String(repeating: "L", count: SuggestedPrompts.maxPromptLength)
        let text = "<!-- suggested-prompts\n\(label)|Short prompt\n-->"
        #expect(SuggestedPrompts.parse(text) == ["Short prompt"])
    }

    @Test func doesNotStripNonAsciiDigitDelayPrefix() {
        let text = "<!-- suggested-prompts\nLabel|delay:٦٠|Check build\n-->"
        #expect(SuggestedPrompts.parse(text) == ["delay:٦٠|Check build"])
    }

    @Test func trimsWhitespaceAndSkipsBlankLines() {
        let text = "<!-- suggested-prompts\n  Spaced prompt  \n\n\nSecond\n-->"
        #expect(SuggestedPrompts.parse(text) == ["Spaced prompt", "Second"])
    }

    @Test func toleratesWhitespaceAroundOpenerAndCloser() {
        let text = "<!--   suggested-prompts   \nA prompt\n   -->   "
        #expect(SuggestedPrompts.parse(text) == ["A prompt"])
    }

    @Test func trailingCloserWithRemainderClosesBlock() {
        let text = """
        Done!
        <!-- suggested-prompts
        Run the tests
        Ship it
        Leave rewrite parked for now. -->
        """
        #expect(SuggestedPrompts.parse(text) == [
            "Run the tests",
            "Ship it",
            "Leave rewrite parked for now."
        ])
        #expect(SuggestedPrompts.stripBlocks(from: text) == "Done!")
    }

    @Test func trailingCloserBodyShapedRemainderStripsButYieldsNoPrompts() {
        let text = "Done!\n<!-- suggested-prompts\n## Heading -->"
        #expect(SuggestedPrompts.parse(text).isEmpty)
        #expect(SuggestedPrompts.stripBlocks(from: text) == "Done!")
    }

    @Test func openerShapedTrailingCloserDoesNotCloseBlock() {
        let text = """
        <!-- suggested-prompts
        Response text that must survive
        <!-- suggested-prompts -->
        """
        #expect(SuggestedPrompts.parse(text).isEmpty)
        #expect(SuggestedPrompts.stripBlocks(from: text) == text)
    }

    // MARK: - Malformed blocks

    @Test func ignoresOpenerInsideTildeFencedRegion() {
        let text = "~~~\n<!-- suggested-prompts\nNope\n-->\n~~~"
        #expect(SuggestedPrompts.parse(text).isEmpty)
    }

    @Test func unclosedOpenerDoesNotSwallowLaterBlock() {
        let text = """
        <!-- suggested-prompts
        A truncated example that is never closed
        <!-- suggested-prompts
        Run the tests
        -->
        """
        #expect(SuggestedPrompts.parse(text) == ["Run the tests"])
        #expect(SuggestedPrompts.stripBlocks(from: text) == """
        <!-- suggested-prompts
        A truncated example that is never closed
        """)
    }
}

extension SuggestedPromptsTests {
    // MARK: - Fence bookkeeping

    @Test func mismatchedFenceCharDoesNotCloseFence() {
        let text = """
        ```markdown
        ~~~
        <!-- suggested-prompts
        Quoted example
        -->
        ```
        """
        #expect(SuggestedPrompts.parse(text).isEmpty)
    }

    @Test func infoStringedLineInsideFenceDoesNotCloseFence() {
        let text = """
        ~~~
        ~~~swift
        <!-- suggested-prompts
        Quoted example
        -->
        ~~~
        """
        #expect(SuggestedPrompts.parse(text).isEmpty)
    }

    @Test func deeplyIndentedFenceMarkerDoesNotOpenFence() {
        let text = "    ```\n<!-- suggested-prompts\nRun the tests\n-->"
        #expect(SuggestedPrompts.parse(text) == ["Run the tests"])
    }

    // MARK: - Body-text rejection

    @Test func rejectsBlockContainingFenceMarker() {
        let text = "<!-- suggested-prompts\nRun tests\n```swift\n-->"
        #expect(SuggestedPrompts.parse(text).isEmpty)
    }

    // MARK: - Last block wins

    @Test func lastWellFormedBlockWinsOverQuotedExample() {
        let text = """
        ```
        <!-- suggested-prompts
        Quoted example
        -->
        ```
        <!-- suggested-prompts
        Real prompt
        -->
        """
        #expect(SuggestedPrompts.parse(text) == ["Real prompt"])
    }

    // MARK: - Caps

    @Test func allInvalidLinesYieldNoPromptsButBlockStillStrips() {
        let long = String(repeating: "x", count: SuggestedPrompts.maxPromptLength + 1)
        let text = "Done!\n<!-- suggested-prompts\n\(long)\n-->"
        #expect(SuggestedPrompts.parse(text).isEmpty)
        #expect(SuggestedPrompts.stripBlocks(from: text) == "Done!")
    }

    // MARK: - Stripping

    @Test func stripsWellFormedBlock() {
        let text = "Done!\n<!-- suggested-prompts\nRun tests\n-->"
        #expect(SuggestedPrompts.stripBlocks(from: text) == "Done!")
    }

    @Test func stripsAllWellFormedBlocks() {
        let text = "A\n<!-- suggested-prompts\nOne\n-->\nB\n<!-- suggested-prompts\nTwo\n-->\nC"
        #expect(SuggestedPrompts.stripBlocks(from: text) == "A\nB\nC")
    }

    @Test func stripKeepsTextBeforeInlineOpener() {
        let text = "Trailing text <!-- suggested-prompts\nRun tests\n-->"
        #expect(SuggestedPrompts.stripBlocks(from: text) == "Trailing text ")
    }

    @Test func stripLeavesUnclosedOpenerAndBodyIntact() {
        let text = "<!-- suggested-prompts\nA --> B\nMore body"
        #expect(SuggestedPrompts.stripBlocks(from: text) == text)
    }

    @Test func stripLeavesFencedBlockIntact() {
        let text = "```\n<!-- suggested-prompts\nExample\n-->\n```"
        #expect(SuggestedPrompts.stripBlocks(from: text) == text)
    }

    @Test func stripsBodyTextShapedBlock() {
        let text = "Done!\n<!-- suggested-prompts\n## Heading\n-->"
        #expect(SuggestedPrompts.stripBlocks(from: text) == "Done!")
        #expect(SuggestedPrompts.parse(text).isEmpty)
    }

    // MARK: - Message-level scan (parse(contentBlocks:))

    private func texts(_ blocks: [ContentBlock]) -> [String?] {
        blocks.map { $0.type == .text ? $0.resolvedText : nil }
    }

    @Test func contentBlocksSpanningBoundaryStripAndParse() {
        let blocks = [
            ContentBlock(type: .text, text: "Done!\n<!-- suggested-prompts\nRun the te"),
            ContentBlock(type: .text, text: "sts\nShip it\n-->")
        ]
        let result = SuggestedPrompts.parse(contentBlocks: blocks)
        #expect(result.prompts == ["Run the tests", "Ship it"])
        #expect(texts(result.contentBlocks) == ["Done!\n", ""])
    }

    @Test func contentBlocksMidLineSplitReassembles() {
        let blocks = [
            ContentBlock(type: .text, text: "Done!\n<!-- suggested-"),
            ContentBlock(type: .text, text: "prompts\nRun the tests\n-->")
        ]
        let result = SuggestedPrompts.parse(contentBlocks: blocks)
        #expect(result.prompts == ["Run the tests"])
        #expect(texts(result.contentBlocks) == ["Done!\n", ""])
    }

    @Test func contentBlocksSingleBlockMatchesStringParse() {
        let text = "Done!\n<!-- suggested-prompts\nRun tests\n-->\nTail"
        let result = SuggestedPrompts.parse(contentBlocks: [ContentBlock(type: .text, text: text)])
        #expect(result.prompts == SuggestedPrompts.parse(text))
        #expect(texts(result.contentBlocks) == [SuggestedPrompts.stripBlocks(from: text)])
        #expect(texts(result.contentBlocks) == ["Done!\nTail"])
    }

    @Test func contentBlocksNonTextBlocksPassThroughUntouched() {
        let blocks = [
            ContentBlock(type: .text, text: "Done!\n<!-- suggested-prompts\n"),
            ContentBlock(type: .code, text: "let x = 1"),
            ContentBlock(type: .text, text: "Run the tests\n-->")
        ]
        let result = SuggestedPrompts.parse(contentBlocks: blocks)
        #expect(result.prompts == ["Run the tests"])
        #expect(result.contentBlocks[1].resolvedText == "let x = 1")
        #expect(texts(result.contentBlocks) == ["Done!\n", nil, ""])
    }

    @Test func contentBlocksUnclosedOpenerLeavesBlocksUntouched() {
        let blocks = [
            ContentBlock(type: .text, text: "Done!\n<!-- suggested-prompts"),
            ContentBlock(type: .text, text: "\nRun the tests")
        ]
        let result = SuggestedPrompts.parse(contentBlocks: blocks)
        #expect(result.prompts.isEmpty)
        #expect(texts(result.contentBlocks) == ["Done!\n<!-- suggested-prompts", "\nRun the tests"])
    }

    @Test func contentBlocksMultipleBlocksAllStripLastSuppliesPrompts() {
        let blocks = [
            ContentBlock(type: .text, text: "A\n<!-- suggested-prompts\nOne\n-->\nB\n<!-- suggested-"),
            ContentBlock(type: .text, text: "prompts\nTwo\n-->\nC")
        ]
        let result = SuggestedPrompts.parse(contentBlocks: blocks)
        #expect(result.prompts == ["Two"])
        #expect(texts(result.contentBlocks) == ["A\nB\n", "C"])
    }

    @Test func contentBlocksLegacyContentFieldRoundTrips() throws {
        let json = Data("""
        {"type": "text", "content": "Done!\\n<!-- suggested-prompts\\nRun the te"}
        """.utf8)
        let legacy = try JSONDecoder().decode(ContentBlock.self, from: json)
        let blocks = [legacy, ContentBlock(type: .text, text: "sts\n-->")]
        let result = SuggestedPrompts.parse(contentBlocks: blocks)
        #expect(result.prompts == ["Run the tests"])
        #expect(texts(result.contentBlocks) == ["Done!\n", ""])
    }

    @Test func contentBlocksEmojiBeforeBoundaryKeepsOffsetsAligned() {
        let blocks = [
            ContentBlock(type: .text, text: "Done 🎉!\n<!-- suggested-prompts\nRun the te"),
            ContentBlock(type: .text, text: "sts\n-->")
        ]
        let result = SuggestedPrompts.parse(contentBlocks: blocks)
        #expect(result.prompts == ["Run the tests"])
        #expect(texts(result.contentBlocks) == ["Done 🎉!\n", ""])
    }
}
