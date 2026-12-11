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

        selectRepositoryThroughSearch(in: app, previous: repository)
        selectRemoteRepository(in: app, previous: repository)
        let close = app.buttons["creation.close"]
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
        attachEvidence(in: app, name: "repository-search-results")
        selectResult(docs, in: app, previous: previous)
        attachEvidence(in: app, name: "repository-selected")
        app.buttons["creation.repositorySearch.open"].tap()
        XCTAssertTrue(search.appears(timeout: Self.elementTimeout))
        XCTAssertEqual(search.value as? String, "Search repositories")
        search.typeText("docs")
        XCTAssertTrue(previous.disappears(timeout: Self.elementTimeout))
        app.buttons["creation.repositorySearch.clear"].tap()
        XCTAssertTrue(previous.appears(timeout: Self.elementTimeout))
        XCTAssertTrue(docs.isSelected)
        selectResult(docs, in: app, previous: previous)
        app.buttons["creation.repositorySearch.open"].tap()
        checkSearchCancellation(in: app, prefix: "creation.repositorySearch", placeholder: "Search repositories", result: previous)
        XCTAssertTrue(docs.isSelected)
    }

    @MainActor
    private func selectRemoteRepository(in app: XCUIApplication, previous: XCUIElement) {
        let remote = app.buttons["creation.repository.nova-labs/archive"]
        XCTAssertFalse(remote.exists)
        app.buttons["creation.repositorySearch.open"].tap()
        app.textFields["creation.repositorySearch.field"].typeText("archive")
        XCTAssertTrue(remote.appears(timeout: Self.elementTimeout))
        selectResult(remote, in: app, previous: previous)
        attachEvidence(in: app, name: "repository-remote-selected")
    }

    @MainActor
    private func selectResult(_ result: XCUIElement, in app: XCUIApplication, previous: XCUIElement) {
        result.tap()
        XCTAssertTrue(app.textFields["creation.repositorySearch.field"].disappears(timeout: Self.elementTimeout))
        XCTAssertTrue(app.keyboards.firstMatch.disappears(timeout: Self.elementTimeout))
        XCTAssertTrue(previous.appears(timeout: Self.elementTimeout))
        XCTAssertFalse(previous.isSelected)
        XCTAssertTrue(result.isSelected)
        XCTAssertTrue(result.isHittable)
        XCTAssertLessThan(result.frame.minY, previous.frame.minY)
        XCTAssertTrue(app.buttons["Next"].isHittable)
        XCTAssertTrue(app.buttons["Next"].isEnabled)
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
