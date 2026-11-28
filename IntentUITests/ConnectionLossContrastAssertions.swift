import XCTest

extension ConnectionLossUITests {
    @MainActor
    func assertFailureBackReturnsHome(in app: XCUIApplication, timeout: TimeInterval) {
        let back = app.buttons["connection-failure.home"]
        XCTAssertTrue(back.appears(timeout: timeout))
        XCTAssertEqual(back.label, "Back to Home")
        XCTAssertTrue(back.isHittable)
        XCTAssertLessThan(back.frame.maxX, app.frame.midX)
        XCTAssertLessThan(back.frame.maxY, app.staticTexts["Can’t Connect"].frame.minY)
        capture(app, named: "connection-failure-back")
        back.tap()
        let saved = app.buttons["pairing.saved-connections"]
        XCTAssertTrue(saved.appears(timeout: timeout))
        XCTAssertFalse(back.exists)
        XCTAssertFalse(app.staticTexts["Can’t Connect"].exists)
        capture(app, named: "connection-failure-returned-home")
    }

    @MainActor
    func capture(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "connection-loss-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
