import XCTest

nonisolated final class CreateWorkspaceSelectionUITests: XCTestCase {
    private static let elementTimeout: TimeInterval = 15

    @MainActor
    func testRepositorySelectionSearchAndClose() {
        continueAfterFailure = false
        let app = XCUIApplication.intent()
        app.launchArguments = ["--demo-data"]
        app.launchArguments += ["-appThemePreference", ProcessInfo.processInfo.environment["INTENT_UITEST_APPEARANCE"] ?? "light"]
        app.launch()
        app.openHomeAction("workspace")
        let title = app.staticTexts["creation.repositoryTitle"]
        XCTAssertTrue(title.appears(timeout: Self.elementTimeout))
        let next = app.buttons["Next"]
        XCTAssertFalse(next.isEnabled)
        let repository = app.buttons["creation.repository.nova-labs/console"]
        XCTAssertTrue(repository.appears(timeout: Self.elementTimeout))
        repository.tap()
        XCTAssertTrue(repository.isSelected)
        XCTAssertTrue(next.isEnabled)
        attachEvidence(in: app, name: "repository-selected")

        selectRepositoryThroughSearch(in: app, previous: repository)
        app.buttons["creation.repositorySearch.open"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.appears(timeout: Self.elementTimeout))
        let close = app.buttons["creation.close"]
        XCTAssertFalse(close.exists)
        XCTAssertFalse(next.exists)
        app.buttons["creation.repositorySearch.cancel"].tap()
        XCTAssertTrue(close.appears(timeout: Self.elementTimeout))
        XCTAssertTrue(next.isHittable)
        XCTAssertEqual(close.label, "Close")
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(title.disappears(timeout: Self.elementTimeout))
        XCTAssertTrue(app.buttons["intent.menu.open"].appears(timeout: Self.elementTimeout))
    }

    @MainActor
    private func selectRepositoryThroughSearch(in app: XCUIApplication, previous: XCUIElement) {
        let search = app.textFields["creation.repositorySearch.field"]
        XCTAssertFalse(search.exists)
        let initialRowY = previous.frame.minY
        app.buttons["creation.repositorySearch.open"].tap()
        XCTAssertTrue(search.appears(timeout: Self.elementTimeout))
        XCTAssertTrue(app.keyboards.firstMatch.appears(timeout: Self.elementTimeout))
        XCTAssertFalse(app.buttons["creation.close"].exists)
        XCTAssertFalse(app.buttons["Next"].exists)
        attachEvidence(in: app, name: "repository-search-opened")
        XCTAssertLessThan(previous.frame.minY, initialRowY)
        XCTAssertTrue(previous.isHittable)
        search.typeText("docs")
        let docs = app.buttons["creation.repository.nova-labs/docs"]
        XCTAssertTrue(docs.appears(timeout: Self.elementTimeout))
        XCTAssertTrue(previous.disappears(timeout: Self.elementTimeout))
        XCTAssertTrue(docs.isHittable)
        docs.tap()
        XCTAssertTrue(docs.isSelected)
        attachEvidence(in: app, name: "repository-search-results")
        app.buttons["creation.repositorySearch.clear"].tap()
        XCTAssertTrue(previous.appears(timeout: Self.elementTimeout))
        XCTAssertFalse(previous.isSelected)
        XCTAssertTrue(docs.isSelected)
        checkSearchCancellation(in: app, prefix: "creation.repositorySearch", placeholder: "Search repositories", result: previous)
        XCTAssertTrue(docs.isSelected)
    }
}

extension CreateWorkspaceSelectionUITests {
    @MainActor
    private func checkSearchCancellation(in app: XCUIApplication, prefix: String, placeholder: String, result: XCUIElement) {
        let search = app.textFields["\(prefix).field"]
        search.typeText("no-matching-source")
        XCTAssertTrue(result.disappears(timeout: Self.elementTimeout))
        app.buttons["\(prefix).cancel"].tap()
        XCTAssertTrue(search.disappears(timeout: Self.elementTimeout))
        XCTAssertTrue(app.keyboards.firstMatch.disappears(timeout: Self.elementTimeout))
        XCTAssertTrue(result.appears(timeout: Self.elementTimeout))
        app.buttons["\(prefix).open"].tap()
        XCTAssertTrue(search.appears(timeout: Self.elementTimeout))
        XCTAssertEqual(search.value as? String, placeholder)
        app.buttons["\(prefix).cancel"].tap()
        XCTAssertTrue(search.disappears(timeout: Self.elementTimeout))
    }

    @MainActor
    private func attachEvidence(in app: XCUIApplication, name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = name + "-hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
    }
}
