import XCTest

nonisolated final class WorkspaceTitleEditingUITests: XCTestCase {
    private static let workspaceTitle = "Add usage analytics dashboard"
    private static let timeout: TimeInterval = 30

    @MainActor
    func testDoubleTapShowsKeyboardAndDoneSavesTheTitle() {
        let app = openWorkspace()
        let heading = app.staticTexts["workspace.title.heading"]
        XCTAssertTrue(heading.appears(timeout: Self.timeout))
        heading.doubleTap()
        let field = app.textFields["workspace.title.field"]
        let done = app.buttons["workspace.title.done"]
        XCTAssertTrue(field.appears(timeout: Self.timeout))
        XCTAssertTrue(app.keyboards.firstMatch.appears(timeout: Self.timeout))
        field.typeText(" edited")
        XCTAssertTrue(done.isHittable)
        XCTAssertGreaterThan(done.frame.midX, app.frame.midX)
        XCTAssertLessThanOrEqual(done.frame.maxY, app.keyboards.firstMatch.frame.minY)
        capture(app, name: "Workspace title editing with keyboard and floating Done")

        done.tap()

        XCTAssertTrue(field.disappears(timeout: Self.timeout))
        XCTAssertEqual(heading.label, Self.workspaceTitle + " edited")
        XCTAssertTrue(app.keyboards.firstMatch.disappears(timeout: Self.timeout))
        if app.buttons["workspaceDetail.back"].exists {
            app.buttons["workspaceDetail.back"].tap()
        } else {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        XCTAssertTrue(app.staticTexts[Self.workspaceTitle + " edited"].firstMatch.appears(timeout: Self.timeout))
    }

    @MainActor
    private func openWorkspace(failing: Bool = false, appearance: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication.intent()
        app.launchArguments += ["--demo-data", "--demo-workspace-actions"]
        if let appearance { app.launchArguments += ["-appThemePreference", appearance] }
        if failing { app.launchArguments.append("--demo-workspace-action-error") }
        app.launch()
        let workspace = app.staticTexts[Self.workspaceTitle].firstMatch
        XCTAssertTrue(workspace.appears(timeout: Self.timeout))
        workspace.tap()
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
