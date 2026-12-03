import Foundation
@testable import Intent
import Testing

struct MessageBlockPartitionTests {
    private func textBlock(_ text: String) -> ContentBlock {
        ContentBlock(type: .text, text: text)
    }

    private func imageBlock(_ data: String = "aGk=") -> ContentBlock {
        ContentBlock(type: .image, data: data, mimeType: "image/png")
    }

    private func fileBlock(_ name: String = "a.txt") -> ContentBlock {
        ContentBlock(type: .file, fileName: name, attachmentId: "att-1", size: 3)
    }

    @Test func textThenImagesStaysOrdered() {
        let blocks = [textBlock("hello"), imageBlock("YQ=="), imageBlock("Yg==")]
        let result = MessageBlockPartitioning.partitionUserBlocks(blocks)
        #expect(result.text.map(\.text) == ["hello"])
        #expect(result.images.map(\.data) == ["YQ==", "Yg=="])
    }

    @Test func imagesBeforeTextArePartitionedAfter() {
        let blocks = [imageBlock("YQ=="), textBlock("hello")]
        let result = MessageBlockPartitioning.partitionUserBlocks(blocks)
        #expect(result.text.map(\.text) == ["hello"])
        #expect(result.images.map(\.data) == ["YQ=="])
    }

    @Test func interleavedBlocksPreserveRelativeOrderWithinKind() {
        let blocks = [
            imageBlock("YQ=="),
            textBlock("one"),
            imageBlock("Yg=="),
            textBlock("two"),
            imageBlock("Yw==")
        ]
        let result = MessageBlockPartitioning.partitionUserBlocks(blocks)
        #expect(result.text.map(\.text) == ["one", "two"])
        #expect(result.images.map(\.data) == ["YQ==", "Yg==", "Yw=="])
    }

    @Test func otherBlockTypesAreDropped() {
        let blocks = [
            textBlock("hello"),
            fileBlock(),
            ContentBlock(type: .code, text: "let x = 1"),
            imageBlock()
        ]
        let result = MessageBlockPartitioning.partitionUserBlocks(blocks)
        #expect(result.text.count == 1)
        #expect(result.images.count == 1)
        #expect(result.files.count == 1, "file blocks render as chips, not dropped")
    }

    @Test func fileBlocksArePartitionedInOrder() {
        let blocks = [
            fileBlock("b.pdf"),
            textBlock("hello"),
            fileBlock("a.txt")
        ]
        let result = MessageBlockPartitioning.partitionUserBlocks(blocks)
        #expect(result.text.map(\.text) == ["hello"])
        #expect(result.files.map(\.fileName) == ["b.pdf", "a.txt"])
    }

    @Test func emptyBlocksYieldEmptyPartitions() {
        let result = MessageBlockPartitioning.partitionUserBlocks([])
        #expect(result.text.isEmpty)
        #expect(result.images.isEmpty)
        #expect(result.videos.isEmpty)
        #expect(result.files.isEmpty)
    }

    @Test(arguments: ["recording.MOV", "clip.mp4", "clip.m4v", "opaque-name"])
    func attachmentBackedVideoFileAndImageBlocksBecomeVideos(_ name: String) {
        let mime: String? = name == "opaque-name" ? "video/mp4" : nil
        let file = ContentBlock(type: .file, mimeType: mime, fileName: name, attachmentId: "video-file")
        let image = ContentBlock(type: .image, mimeType: mime, fileName: name, attachmentId: "video-image")
        let result = MessageBlockPartitioning.partitionUserBlocks([
            file, imageBlock(), textBlock("Watch this"), fileBlock("notes.pdf"), image
        ])

        #expect(result.videos.map(\.attachmentId) == ["video-file", "video-image"])
        #expect(result.images.map(\.mimeType) == ["image/png"])
        #expect(result.files.map(\.fileName) == ["notes.pdf"])
        #expect(result.text.map(\.text) == ["Watch this"])
    }

    @Test(arguments: ["clip.WEBM", "opaque-name"])
    func unsupportedVideoFormatsStayFileChips(_ name: String) {
        let mime: String? = name == "opaque-name" ? "VIDEO/WEBM; codecs=vp9" : nil
        let blocks = [
            ContentBlock(type: .image, mimeType: mime, fileName: name, attachmentId: "webm-image"),
            ContentBlock(type: .file, mimeType: mime, fileName: name, attachmentId: "webm-file")
        ]
        let result = MessageBlockPartitioning.partitionUserBlocks(blocks)

        #expect(result.files == blocks)
        #expect(result.images.isEmpty)
        #expect(result.videos.isEmpty)
    }

    @Test func videoRenderingRequiresAnAttachmentReferenceAndFileOrImageType() {
        let file = ContentBlock(type: .file, mimeType: "video/mp4", fileName: "clip.mp4")
        let image = ContentBlock(type: .image, data: "aGk=", mimeType: "video/mp4")
        let emptyID = ContentBlock(type: .file, fileName: "clip.mov", attachmentId: "")
        let text = ContentBlock(type: .text, text: "Caption", mimeType: "video/mp4", attachmentId: "text")
        let code = ContentBlock(type: .code, mimeType: "video/mp4", attachmentId: "code")
        let result = MessageBlockPartitioning.partitionUserBlocks([file, image, emptyID, text, code])

        #expect(result.videos.isEmpty)
        #expect(result.files == [file, emptyID])
        #expect(result.images == [image])
        #expect(result.text == [text])
    }
}

struct MessagePlainTextContentTests {
    @Test func joinsTextAndCodeBlocksSkippingOthers() {
        let blocks = [
            ContentBlock(type: .text, text: "intro"),
            ContentBlock(type: .toolUse, name: "read_file"),
            ContentBlock(type: .code, text: "let x = 1"),
            ContentBlock(type: .thinking, text: "hmm"),
            ContentBlock(type: .image, data: "aGk=", mimeType: "image/png"),
            ContentBlock(type: .text, text: "outro")
        ]
        #expect(MessageBlockPartitioning.plainTextContent(from: blocks) == "intro\n\nlet x = 1\n\noutro")
    }

    @Test func replacesContextTokensWithTitles() {
        let blocks = [ContentBlock(type: .text, text: "see @context[linear|AU-1|Fix crash] please")]
        #expect(MessageBlockPartitioning.plainTextContent(from: blocks) == "see Fix crash please")
    }

    @Test func stripsSupervisorTagsAndDropsEmptiedBlocks() {
        let blocks = [
            ContentBlock(type: .text, text: "<supervisor>internal</supervisor>hello"),
            ContentBlock(type: .text, text: "<supervisor>only internal</supervisor>")
        ]
        #expect(MessageBlockPartitioning.plainTextContent(from: blocks) == "hello")
    }

    @Test func stripsHookWakePrefixAndStateNote() {
        let attribution = HookWakeAttribution(
            hookId: "h-1",
            rawName: "CI watcher",
            displayName: "CI watcher",
            reason: "dispatched",
            postWakeState: .retired
        )
        let blocks = [
            ContentBlock(
                type: .text,
                text: "[Background hook \"CI watcher\"] Checks passed.\n\n[This hook has now fired and is retired.]"
            )
        ]
        #expect(MessageBlockPartitioning.plainTextContent(from: blocks, hookWake: attribution) == "Checks passed.")
    }

    @Test func stripsPrMonitorWakePrefix() {
        let attribution = PrMonitorWakeAttribution(
            monitorId: "m-1",
            repo: "intent-hq/ios",
            prNumber: 7,
            url: nil
        )
        let blocks = [ContentBlock(type: .text, text: "[PR monitor intent-hq/ios#7] PR was approved.")]
        #expect(MessageBlockPartitioning.plainTextContent(from: blocks, prWake: attribution) == "PR was approved.")
    }

    @Test func imageOnlyBlocksYieldEmptyString() {
        let blocks = [ContentBlock(type: .image, data: "aGk=", mimeType: "image/png")]
        #expect(MessageBlockPartitioning.plainTextContent(from: blocks).isEmpty)
    }

    // MARK: - User-row copy (mirrors what the row renders)

    @Test func userCopyExcludesCodeAndOtherNonRenderedBlocks() {
        let blocks = [
            ContentBlock(type: .text, text: "hello"),
            ContentBlock(type: .code, text: "let hidden = true"),
            ContentBlock(type: .file, fileName: "a.txt"),
            ContentBlock(type: .image, data: "aGk=", mimeType: "image/png")
        ]
        #expect(MessageBlockPartitioning.userCopyText(from: blocks) == "hello")
    }

    @Test func userCopyStripsHookWakePrefix() {
        let attribution = HookWakeAttribution(
            hookId: "h-1",
            rawName: "CI watcher",
            displayName: "CI watcher",
            reason: "dispatched",
            postWakeState: .unreported
        )
        let blocks = [ContentBlock(type: .text, text: "[Background hook \"CI watcher\"] Checks passed.")]
        #expect(MessageBlockPartitioning.userCopyText(from: blocks, hookWake: attribution) == "Checks passed.")
    }

    // MARK: - Assistant-row copy (mirrors what the row renders)

    @Test func assistantCopyStripsGroupTagsAndFlattensGroupedText() {
        let blocks = [
            ContentBlock(type: .text, text: "<group:Setup>\nreading files\n</group>\nAll done.")
        ]
        #expect(MessageBlockPartitioning.assistantCopyText(from: blocks) == "reading files\n\nAll done.")
    }

    @Test func assistantCopyStripsProtocolBlocksLikeDisplay() {
        let blocks = [
            ContentBlock(type: .text, text: "Answer.\n<!-- suggested-prompts\nNext step\n-->"),
            ContentBlock(type: .text, text: "<agent_digest>internal digest</agent_digest>"),
            ContentBlock(type: .text, text: "<!-- plain comment -->tail")
        ]
        #expect(MessageBlockPartitioning.assistantCopyText(from: blocks) == "Answer.\n\ntail")
    }

    @Test func assistantCopyStripsLeadingBrowserCompleteMarker() {
        let blocks = [
            ContentBlock(
                type: .text,
                text: "::browser-complete{title=\"Played {the} recording\"}[Watch the demo](https://example.com). Done."
            ),
            ContentBlock(type: .text, text: #"::browser-complete{title="Played \"{the}\" recording"}Watch it."#),
            ContentBlock(type: .text, text: "Use `::browser-complete{title=\"x\"}` to finish.")
        ]
        #expect(
            MessageBlockPartitioning.assistantCopyText(from: blocks)
                == "[Watch the demo](https://example.com). Done.\n\nWatch it.\n\n"
                + "Use `::browser-complete{title=\"x\"}` to finish."
        )
    }

    @Test func assistantCopyKeepsUnterminatedBrowserCompleteMarker() {
        let blocks = [ContentBlock(type: .text, text: "::browser-complete{title=\"Played\nNext line")]
        #expect(MessageBlockPartitioning.assistantCopyText(from: blocks) == "::browser-complete{title=\"Played\nNext line")
    }

    @Test func assistantCopyStripsSuggestedPromptsSpanningTextBlocks() {
        let blocks = [
            ContentBlock(type: .text, text: "Answer.\n<!-- suggested-prompts\nRun the te"),
            ContentBlock(type: .text, text: "sts\n-->\n"),
            ContentBlock(type: .text, text: "tail")
        ]
        #expect(MessageBlockPartitioning.assistantCopyText(from: blocks) == "Answer.\n\ntail")
    }

    @Test func assistantCopyKeepsCodeAndSkipsToolBlocks() {
        let blocks = [
            ContentBlock(type: .text, text: "intro"),
            ContentBlock(type: .toolUse, name: "read_file"),
            ContentBlock(type: .code, text: "let x = 1"),
            ContentBlock(type: .thinking, text: "hmm")
        ]
        #expect(MessageBlockPartitioning.assistantCopyText(from: blocks) == "intro\n\nlet x = 1")
    }

    @Test func assistantCopyRemovesEmptyRepeatedPromptOpenersAfterImage() {
        let body = "Before\n![Preview](workspace-asset://ws/image.png)\nAfter"
        let blocks = [
            ContentBlock(type: .text, text: body + "\n<!-- suggested-prompts\n<!-- suggested-"),
            ContentBlock(type: .text, text: "prompts\nShow the recording screen.\nShow the mobile layout.\n-->")
        ]
        #expect(MessageBlockPartitioning.assistantCopyText(from: blocks) == body)
    }
}

struct AgentMessagePreviewTests {
    @Test func collapsesNewlinesAndWhitespaceRunsToOneLine() {
        let blocks = [
            ContentBlock(
                type: .text,
                text: "# Task Title\n\nLong kickoff body   with\tspacing.\n- item one\n- item two"
            )
        ]
        #expect(MessageBlockPartitioning.agentMessagePreview(from: blocks)
            == "# Task Title Long kickoff body with spacing. - item one - item two")
    }

    @Test func joinsMultipleTextBlocksWithSingleSpaces() {
        let blocks = [
            ContentBlock(type: .text, text: "first block"),
            ContentBlock(type: .text, text: "second block")
        ]
        #expect(MessageBlockPartitioning.agentMessagePreview(from: blocks) == "first block second block")
    }

    @Test func stripsSupervisorTagsAndReplacesContextTokens() {
        let blocks = [
            ContentBlock(
                type: .text,
                text: "<supervisor>internal</supervisor>see @context[linear|AU-1|Fix crash] please"
            )
        ]
        #expect(MessageBlockPartitioning.agentMessagePreview(from: blocks) == "see Fix crash please")
    }

    @Test func nonTextBlocksYieldEmptyPreview() {
        let blocks = [
            ContentBlock(type: .image, data: "aGk=", mimeType: "image/png"),
            ContentBlock(type: .code, text: "let hidden = true")
        ]
        #expect(MessageBlockPartitioning.agentMessagePreview(from: blocks).isEmpty)
    }

    @Test func emptyBlocksYieldEmptyPreview() {
        #expect(MessageBlockPartitioning.agentMessagePreview(from: []).isEmpty)
    }
}

struct ToolResultPairingTests {
    @Test func pairsResultsByToolUseId() {
        let blocks = [
            ContentBlock(id: "u1", type: .toolUse, name: "read_file", toolUseId: "call-1"),
            ContentBlock(id: "r1", type: .toolResult, toolUseId: "call-1", output: AnyCodable("ok")),
            ContentBlock(id: "u2", type: .toolUse, name: "grep", toolUseId: "call-2"),
            ContentBlock(id: "r2", type: .toolResult, toolUseId: "call-2", output: AnyCodable("hit"))
        ]
        let paired = MessageBlockPartitioning.pairToolResults(blocks)
        #expect(paired.count == 2)
        #expect(paired["u1"]?.id == "r1")
        #expect(paired["u2"]?.id == "r2")
    }

    @Test func unansweredToolUseHasNoEntry() {
        let blocks = [
            ContentBlock(id: "u1", type: .toolUse, name: "read_file", toolUseId: "call-1"),
            ContentBlock(id: "r9", type: .toolResult, toolUseId: "call-9", output: AnyCodable("stale"))
        ]
        let paired = MessageBlockPartitioning.pairToolResults(blocks)
        #expect(paired.isEmpty)
    }

    @Test func nonToolBlocksAreIgnored() {
        let blocks = [
            ContentBlock(id: "t1", type: .text, text: "hello"),
            ContentBlock(id: "c1", type: .code, text: "let x = 1")
        ]
        #expect(MessageBlockPartitioning.pairToolResults(blocks).isEmpty)
        #expect(MessageBlockPartitioning.pairToolResults([]).isEmpty)
    }

    @Test func pairsToolUseInsideGroupWithResultOutsideIt() {
        let blocks = [
            ContentBlock(id: "t1", type: .text, text: "<group:Setup>"),
            ContentBlock(id: "u1", type: .toolUse, name: "read_file", toolUseId: "call-1"),
            ContentBlock(id: "t2", type: .text, text: "</group>"),
            ContentBlock(id: "r1", type: .toolResult, toolUseId: "call-1", output: AnyCodable("ok"))
        ]
        let rows = MessageBlockPartitioning.groupContentBlocks(blocks)
        guard case .group(let group)? = rows.first,
              let child = group.children.first else {
            Issue.record("expected a group containing the tool call")
            return
        }
        #expect(rows.count == 1)
        #expect(child.id == "u1")
        #expect(child.type == .toolUse)

        let paired = MessageBlockPartitioning.pairToolResults(blocks)
        #expect(paired[child.id]?.id == "r1")
        #expect(paired.count == 1)
    }

    @Test(arguments: [false, true])
    func toolResultsDoNotCreateTranscriptRows(grouped: Bool) {
        let content = [
            ContentBlock(id: "thinking", type: .thinking, text: "Inspect the file"),
            ContentBlock(id: "read", type: .toolUse, name: "read_file", toolUseId: "call-read"),
            ContentBlock(id: "result", type: .toolResult, toolUseId: "call-read", output: AnyCodable("file contents")),
            ContentBlock(id: "edit", type: .toolUse, name: "edit_file", toolUseId: "call-edit"),
            ContentBlock(id: "orphan", type: .toolResult, toolUseId: "missing", output: AnyCodable("orphan result"))
        ]
        let blocks = grouped
            ? [ContentBlock(type: .text, text: "<group:Working>")] + content + [ContentBlock(type: .text, text: "</group>")]
            : content
        let rows = MessageBlockPartitioning.groupContentBlocks(blocks)
        let visible = rows.flatMap { row -> [ContentBlock] in
            switch row {
            case .contentBlock(let block): return [block]
            case .group(let group): return group.children
            }
        }

        #expect(visible.map(\.id) == ["thinking", "read", "edit"])
        #expect(MessageBlockPartitioning.pairToolResults(blocks)["read"]?.output?.value as? String == "file contents")
    }
}
