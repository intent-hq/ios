import XCTest

nonisolated final class SettingsUITests: XCTestCase {
    private static let timeout: TimeInterval = 15
    private static let maximumSwipes = 12
    private static let surfaceSampleInset: CGFloat = 6

    private static func header(_ title: String, in root: XCUIElement) -> XCUIElement {
        root.staticTexts.matching(NSPredicate(format: "label ==[c] %@", title)).firstMatch
    }

    @MainActor
    func testPairingCancellationAndAcknowledgementsReturnToSettings() {
        let app = launch()
        openSettings(app)
        reveal(app.buttons["Manual Connection"], in: app)
        app.buttons["Manual Connection"].tap()
        let manual = app.staticTexts["manual.title"]
        XCTAssertTrue(manual.appears(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["manual.connect"].exists)
        app.buttons["connection-sheet.close"].tap()
        XCTAssertTrue(manual.disappears(timeout: Self.timeout))
        reveal(app.buttons["QR Code"], in: app)
        app.buttons["QR Code"].tap()
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.appears(timeout: Self.timeout))
        cancel.tap()
        XCTAssertTrue(cancel.disappears(timeout: Self.timeout))
        reveal(app.buttons["Acknowledgements"], in: app)
        app.buttons["Acknowledgements"].tap()
        let acknowledgements = app.navigationBars["Acknowledgements"]
        XCTAssertTrue(acknowledgements.appears(timeout: Self.timeout))
        capture(app, named: "Settings-Acknowledgements")
        acknowledgements.buttons.firstMatch.tap()
        XCTAssertTrue(acknowledgements.disappears(timeout: Self.timeout))
        scrollToTop(app)
        XCTAssertTrue(Self.header("New Connection", in: app).exists)
        XCTAssertTrue(app.buttons["settings.close"].isHittable)
    }

    @MainActor
    func testAppearancePickerSwitchesTheTheme() {
        let app = launch(themePreference: nil)
        openSettings(app)
        let system = app.buttons["settings.appearance.System"]
        reveal(system, in: app)
        for (mode, isDark) in [("Light", false), ("Dark", true)] {
            let segment = app.buttons["settings.appearance.\(mode)"]
            segment.tap()
            XCTAssertTrue(segment.wait(for: \.isSelected, toEqual: true, timeout: Self.timeout))
            let sample = CGPoint(x: system.frame.minX + Self.surfaceSampleInset, y: system.frame.midY)
            let rendered = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in (try? app.renderedIsDark(at: sample)) == isDark },
                object: nil
            )
            XCTAssertEqual(XCTWaiter.wait(for: [rendered], timeout: Self.timeout), .completed, "\(mode) must restyle Settings")
            capture(app, named: "Settings-Appearance-\(mode)")
        }
        system.tap()
    }

    @MainActor
    func testConfirmedLogOffForgetsOnlyTheCurrentConnection() {
        let app = launch(themePreference: "dark")
        openSettings(app)
        let logOff = app.buttons["Disconnect"]
        reveal(logOff, in: app)
        logOff.tap()
        let confirmation = app.staticTexts["log-off.title"]
        XCTAssertTrue(confirmation.appears(timeout: Self.timeout))
        capture(app, named: "Log-Off-Dark")
        app.buttons["log-off.confirm"].tap()
        XCTAssertTrue(confirmation.disappears(timeout: Self.timeout))
        app.openHomeAction("connections")
        XCTAssertTrue(app.staticTexts["saved-connections.title"].appears(timeout: Self.timeout))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Travel Mac")).firstMatch.exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Studio Mac")).firstMatch.exists)
    }

    @MainActor
    private func launch(largeText: Bool = false, themePreference: String? = "system") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication.intent()
        app.launchArguments += ["--demo-data", "--demo-settings", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if let themePreference { app.launchArguments += ["-appThemePreference", themePreference] }
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]
        }
        app.launch()
        return app
    }

    @MainActor
    private func openSettings(_ app: XCUIApplication) {
        app.openHomeAction("settings")
        XCTAssertTrue(app.buttons["settings.close"].appears(timeout: Self.timeout))
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let scrollView = app.scrollViews["settings.scroll"]
        let viewport = scrollView.frame.intersection(app.frame)
        for _ in 0..<Self.maximumSwipes {
            if element.isHittable, viewport.contains(element.frame) { break }
            scrollView.swipeUp()
        }
        XCTAssertTrue(element.isHittable)
        XCTAssertTrue(viewport.contains(element.frame), "The full action must be reachable inside the Settings viewport")
    }

    @MainActor
    private func scrollToTop(_ app: XCUIApplication) {
        for _ in 0..<Self.maximumSwipes {
            if app.buttons["settings.close"].isHittable { break }
            app.scrollViews["settings.scroll"].swipeDown()
        }
    }

    @MainActor
    private func capture(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
