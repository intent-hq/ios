import XCTest

nonisolated final class IPadKeepChatInPlaceUITests: XCTestCase {
    private static let timeout: TimeInterval = 30
    private static let settingKey = "conversation.keepsChatInPlaceWhileTyping"

    @MainActor
    func testSettingKeepsChatInPlaceInBothThemes() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad keyboard setting")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        for appearance in ["light", "dark"] {
            toggleSetting(appearance: appearance)
            try type(appearance: appearance, keepsChatInPlace: false)
            try type(appearance: appearance, keepsChatInPlace: true)
        }
    }

    @MainActor
    private func toggleSetting(appearance: String) {
        let app = XCUIApplication.intent()
        app.launchArguments = ["--demo-data", "-appThemePreference", appearance]
        app.launch()
        defer { app.terminate() }
        let rail = app.buttons["ipad.rail.settings"]
        XCTAssertTrue(rail.appears(timeout: Self.timeout))
        rail.tap()
        let toggle = app.switches["settings.keepChatInPlace"]
        let settings = app.scrollViews["settings.scroll"]
        XCTAssertTrue(settings.appears(timeout: Self.timeout))
        for _ in 0..<3 where !toggle.isHittable { settings.swipeUp() }
        XCTAssertTrue(toggle.isHittable)
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "1")
        attach("iPad keep chat setting \(appearance)")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "0")
    }

    @MainActor
    private func type(appearance: String, keepsChatInPlace: Bool) throws {
        let app = XCUIApplication.intent()
        app.launchArguments = [
            "--demo-data",
            "-appThemePreference", appearance,
            "-\(Self.settingKey)", keepsChatInPlace ? "YES" : "NO"
        ]
        app.launch()
        defer { app.terminate() }
        let workspace = app.staticTexts["Add usage analytics dashboard"].firstMatch
        XCTAssertTrue(workspace.appears(timeout: Self.timeout))
        workspace.tap()
        let agent = app.buttons["workspace.agent.demo-agent-implementor"]
        XCTAssertTrue(agent.appears(timeout: Self.timeout))
        agent.tap()
        let transcript = app.scrollViews["transcript.scrollView"]
        XCTAssertTrue(transcript.appears(timeout: Self.timeout))
        let anchor = try anchorText(in: transcript)
        let restingFrame = anchor.frame
        if keepsChatInPlace { attach("iPad chat resting \(appearance)") }
        let composer = try app.textViews.matching(identifier: "composer.textView").singleHittableElement()
        composer.tap()
        composer.typeText("Keep the chat where it is")
        XCTAssertTrue(app.keyboards.firstMatch.appears(timeout: Self.timeout))
        XCTAssertTrue(composer.appears(timeout: Self.timeout))
        guard keepsChatInPlace else {
            attach("iPad chat default \(appearance)")
            return
        }
        XCTAssertFalse(app.buttons["ipad.focus.close"].exists)
        XCTAssertEqual(anchor.frame.minY, restingFrame.minY, accuracy: 1)
        XCTAssertEqual(anchor.frame.minX, restingFrame.minX, accuracy: 1)
        attach("iPad chat kept in place \(appearance)")
    }

    @MainActor
    private func anchorText(in transcript: XCUIElement) throws -> XCUIElement {
        let bounds = transcript.frame
        let texts = transcript.staticTexts.allElementsBoundByIndex
        let match = texts.first { text in
            let frame = text.frame
            return !text.label.isEmpty && frame.minY > bounds.minY && frame.maxY < bounds.midY
        }
        let label = try XCTUnwrap(match?.label, "No transcript text in the upper half of the viewport")
        return transcript.staticTexts.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    @MainActor
    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
