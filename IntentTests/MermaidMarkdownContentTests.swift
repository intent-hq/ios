import Foundation
import Observation
import SwiftUI
import Testing
import UIKit
import WebKit

@testable import Intent

struct MermaidMarkdownContentTests {
    private static let diagram = "flowchart LR\nA --> B"
    private static let webViewLoadTimeout: Duration = .seconds(10)
    private static let webViewPollInterval: Duration = .milliseconds(50)

    @Test func referenceLinksResolveAcrossDiagram() throws {
        let content = "[Before][guide]\n\n```mermaid\n\(Self.diagram)\n```\n\n[After][guide]\n\n[guide]: https://example.com/guide"
        let prepared = MermaidMarkdownContent(content)
        #expect(Array(prepared.sources.values) == [Self.diagram])
        let parsed = try AttributedString(markdown: prepared.markdown)
        let links = parsed.runs.compactMap { $0.link?.absoluteString }
        #expect(links == ["https://example.com/guide", "https://example.com/guide"])
    }

    @Test(arguments: [false, true])
    func noteReferencesResolveAcrossDiagram(definitionsFirst: Bool) throws {
        let definitions = "[guide]: https://example.com/guide\n[picture]: https://example.com/preview.png"
        let references = "[Open guide][guide]\n\n![Preview][picture]"
        let inline = "[Open guide](https://example.com/guide)\n\n![Preview](https://example.com/preview.png)"
        let fence = "```mermaid\n\(Self.diagram)\n```"
        let content = definitionsFirst
            ? definitions + "\n\n" + fence + "\n\n" + references
            : references + "\n\n" + fence + "\n\n" + definitions
        let segments = NoteContentSegmenter.segments(for: content)
        try #require(segments.count == 1)
        guard case .markdown(let markdown) = segments[0] else {
            Issue.record("Expected references and diagram to share a Markdown document")
            return
        }
        let prepared = MermaidMarkdownContent(markdown)
        #expect(Array(prepared.sources.values) == [Self.diagram])
        let expected = MermaidMarkdownContent(definitionsFirst ? fence + "\n\n" + inline : inline + "\n\n" + fence)
        let parsed = try AttributedString(markdown: prepared.markdown)
        #expect(parsed == (try AttributedString(markdown: expected.markdown)))
        #expect(parsed.runs.contains { $0.link?.absoluteString == "https://example.com/guide" })
    }

    @Test func incompleteStreamingFenceBecomesDiagramOnlyWhenClosed() {
        let partial = "First\n\n```mermaid\n\(Self.diagram)"
        let incomplete = MermaidMarkdownContent(partial)
        #expect(incomplete.markdown == partial)
        #expect(incomplete.sources.isEmpty)

        let complete = MermaidMarkdownContent(partial + "\n```")
        #expect(Array(complete.sources.values) == [Self.diagram])
        let continued = MermaidMarkdownContent(partial + "\n```\n\nMore text\n\n```mermaid\ngraph TD")
        #expect(continued.sources == complete.sources)
        #expect(continued.markdown.hasSuffix("```mermaid\ngraph TD"))
    }

    @Test func streamingPlaceholderStartsAtLanguageAndStaysStableAsSourceArrives() throws {
        #expect(MermaidMarkdownContent("```merm").pending == nil)
        let opening = MermaidMarkdownContent("Intro\n\n```mermaid")
        let pending = try #require(opening.pending)
        #expect(pending.markdown.hasPrefix("Intro\n\n"))
        for suffix in ["\n", "\nflowchart", "\n" + Self.diagram, "\n" + Self.diagram + "\n``"] {
            let content = "Intro\n\n```mermaid" + suffix
            let partial = MermaidMarkdownContent(content)
            #expect(partial.pending?.markdown == pending.markdown)
            #expect(partial.pending?.language == pending.language)
            #expect(partial.markdown == content)
            #expect(partial.sources.isEmpty)
        }
        let closed = MermaidMarkdownContent("Intro\n\n```mermaid\n" + Self.diagram + "\n```")
        #expect(closed.pending == nil)
        #expect(closed.sources[pending.language] == Self.diagram)
    }

    @Test func pendingDiagramPreservesEarlierDiagramsAndReferenceLinks() throws {
        let content = "[guide]: https://example.com\n\n[Guide][guide]\n\n```mermaid\n\(Self.diagram)\n```\n\n~~~mermaid\npartial source"
        let prepared = MermaidMarkdownContent(content)
        let pending = try #require(prepared.pending)
        #expect(Array(prepared.sources.values) == [Self.diagram])
        #expect(prepared.sources[pending.language] == nil)
        #expect(!pending.markdown.contains("partial source"))
        let parsed = try AttributedString(markdown: pending.markdown)
        #expect(parsed.runs.contains { $0.link?.absoluteString == "https://example.com" })
    }

    @Test(arguments: ["```swift", "```mermaid extra", "```Mermaid", "````text\n```mermaid", "    ```mermaid"])
    func otherOpenFencesDoNotGetStreamingPlaceholders(_ content: String) {
        let prepared = MermaidMarkdownContent(content)
        #expect(prepared.pending == nil)
        #expect(prepared.markdown == content)
    }

    @Test(arguments: [
        "```swift\nlet answer = 42\n```",
        "````markdown\n```mermaid\nflowchart LR\nA --> B\n```\n````",
        "~~~text\n```mermaid\nflowchart LR\nA --> B\n```\n~~~",
        "```Mermaid\nflowchart LR\nA --> B\n```",
        "    ```mermaid\n    flowchart LR\n    A --> B\n    ```",
        "A paragraph with `mermaid` and [a link](https://example.com)."
    ])
    func ordinaryMarkdownStaysUnchanged(_ content: String) {
        let prepared = MermaidMarkdownContent(content)
        #expect(prepared.markdown == content)
        #expect(prepared.sources.isEmpty)
    }

    @Test func indentedTildeFencePreservesSourceAndLineEndings() throws {
        let content = "Before\r\n\r\n  ~~~~mermaid\r\n  flowchart LR\r\n  A[\"- [x] source\"] --> B\r\n  ~~~~~\r\n\r\nAfter\r\n"
        let prepared = MermaidMarkdownContent(content)
        let key = try #require(prepared.sources.keys.first)
        #expect(prepared.sources[key] == "flowchart LR\nA[\"- [x] source\"] --> B")
        #expect(prepared.markdown == content.replacingOccurrences(of: "~~~~mermaid", with: "~~~~" + key))
    }

    @Test func privateLanguageKeysCannotCollideWithAuthoredCode() throws {
        let content = "```intent-mermaid-0\nordinary code\n```\n\n```mermaid\n\(Self.diagram)\n```"
        let prepared = MermaidMarkdownContent(content)
        let key = try #require(prepared.sources.keys.first)
        #expect(key != "intent-mermaid-0")
        #expect(prepared.markdown.hasPrefix("```intent-mermaid-0\nordinary code\n```"))
        #expect(prepared.sources[key] == Self.diagram)
    }

    @MainActor
    @Test func markdownCodeStyleMountsOnlyCompletedDiagrams() async throws {
        let complete = "Before\n\n```mermaid\n\(Self.diagram)\n```\n\nAfter"
        let incomplete = "Before\n\n```mermaid\n\(Self.diagram)"
        #expect(try await webViewCount(MarkdownTextView(text: complete)) == 1)
        #expect(try await webViewCount(MarkdownTextView(text: incomplete)) == 0)
        #expect(try await webViewCount(MarkdownTextView(text: "```swift\nlet answer = 42\n```")) == 0)
    }

    @MainActor
    @Test(arguments: ["```mermaid", "~~~mermaid\nflowchart LR\nA -->", "```mermaid\nflowchart LR\nA --> B\n``"])
    func streamingMarkdownShowsPlaceholderWithoutSource(_ content: String) async throws {
        let view = MarkdownTextView(text: content).environment(\.assistantMessageStreaming, true)
        try await expectStreamingPlaceholder(view, visible: true)
        #expect(try await webViewCount(view) == 0)
    }

    @MainActor
    @Test func interruptedAndClosedMarkdownRemoveStreamingPlaceholder() async throws {
        let content = "```mermaid\n\(Self.diagram)"
        let stopped = MarkdownTextView(text: content).environment(\.assistantMessageStreaming, false)
        try await expectStreamingPlaceholder(stopped, visible: false)
        let closed = MarkdownTextView(text: content + "\n```").environment(\.assistantMessageStreaming, true)
        try await expectStreamingPlaceholder(closed, visible: false)
        #expect(try await webViewCount(closed) == 1)
    }

    @MainActor
    @Test func noteViewMountsSharedDiagramRenderer() async throws {
        let view = NoteContentView(
            content: "Before\n\n```mermaid\n\(Self.diagram)\n```\n\nAfter",
            resolveNote: { _ in nil },
            onOpenTaskNote: { _ in },
            onSetLineStatus: { _, _ in },
            onSetTaskNoteStatus: { _, _ in }
        )
        #expect(try await webViewCount(view) == 1)
    }

    @Test(arguments: ["```ws-block:html\n```", "```ws-block:html\n   \n\t\n```"])
    func emptyInlineVisualFenceStaysCode(_ content: String) {
        let prepared = MermaidMarkdownContent(content)
        #expect(prepared.visuals.isEmpty)
        #expect(prepared.markdown == content)
    }

    @MainActor
    @Test func noteViewSkipsEmptyAndTruncatedInlineVisuals() async throws {
        for content in [
            "```ws-block:html\n   \n```",
            "Intro\n\n```ws-block:html\n<p>Truncated</p>"
        ] {
            let view = NoteContentView(
                content: content,
                resolveNote: { _ in nil },
                onOpenTaskNote: { _ in },
                onSetLineStatus: { _, _ in },
                onSetTaskNoteStatus: { _, _ in }
            )
            #expect(try await webViewCount(view) == 0)
        }
    }

    @MainActor
    @Test func noteViewReloadsInlineVisualWhenSourceChanges() async throws {
        let state = LiveNoteContent(
            content: "# Report\n\n```ws-block:html\n<p id=\"status\">Version 1</p>\n```\n\n- [ ] Check"
        )
        try await SyntheticBadgeHost.render(LiveNoteContentHost(state: state), width: 390, height: 700) { host, _ in
            let initial = try await Self.waitForWebViewText("Version 1", in: host)
            let initialID = ObjectIdentifier(initial)
            state.content = "# Report\n\n```ws-block:html\n<p id=\"status\">Version 2</p>\n```\n\n- [ ] Check"
            let updated = try await Self.waitForWebViewText("Version 2", in: host)
            #expect(ObjectIdentifier(updated) != initialID)
        }
    }

    @MainActor
    @Test func structuredCodeWaitsForStreamingToFinish() async throws {
        let code = CodeBlockView(code: Self.diagram, language: "mermaid")
        try await expectStreamingPlaceholder(code.environment(\.assistantMessageStreaming, true), visible: true)
        #expect(try await webViewCount(code.environment(\.assistantMessageStreaming, true)) == 0)
        #expect(try await webViewCount(code.environment(\.assistantMessageStreaming, false)) == 1)
        #expect(try await webViewCount(CodeBlockView(code: "let answer = 42", language: "swift")) == 0)
    }

    @MainActor
    private func expectStreamingPlaceholder(_ content: some View, visible: Bool) async throws {
        try await SyntheticBadgeHost.render(content, width: 390, height: 700) { view, _ in
            let found = SyntheticBadgeHost.accessibilityElements(in: view).contains { element in
                SyntheticBadgeHost.accessibilityIdentifier(of: element) == "mermaid.streaming"
            }
            #expect(found == visible)
        }
    }

    @MainActor
    private func webViewCount(_ content: some View) async throws -> Int {
        try await SyntheticBadgeHost.render(content, width: 390, height: 700) { view, _ in
            Self.countWebViews(in: view)
        }
    }

    @MainActor
    private static func countWebViews(in view: UIView) -> Int {
        (view is WKWebView ? 1 : 0) + view.subviews.reduce(0) { $0 + countWebViews(in: $1) }
    }

    @MainActor
    private static func firstWebView(in view: UIView) -> WKWebView? {
        if let webView = view as? WKWebView { return webView }
        for subview in view.subviews {
            if let found = firstWebView(in: subview) { return found }
        }
        return nil
    }

    @MainActor
    private static func waitForWebViewText(_ expected: String, in host: UIView) async throws -> WKWebView {
        let deadline = ContinuousClock.now + Self.webViewLoadTimeout
        while ContinuousClock.now < deadline {
            if let webView = firstWebView(in: host),
               let value = try? await webView.evaluateJavaScript("document.getElementById('status')?.textContent") as? String,
               value == expected {
                return webView
            }
            try await Task.sleep(for: Self.webViewPollInterval)
        }
        let webView = try #require(firstWebView(in: host), "Expected InlineVisualWebView in NoteContentView")
        let actual = try? await webView.evaluateJavaScript("document.getElementById('status')?.textContent") as? String
        Issue.record("Timed out waiting for inline visual text \(expected); observed \(String(describing: actual))")
        return webView
    }
}

@MainActor
@Observable private final class LiveNoteContent {
    var content: String

    init(content: String) {
        self.content = content
    }
}

private struct LiveNoteContentHost: View {
    let state: LiveNoteContent

    var body: some View {
        NoteContentView(
            content: state.content,
            resolveNote: { _ in nil },
            onOpenTaskNote: { _ in },
            onSetLineStatus: { _, _ in },
            onSetTaskNoteStatus: { _, _ in }
        )
    }
}
