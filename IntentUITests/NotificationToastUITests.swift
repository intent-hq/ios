import XCTest

nonisolated final class NotificationToastUITests: XCTestCase {
    private enum Fixture {
        static let timeout: TimeInterval = 30
        static let appearances = ["light", "dark"]
        static let toastKinds: [(rawValue: String, action: String)] = [
            ("completed", "completed"),
            ("blocker", "reported a blocker"),
            ("discussion", "requested a discussion"),
            ("question", "asked a question")
        ]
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
    func testNotificationToastKindsRenderInBothThemes() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone notification toast captures")
        for appearance in Fixture.appearances {
            for entry in Fixture.toastKinds {
                let app = XCUIApplication.intent(animations: false)
                app.launchArguments = [
                    "--demo-data",
                    "--demo-toast",
                    "--demo-toast-kind=\(entry.rawValue)",
                    "-appThemePreference",
                    appearance
                ]
                app.launch()
                let label = "Add usage analytics dashboard: Dashboard Implementor \(entry.action)"
                let toast = app.buttons[label]
                XCTAssertTrue(toast.appears(timeout: Fixture.timeout), "Missing \(entry.rawValue) toast in \(appearance)")
                XCTAssertTrue(toast.isHittable)
                capture(app, name: "notification-toast-\(entry.rawValue)-\(appearance)")
                app.terminate()
            }
        }
    }

    @MainActor
    private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
