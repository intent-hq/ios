import XCTest

private typealias LossFixture = ConnectionLossUITestFixture

extension ConnectionLossUITests {
    private static let changesArguments = ["--demo-connection-loss-reconnecting", "--demo-connection-loss-rejects-requests"]
    private static let unstagedFile = "changes.file.unstaged.Sources/Analytics.swift"

    @MainActor
    func testChangesOpenedDuringDropWaitForReconnect() throws {
        let directory = try makeTriggerDirectory()
        let app = launch(directory: directory, arguments: Self.changesArguments)
        openDashboard(in: app)
        try trigger("loss", in: directory)
        assertBanner(in: app)
        revealAndTap(app.buttons["workspace.content.Changes"].firstMatch, in: app)
        assertWaitsForReconnect(in: app)
        capture(app, named: "changes-read-only")

        try trigger("recover", in: directory)
        XCTAssertTrue(app.buttons[Self.unstagedFile].firstMatch.appears(timeout: LossFixture.timeout))
    }

    @MainActor
    func testCommitAndDiffOpenedDuringDropWaitForReconnect() throws {
        let directory = try makeTriggerDirectory()
        let app = launch(directory: directory, arguments: Self.changesArguments)
        openDashboard(in: app)
        revealAndTap(app.buttons["workspace.content.Changes"].firstMatch, in: app)
        let file = app.buttons[Self.unstagedFile].firstMatch
        reveal(file, in: app)
        try trigger("loss", in: directory)
        assertBanner(in: app)

        file.tap()
        XCTAssertTrue(app.navigationBars["Unstaged Changes"].appears(timeout: LossFixture.timeout))
        assertWaitsForReconnect(in: app)
        capture(app, named: "diff-read-only")
        app.buttons["Done"].tap()

        revealAndTap(app.staticTexts["feat: add usage analytics"].firstMatch, in: app)
        XCTAssertTrue(app.navigationBars["Commit Changes"].appears(timeout: LossFixture.timeout))
        assertWaitsForReconnect(in: app)
        capture(app, named: "commit-read-only")

        try trigger("recover", in: directory)
        let line = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ AND label BEGINSWITH 'Addition,'", "let count = 1"
        )).firstMatch
        XCTAssertTrue(line.appears(timeout: LossFixture.timeout), "The commit loads once the Mac is back")
    }

    @MainActor
    private func openDashboard(in app: XCUIApplication) {
        let workspace = app.buttons["workspace.row.demo-ws-dashboard"]
        XCTAssertTrue(workspace.appears(timeout: LossFixture.timeout))
        workspace.tap()
    }

    @MainActor
    private func assertWaitsForReconnect(in app: XCUIApplication) {
        XCTAssertTrue(app.descendants(matching: .any)["read-only.unavailable"].firstMatch.appears(timeout: LossFixture.timeout))
        let failure = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Not connected")).firstMatch
        XCTAssertFalse(failure.exists, "A dropped connection is not a load failure")
    }

    @MainActor
    private func revealAndTap(_ element: XCUIElement, in app: XCUIApplication) {
        reveal(element, in: app)
        element.tap()
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<LossFixture.scrollAttempts where !(element.exists && element.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(element.appears(timeout: LossFixture.timeout))
        XCTAssertTrue(element.isHittable)
    }
}
