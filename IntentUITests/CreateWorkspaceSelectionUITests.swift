import XCTest

nonisolated final class CreateWorkspaceSelectionUITests: XCTestCase {
    private static let elementTimeout: TimeInterval = 15

    @MainActor
    func testRepositorySelectionSearchAndClose() {
        continueAfterFailure = false
        let app = XCUIApplication.intent()
        app.launchArguments = ["--demo-data", "--demo-recent-repos"]
        app.launchArguments += ["-appThemePreference", ProcessInfo.processInfo.environment["INTENT_UITEST_APPEARANCE"] ?? "light"]
        app.launch()
        app.openHomeAction("workspace")
        let title = app.staticTexts["creation.repositoryTitle"]
        XCTAssertTrue(title.appears(timeout: Self.elementTimeout))
        XCTAssertFalse(app.buttons["Next"].exists)
        let repository = app.buttons["creation.repository.nova-labs/console"]
        XCTAssertTrue(repository.appears(timeout: Self.elementTimeout))
        repository.tap()
        checkBranchStep(in: app, repository: "nova-labs/console")
        app.buttons["creation.branch.feature/docs"].tap()
        app.buttons["creation.branchBack"].tap()
        XCTAssertTrue(repository.appears(timeout: Self.elementTimeout))
        XCTAssertTrue(repository.isSelected)
        repository.tap()
        checkBranchStep(in: app, repository: "nova-labs/console", branch: "feature/docs")
        app.buttons["creation.branchBack"].tap()
        XCTAssertTrue(repository.appears(timeout: Self.elementTimeout))

        selectRepositoryThroughSearch(in: app, previous: repository)
        selectRemoteRepository(in: app, previous: repository)
        let close = app.buttons["creation.close"]
        XCTAssertTrue(close.appears(timeout: Self.elementTimeout))
        XCTAssertFalse(app.buttons["Next"].exists)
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
        attachEvidence(in: app, name: "repository-picker")
        app.buttons["creation.repositorySearch.open"].tap()
        XCTAssertTrue(search.appears(timeout: Self.elementTimeout))
        XCTAssertTrue(app.keyboards.firstMatch.appears(timeout: Self.elementTimeout))
        XCTAssertFalse(app.buttons["creation.close"].exists)
        XCTAssertFalse(app.buttons["Next"].exists)
        attachEvidence(in: app, name: "repository-search-opened")
        XCTAssertEqual(previous.frame.minY, initialRowY, accuracy: 1)
        XCTAssertTrue(previous.isHittable)
        search.typeText("docs")
        let docs = app.buttons["creation.repository.nova-labs/docs"]
        XCTAssertTrue(docs.appears(timeout: Self.elementTimeout))
        XCTAssertTrue(previous.disappears(timeout: Self.elementTimeout))
        XCTAssertTrue(docs.isHittable)
        attachEvidence(in: app, name: "repository-search-results")
        docs.tap()
        checkBranchStep(in: app, repository: "nova-labs/docs")
        attachEvidence(in: app, name: "repository-branches")
        returnToPicker(in: app, selected: docs, previous: previous)
        attachEvidence(in: app, name: "repository-selected")
        app.buttons["creation.repositorySearch.open"].tap()
        XCTAssertTrue(search.appears(timeout: Self.elementTimeout))
        XCTAssertEqual(search.value as? String, "Search repositories")
        search.typeText("docs")
        XCTAssertTrue(previous.disappears(timeout: Self.elementTimeout))
        app.buttons["creation.repositorySearch.clear"].tap()
        XCTAssertTrue(previous.appears(timeout: Self.elementTimeout))
        XCTAssertTrue(docs.isSelected)
        docs.tap()
        checkBranchStep(in: app, repository: "nova-labs/docs")
        returnToPicker(in: app, selected: docs, previous: previous)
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
        remote.tap()
        checkBranchStep(in: app, repository: "nova-labs/archive")
        returnToPicker(in: app, selected: remote, previous: previous)
        attachEvidence(in: app, name: "repository-remote-selected")
    }

    @MainActor
    private func checkBranchStep(in app: XCUIApplication, repository: String, branch: String = "main") {
        XCTAssertTrue(app.staticTexts["creation.branchTitle"].appears(timeout: Self.elementTimeout))
        XCTAssertTrue(app.textFields["creation.repositorySearch.field"].disappears(timeout: Self.elementTimeout))
        XCTAssertTrue(app.keyboards.firstMatch.disappears(timeout: Self.elementTimeout))
        let selected = app.buttons["creation.branch.\(branch)"]
        XCTAssertTrue(selected.appears(timeout: Self.elementTimeout))
        XCTAssertTrue(selected.isSelected)
        let source = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", repository, repository)
        XCTAssertTrue(app.descendants(matching: .any).matching(source).firstMatch.exists)
        XCTAssertTrue(app.buttons["Next"].isHittable)
        XCTAssertTrue(app.buttons["Next"].isEnabled)
    }

    @MainActor
    private func returnToPicker(in app: XCUIApplication, selected result: XCUIElement, previous: XCUIElement) {
        app.buttons["creation.branchBack"].tap()
        XCTAssertTrue(previous.appears(timeout: Self.elementTimeout))
        XCTAssertFalse(previous.isSelected)
        XCTAssertTrue(result.isSelected)
        XCTAssertTrue(result.isHittable)
        XCTAssertLessThan(result.frame.minY, previous.frame.minY)
        XCTAssertFalse(app.buttons["Next"].exists)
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
