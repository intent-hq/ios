import XCTest

nonisolated final class AssistantNavigationUITests: XCTestCase {
    private enum Fixture {
        static let timeout: TimeInterval = 30
        static let dismissDuration: TimeInterval = 0.1
        static let dismissEnd: CGFloat = 0.9
        static let indexProbe: TimeInterval = 2
        static let workspaceTitle = "Deflake payment integration tests"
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
    func testAssistantButtonOpensAndReturnsToWorkspaces() {
        let app = XCUIApplication.intent()
        app.launchArguments += ["--demo-data"]
        app.launchArguments += ["-appThemePreference", ProcessInfo.processInfo.environment["INTENT_UITEST_APPEARANCE"] ?? "light"]
        app.launch()

        showWorkspaceList(in: app)
        let isCompact = !app.navigationBars["Workspaces"].exists
        let workspace = app.staticTexts[Fixture.workspaceTitle].firstMatch
        XCTAssertTrue(workspace.appears(timeout: Fixture.timeout))
        let launcher = app.buttons["intent.menu.open"]
        XCTAssertTrue(launcher.isHittable)
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        keepScreenshot(of: app, named: "Workspace list with Assistant button")
        launcher.tap()
        let assistantTile = app.buttons["intent.menu.assistant"]
        XCTAssertTrue(assistantTile.appears(timeout: Fixture.timeout))
        assistantTile.tap()
        let isIndexed = app.assistantIndexTitle().appears(timeout: Fixture.indexProbe)
        app.openFirstAssistantThreadIfIndexed()
        let actions = app.buttons["assistant.actions"]
        XCTAssertTrue(actions.appears(timeout: Fixture.timeout))
        XCTAssertTrue(app.tabBars.firstMatch.disappears(timeout: Fixture.timeout))
        let transcript = app.scrollViews["transcript.scrollView"].firstMatch
        XCTAssertTrue(transcript.appears(timeout: Fixture.timeout))
        let header = isCompact
            ? app.otherElements["assistant.header"].firstMatch
            : app.navigationBars["Assistant"].firstMatch
        XCTAssertTrue(header.appears(timeout: Fixture.timeout))
        XCTAssertTrue(app.buttons["assistant.newConversation"].isHittable)
        XCTAssertFalse(app.buttons["conversation.back"].exists)
        if isCompact {
            XCTAssertFalse(app.navigationBars["Assistant"].exists)
            XCTAssertEqual(header.staticTexts.matching(NSPredicate(format: "label == %@", "Assistant")).count, 1)
        }
        keepScreenshot(of: app, named: "Global Assistant on iOS")

        let sheetTop = header.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
        sheetTop.press(forDuration: Fixture.dismissDuration, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: Fixture.dismissEnd)))
        XCTAssertTrue(actions.disappears(timeout: Fixture.timeout))
        XCTAssertTrue((isIndexed ? app.firstAssistantThreadRow() : workspace).appears(timeout: Fixture.timeout))
        XCTAssertTrue(launcher.isHittable)
        XCTAssertFalse(app.tabBars.firstMatch.exists)

        if isIndexed {
            app.firstAssistantThreadRow().tap()
        } else {
            launcher.tap()
            XCTAssertTrue(assistantTile.appears(timeout: Fixture.timeout))
            assistantTile.tap()
        }
        XCTAssertTrue(transcript.appears(timeout: Fixture.timeout))
        XCTAssertTrue(actions.exists)
    }

    @MainActor
    private func keepScreenshot(of app: XCUIApplication, named name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    private func showWorkspaceList(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["intent.menu.open"].appears(timeout: Fixture.timeout))
        let sidebar = app.navigationBars.buttons["Show Sidebar"]
        if sidebar.exists { sidebar.tap() }
        XCTAssertTrue(app.staticTexts[Fixture.workspaceTitle].firstMatch.appears(timeout: Fixture.timeout), app.debugDescription)
    }

    @MainActor
    func testAssistantPageListsChatsAndPlusStartsNewChat() throws {
        let app = XCUIApplication.intent()
        app.launchArguments += ["--demo-data", "--demo-assistant-history"]
        app.launchArguments += ["-appThemePreference", ProcessInfo.processInfo.environment["INTENT_UITEST_APPEARANCE"] ?? "dark"]
        app.launch()
        let launcher = app.buttons["intent.menu.open"]
        XCTAssertTrue(launcher.appears(timeout: Fixture.timeout))
        launcher.tap()
        app.buttons["intent.menu.assistant"].tap()
        try XCTSkipUnless(app.assistantIndexTitle().appears(timeout: Fixture.indexProbe), "The Assistant page is iPhone only")
        let existingThread = app.buttons["assistant.list.thread.demo-agent-assistant"]
        XCTAssertTrue(existingThread.appears(timeout: Fixture.timeout))
        let createdThread = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "assistant.list.thread.demo-assistant-created-")).firstMatch
        XCTAssertFalse(createdThread.exists)
        XCTAssertFalse(app.buttons["workspaces.menu"].exists)
        XCTAssertFalse(app.buttons["workspaces.create"].exists)
        let create = app.buttons["assistant.create"]
        XCTAssertTrue(create.wait(for: \.isEnabled, toEqual: true, timeout: Fixture.timeout))
        let listScreenshot = XCTAttachment(screenshot: app.screenshot())
        listScreenshot.name = "Assistant conversation list"
        listScreenshot.lifetime = .keepAlways
        add(listScreenshot)

        create.tap()
        let header = app.otherElements["assistant.header"].firstMatch
        XCTAssertTrue(header.appears(timeout: Fixture.timeout))
        let sheetTop = header.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
        sheetTop.press(forDuration: Fixture.dismissDuration, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: Fixture.dismissEnd)))
        XCTAssertTrue(header.disappears(timeout: Fixture.timeout))
        XCTAssertTrue(app.assistantIndexTitle().exists)
        XCTAssertTrue(createdThread.appears(timeout: Fixture.timeout))
        XCTAssertTrue(existingThread.exists)
        XCTAssertLessThan(createdThread.frame.minY, existingThread.frame.minY)
    }

    @MainActor
    func testNewConversationIsAvailableWithoutScrollingHistory() {
        let app = XCUIApplication.intent()
        app.launchArguments += ["--demo-data", "--demo-assistant-history"]
        app.launch()
        let launcher = app.buttons["intent.menu.open"]
        XCTAssertTrue(launcher.appears(timeout: Fixture.timeout))
        launcher.tap()
        let assistantTile = app.buttons["intent.menu.assistant"]
        XCTAssertTrue(assistantTile.appears(timeout: Fixture.timeout))
        assistantTile.tap()
        app.openFirstAssistantThreadIfIndexed()

        let greeting = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "I can help you plan and follow up")
        ).firstMatch
        XCTAssertTrue(greeting.appears(timeout: Fixture.timeout))
        let newConversation = app.buttons["assistant.newConversation"]
        XCTAssertTrue(newConversation.isHittable)
        let newConversationLabel = newConversation.label
        newConversation.tap()
        XCTAssertTrue(greeting.disappears(timeout: Fixture.timeout))

        app.buttons["assistant.actions"].tap()
        let history = app.buttons["assistant.conversations"]
        XCTAssertTrue(history.appears(timeout: Fixture.timeout))
        history.tap()
        let menuAction = UIDevice.current.userInterfaceIdiom == .phone
            ? app.buttons["assistant.history.newConversation"]
            : app.collectionViews.buttons[newConversationLabel]
        XCTAssertTrue(menuAction.appears(timeout: Fixture.timeout))
        XCTAssertTrue(menuAction.isHittable, app.debugDescription)
        menuAction.tap()
        XCTAssertTrue(newConversation.appears(timeout: Fixture.timeout))
        XCTAssertTrue(newConversation.isHittable)
    }

    @MainActor
    func testWorkspaceBlockOpensWorkspaceOverview() {
        let app = XCUIApplication.intent()
        app.launchArguments += ["--demo-data", "--demo-assistant-workspace-links"]
        app.launch()
        let launcher = app.buttons["intent.menu.open"]
        XCTAssertTrue(launcher.appears(timeout: Fixture.timeout))
        launcher.tap()
        let assistantTile = app.buttons["intent.menu.assistant"]
        XCTAssertTrue(assistantTile.appears(timeout: Fixture.timeout))
        assistantTile.tap()
        app.openFirstAssistantThreadIfIndexed()
        let link = app.buttons["assistant.workspace.demo-ws-flaky-tests"]
        XCTAssertTrue(link.appears(timeout: Fixture.timeout))
        XCTAssertTrue(link.label.contains(Fixture.workspaceTitle))
        XCTAssertFalse(app.buttons["assistant.workspace.missing-workspace"].isEnabled)
        XCTAssertTrue(app.staticTexts["Ready when you are."].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Assistant workspace links"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        link.tap()
        XCTAssertTrue(app.staticTexts["Test Stabilizer"].firstMatch.appears(timeout: Fixture.timeout))
        XCTAssertTrue(app.buttons["assistant.actions"].disappears(timeout: Fixture.timeout))
    }
}
