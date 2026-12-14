import XCTest

nonisolated final class WorkspaceListMenuUITests: XCTestCase {
    private static let timeout: TimeInterval = 15

    @MainActor
    func testEmptyWorkspaceButtonOpensCreationAndReturns() {
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait }
        for appearance in ["light", "dark"] {
            let app = launchWorkspaces(arguments: ["--demo-empty-workspaces", "-appThemePreference", appearance])
            let create = app.buttons["workspaces.empty.create"]
            XCTAssertTrue(create.appears(timeout: Self.timeout))
            XCTAssertTrue(create.isEnabled)
            capture(app, named: "empty-workspaces-\(appearance)")
            XCTAssertTrue(create.wait(for: \.isHittable, toEqual: true, timeout: Self.timeout))
            create.tap()
            closeCreation(in: app)
            XCTAssertTrue(create.appears(timeout: Self.timeout))
            app.buttons["workspaces.search.open"].tap()
            let search = app.textFields["workspaces.search.field"]
            XCTAssertTrue(search.appears(timeout: Self.timeout))
            search.typeText("no-matching-workspace")
            XCTAssertTrue(create.disappears(timeout: Self.timeout))
            app.buttons["workspaces.search.cancel"].tap()
            XCTAssertTrue(create.appears(timeout: Self.timeout))
            app.terminate()
        }
    }

    @MainActor
    func testNewWorkspaceMenuOpensCreationAndReturns() {
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait }
        for appearance in ["light", "dark"] {
            let app = launchWorkspaces(arguments: ["-appThemePreference", appearance])
            let workspace = app.staticTexts["Add usage analytics dashboard"].firstMatch
            XCTAssertTrue(workspace.appears(timeout: Self.timeout))
            XCTAssertFalse(app.buttons["workspaces.empty.create"].exists)
            let floatingCreate = app.buttons["workspaces.create"]
            let usesFloatingCreate = floatingCreate.exists
            let create: XCUIElement
            if usesFloatingCreate {
                create = floatingCreate
            } else {
                app.buttons["workspaces.menu"].tap()
                create = app.buttons["workspaces.menu.create"]
                XCTAssertTrue(create.appears(timeout: Self.timeout))
            }
            XCTAssertTrue(create.isEnabled)
            capture(app, named: "new-workspace-menu-\(appearance)")
            create.tap()
            closeCreation(in: app)
            XCTAssertTrue(workspace.appears(timeout: Self.timeout))
            XCTAssertTrue(app.buttons[usesFloatingCreate ? "workspaces.create" : "workspaces.menu"].isHittable)
            if UIDevice.current.userInterfaceIdiom == .pad {
                let railCreate = app.buttons["ipad.rail.createWorkspace"]
                XCTAssertTrue(railCreate.wait(for: \.isHittable, toEqual: true, timeout: Self.timeout))
                railCreate.tap()
                closeCreation(in: app)
                XCTAssertTrue(workspace.appears(timeout: Self.timeout))
            }
            app.terminate()
        }
    }

    @MainActor
    private func launchWorkspaces(arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication.intent()
        app.launchArguments += ["--demo-data", "--demo-settings", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchArguments += arguments
        app.launch()
        let menu = app.buttons.matching(NSPredicate(format: "identifier IN %@", ["workspaces.menu", "workspaces.create"])).firstMatch
        if UIDevice.current.userInterfaceIdiom == .pad, !menu.appears(timeout: 2) {
            let showSidebar = app.buttons["Show Sidebar"]
            XCTAssertTrue(showSidebar.appears(timeout: Self.timeout))
            showSidebar.tap()
        }
        XCTAssertTrue(menu.appears(timeout: Self.timeout))
        let allowNotifications = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
        if allowNotifications.appears(timeout: 2) { allowNotifications.tap() }
        return app
    }

    @MainActor
    private func closeCreation(in app: XCUIApplication) {
        let title = app.staticTexts["creation.repositoryTitle"]
        XCTAssertTrue(title.appears(timeout: Self.timeout))
        app.buttons["creation.close"].tap()
        XCTAssertTrue(title.disappears(timeout: Self.timeout))
    }

    @MainActor
    private func connection(_ name: String, in container: XCUIElement) -> XCUIElement {
        container.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "connection-switcher.connection.", name)).firstMatch
    }

    @MainActor
    private func capture(_ app: XCUIApplication, named name: String) {
        let screenshot = UIDevice.current.userInterfaceIdiom == .pad ? XCUIScreen.main.screenshot() : app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
