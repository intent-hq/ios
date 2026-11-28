import XCTest

nonisolated final class InviteJoinUITests: XCTestCase {
    private static let timeout: TimeInterval = 15

    @MainActor
    func testFirstJoinAsksBeforeProvingThenJoins() {
        continueAfterFailure = false
        for appearance in ["light", "dark"] {
            let app = launch(scenario: "first-join", appearance: appearance)
            let title = app.staticTexts["invite-join-title"]
            XCTAssertTrue(title.appears(timeout: Self.timeout), app.debugDescription)
            XCTAssertEqual(title.label, "Billing revamp")
            let explanation = app.staticTexts["invite-join-explanation"]
            XCTAssertTrue(explanation.label.contains("Ada's MacBook Pro"), explanation.label)
            XCTAssertTrue(explanation.label.contains("GitHub"), explanation.label)
            let join = app.buttons["invite-join-button"]
            XCTAssertTrue(join.exists)
            XCTAssertTrue(join.label.contains("@ada"), join.label)
            capture(app, name: "Invite join confirm \(appearance)")

            join.tap()
            XCTAssertTrue(title.disappears(timeout: Self.timeout), "Joining closes the sheet")
            app.terminate()
        }
    }

    @MainActor
    private func launch(scenario: String, appearance: String) -> XCUIApplication {
        let app = XCUIApplication.intent()
        app.launchArguments = ["--demo-data", "--demo-invite=\(scenario)", "-appThemePreference", appearance]
        app.launch()
        return app
    }

    @MainActor
    private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
