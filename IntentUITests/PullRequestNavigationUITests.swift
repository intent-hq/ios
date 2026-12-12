import XCTest

nonisolated final class PullRequestNavigationUITests: XCTestCase {
    private enum Fixture {
        static let timeout: TimeInterval = 30
        static let pullRequest = "pullRequests.row.nova-labs/console#482"
        static let edgeStart = CGVector(dx: 0.01, dy: 0.5)
        static let edgeEnd = CGVector(dx: 0.85, dy: 0.5)
        static let edgePress: TimeInterval = 0.05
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
    func testBackFromLinkedWorkspaceReturnsToPullRequest() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPhone navigation stack")
        let app = XCUIApplication.intent()
        app.launchArguments += ["--demo-data", "-workspaceList.content", "pullRequests"]
        app.launchArguments += ["-appThemePreference", ProcessInfo.processInfo.environment["INTENT_UITEST_APPEARANCE"] ?? "light"]
        app.launch()

        let row = app.buttons[Fixture.pullRequest]
        XCTAssertTrue(row.appears(timeout: Fixture.timeout))
        row.tap()
        let workspace = app.descendants(matching: .any)["pullRequest.workspace"].firstMatch
        XCTAssertTrue(workspace.appears(timeout: Fixture.timeout))
        workspace.tap()
        let workspaceBack = app.buttons["workspaceDetail.back"]
        XCTAssertTrue(workspaceBack.appears(timeout: Fixture.timeout))

        app.coordinate(withNormalizedOffset: Fixture.edgeStart)
            .press(forDuration: Fixture.edgePress, thenDragTo: app.coordinate(withNormalizedOffset: Fixture.edgeEnd))
        XCTAssertTrue(workspaceBack.disappears(timeout: Fixture.timeout))
        XCTAssertTrue(app.buttons["pullRequest.back"].appears(timeout: Fixture.timeout))
        XCTAssertTrue(workspace.isHittable)
    }
}
