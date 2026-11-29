import XCTest

private typealias LossFixture = ConnectionLossUITestFixture

extension ConnectionLossUITests {
    // MARK: - Helpers

    @MainActor @discardableResult
    func assertBanner(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let banner = app.buttons[LossFixture.bannerIdentifier]
        XCTAssertTrue(banner.appears(timeout: LossFixture.timeout), file: file, line: line)
        XCTAssertTrue(banner.isHittable, file: file, line: line)
        XCTAssertTrue(banner.label.contains("Read-only"), "Banner says read-only: \(banner.label)", file: file, line: line)
        XCTAssertFalse(app.buttons[LossFixture.homeIdentifier].exists, "No blocking screen while reconnecting", file: file, line: line)
        return banner
    }

    @MainActor
    func assertBannerTitle(_ title: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let banner = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label MATCHES %@", LossFixture.bannerIdentifier, title
        )).firstMatch
        XCTAssertTrue(banner.appears(timeout: LossFixture.timeout), "Banner title: \(title)", file: file, line: line)
    }

    @MainActor
    func tap(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.appears(timeout: LossFixture.timeout), app.debugDescription, file: file, line: line)
        element.tap()
    }
}
