import XCTest

nonisolated final class IPadTypingFocusUITests: XCTestCase {
    private static let timeout: TimeInterval = 30

    @MainActor
    func testSendingRestoresConversationInBothThemes() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad typing focus")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        for appearance in ["light", "dark"] {
            let app = XCUIApplication.intent()
            app.launchArguments = ["--demo-data", "-appThemePreference", appearance]
            app.launch()
            let workspace = app.staticTexts["Add usage analytics dashboard"].firstMatch
            XCTAssertTrue(workspace.appears(timeout: Self.timeout))
            workspace.tap()
            let agent = app.buttons["workspace.agent.demo-agent-implementor"]
            XCTAssertTrue(agent.appears(timeout: Self.timeout))
            agent.tap()
            let composers = app.textViews.matching(identifier: "composer.textView")
            XCTAssertTrue(composers.firstMatch.wait(for: \.isHittable, toEqual: true, timeout: Self.timeout))
            let composer = try composers.singleHittableElement()
            composer.tap()
            composer.typeText("Check the iPad chat transition")
            let close = app.buttons["ipad.focus.close"]
            XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: Self.timeout))
            try app.buttons.matching(identifier: "composer.send").singleHittableElement().tap()
            XCTAssertTrue(close.disappears(timeout: Self.timeout))
            XCTAssertTrue(app.keyboards.firstMatch.disappears(timeout: Self.timeout))
            XCTAssertEqual(composer.value as? String, "")
            XCTAssertTrue(app.buttons["ipad.rail.workspaces"].isSelected)
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "iPad prompt sent \(appearance)"
            attachment.lifetime = .keepAlways
            add(attachment)
            app.terminate()
        }
    }

    @MainActor
    func testBackgroundTapAndEscapeDismissFocusInBothThemes() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad typing focus")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        for appearance in ["light", "dark"] {
            let app = XCUIApplication.intent()
            app.launchArguments = ["--demo-data", "-appThemePreference", appearance]
            app.launch()
            let workspace = app.staticTexts["Add usage analytics dashboard"].firstMatch
            XCTAssertTrue(workspace.appears(timeout: Self.timeout))
            workspace.tap()
            let agent = app.buttons["workspace.agent.demo-agent-implementor"]
            XCTAssertTrue(agent.appears(timeout: Self.timeout))
            agent.tap()
            let composers = app.textViews.matching(identifier: "composer.textView")
            XCTAssertTrue(composers.firstMatch.wait(for: \.isHittable, toEqual: true, timeout: Self.timeout))
            let composer = try composers.singleHittableElement()
            let close = app.buttons["ipad.focus.close"]

            composer.tap()
            composer.typeText("Draft kept after dismiss")
            XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: Self.timeout))
            let focused = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            focused.name = "iPad typing focus \(appearance)"
            focused.lifetime = .keepAlways
            add(focused)
            composer.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
                .withOffset(CGVector(dx: -composer.frame.minX / 2, dy: 0))
                .tap()
            XCTAssertTrue(close.disappears(timeout: Self.timeout))
            XCTAssertEqual(composer.value as? String, "Draft kept after dismiss")
            let dismissed = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            dismissed.name = "iPad typing focus dismissed \(appearance)"
            dismissed.lifetime = .keepAlways
            add(dismissed)

            composer.tap()
            XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: Self.timeout))
            composer.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
            XCTAssertTrue(close.disappears(timeout: Self.timeout))
            XCTAssertEqual(composer.value as? String, "Draft kept after dismiss")
            app.terminate()
        }
    }
}
