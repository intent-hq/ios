import XCTest

nonisolated final class InlineResponseImageUITests: XCTestCase {
    private enum Fixture {
        static let workspaceTitle = "Add usage analytics dashboard"
        static let agentName = "Dashboard Implementor"
        static let before = "Before the saved image."
        static let after = "After the missing image. The response is still readable."
        static let timeout: TimeInterval = 15
        static let launchTimeout: TimeInterval = 30
        static let thumbnailSide: CGFloat = 160
        static let maximumScrolls = 3
        static let scrollPressDuration: TimeInterval = 0.05
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        continueAfterFailure = true
        try super.tearDownWithError()
    }

    @MainActor
    func testPDFCardAndLinkOpenViewerAndShare() {
        let app = XCUIApplication.intent()
        app.launchArguments += ["--demo-data", "--demo-inline-pdfs"]
        app.launch()
        openWorkspace(in: app)
        let agent = app.staticTexts[Fixture.agentName].firstMatch
        XCTAssertTrue(agent.appears(timeout: Fixture.timeout))
        agent.tap()
        let transcript = app.scrollViews["transcript.scrollView"].firstMatch
        XCTAssertTrue(transcript.appears(timeout: Fixture.timeout))
        let card = message(in: app, containing: "PDF preview:")
        XCTAssertTrue(card.appears(timeout: Fixture.timeout))
        reveal(card, in: transcript)
        XCTAssertTrue(waitUntil(timeout: Fixture.timeout) {
            card.frame.height >= Fixture.thumbnailSide
        }, "The inline PDF card must occupy its preview area; opening it below proves it loaded")
        XCTAssertGreaterThanOrEqual(card.frame.minX, transcript.frame.minX)
        XCTAssertLessThanOrEqual(card.frame.maxX, transcript.frame.maxX)
        captureMedia(app, named: "Inline PDF card and link")

        card.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: Fixture.thumbnailSide / 2, dy: card.frame.height - Fixture.thumbnailSide / 2))
            .tap()
        assertPDFViewer(in: app)
        captureMedia(app, named: "PDF viewer from inline card")
        let close = app.buttons["pdf.close"].firstMatch
        close.tap()
        XCTAssertTrue(close.disappears(timeout: Fixture.timeout))

        assertUnavailablePDFCanClose(in: app, transcript: transcript)

        let link = app.links["Open the PDF brief"].firstMatch
        XCTAssertTrue(link.appears(timeout: Fixture.timeout))
        reveal(link, in: transcript)
        link.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        assertPDFViewer(in: app)
        captureMedia(app, named: "PDF viewer from text link")
        app.buttons["Share PDF"].firstMatch.tap()
        XCTAssertTrue(
            app.otherElements["ActivityListView"].firstMatch.appears(timeout: Fixture.timeout),
            "Share must present the native activity sheet"
        )
        assertPDFShareKeepsOriginalName(in: app, timeout: Fixture.timeout)
        captureMedia(app, named: "PDF share sheet")
    }
}

extension InlineResponseImageUITests {
    @MainActor
    private func assertPDFViewer(in app: XCUIApplication) {
        let viewer = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "PDF viewer: Demo brief.pdf, 2 pages")
        ).firstMatch
        XCTAssertTrue(viewer.appears(timeout: Fixture.timeout), "Both PDF entry points must open the document viewer")
        XCTAssertTrue(app.staticTexts["Intent project brief"].firstMatch.appears(timeout: Fixture.timeout))
        let close = app.buttons["pdf.close"].firstMatch
        let share = app.buttons["Share PDF"].firstMatch
        XCTAssertTrue(waitUntil(timeout: Fixture.timeout) { close.isHittable && share.isHittable })
        XCTAssertEqual(close.label, "Close PDF")
    }

    @MainActor
    private func assertUnavailablePDFCanClose(in app: XCUIApplication, transcript: XCUIElement) {
        let link = app.links["Open the missing PDF"].firstMatch
        XCTAssertTrue(link.appears(timeout: Fixture.timeout))
        reveal(link, in: transcript)
        link.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let unavailable = app.staticTexts["PDF unavailable"].firstMatch
        XCTAssertTrue(unavailable.appears(timeout: Fixture.timeout))
        let close = app.buttons["pdf.close"].firstMatch
        let retry = app.buttons["Retry loading PDF"].firstMatch
        XCTAssertTrue(waitUntil(timeout: Fixture.timeout) { close.isHittable && retry.isHittable })
        XCTAssertEqual(close.label, "Close PDF")
        captureMedia(app, named: "PDF unavailable with close and retry")
        retry.tap()
        XCTAssertTrue(unavailable.appears(timeout: Fixture.timeout))
        close.tap()
        XCTAssertTrue(unavailable.disappears(timeout: Fixture.timeout))
        XCTAssertTrue(close.disappears(timeout: Fixture.timeout))
    }

    @MainActor
    private func captureMedia(_ app: XCUIApplication, named name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    private func openWorkspace(in app: XCUIApplication) {
        let workspace = app.staticTexts[Fixture.workspaceTitle].firstMatch
        if !workspace.appears(timeout: Fixture.launchTimeout) {
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(workspace.appears(timeout: Fixture.timeout))
        }
        workspace.tap()
        XCTAssertTrue(app.buttons["Context"].appears(timeout: Fixture.timeout))
    }

    @MainActor
    private func reveal(_ paragraph: XCUIElement, in transcript: XCUIElement) {
        for _ in 0..<Fixture.maximumScrolls {
            let transcriptFrame = transcript.frame
            let paragraphFrame = paragraph.frame
            if transcriptFrame.minY <= paragraphFrame.minY,
               paragraphFrame.maxY <= transcriptFrame.maxY { return }
            let distance = paragraphFrame.minY < transcriptFrame.minY
                ? transcriptFrame.minY - paragraphFrame.minY
                : transcriptFrame.maxY - paragraphFrame.maxY
            let limit = transcriptFrame.height / 2
            let start = transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let end = start.withOffset(CGVector(dx: 0, dy: min(limit, max(-limit, distance))))
            start.press(forDuration: Fixture.scrollPressDuration, thenDragTo: end)
        }
        XCTAssertTrue(waitUntilVisible(paragraph, in: transcript, timeout: Fixture.timeout))
    }
}

extension InlineResponseImageUITests {
}

extension InlineResponseImageUITests {
}

extension InlineResponseImageUITests {
}

extension InlineResponseImageUITests {
    @MainActor
    func testUserImageLongPressOffersCopyAndShare() {
        let app = XCUIApplication.intent()
        app.launchArguments += ["--demo-data", "--demo-inline-images", "--demo-user-image-block"]
        app.launch()
        openWorkspace(in: app)
        let agent = app.staticTexts[Fixture.agentName].firstMatch
        XCTAssertTrue(agent.appears(timeout: Fixture.timeout))
        agent.tap()
        let thumbnail = app.buttons["Attached image"].firstMatch
        XCTAssertTrue(thumbnail.appears(timeout: Fixture.timeout))
        XCTAssertTrue(waitUntil(timeout: Fixture.timeout) { thumbnail.isHittable })
        thumbnail.press(forDuration: 1)

        for action in ["Save Image", "Copy Image", "Share Image"] {
            XCTAssertTrue(
                app.buttons[action].firstMatch.appears(timeout: Fixture.timeout),
                "Long-pressing a chat image must offer \(action)"
            )
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Chat image copy and share menu"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Share Image"].firstMatch.tap()
        XCTAssertTrue(
            app.otherElements["ActivityListView"].firstMatch.appears(timeout: Fixture.timeout),
            "Share Image must open the system share sheet"
        )
    }
}
