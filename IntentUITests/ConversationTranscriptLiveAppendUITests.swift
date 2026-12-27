import XCTest

nonisolated final class ConversationTranscriptLiveAppendUITests: XCTestCase {
    private static let appendTriggerArgumentPrefix = "--demo-chat-append-trigger-file="
    private static let appendedRowCount = 2
    private static let scrollUpSwipes = 2
    private static let readingRowSteadyTimeout: TimeInterval = 5
    private static let readingRowSteadyTolerance: CGFloat = 0.5
    private static let afterAppendQuietWindow: TimeInterval = 2

    // swiftlint:disable test_case_accessibility
    let hooksRowTriggerFile = FileManager.default.temporaryDirectory
        .appendingPathComponent("transcript-live-append-hooks-\(UUID().uuidString).trigger")
    let appendTriggerFile = FileManager.default.temporaryDirectory
        .appendingPathComponent("transcript-live-append-\(UUID().uuidString).trigger")
    // swiftlint:enable test_case_accessibility

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        try? FileManager.default.removeItem(at: appendTriggerFile)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: appendTriggerFile)
        try? FileManager.default.removeItem(at: hooksRowTriggerFile)
        try super.tearDownWithError()
    }

    @MainActor
    func testRowsAppendedWhileScrolledUpLeaveTheReadingPositionInPlace() throws {
        let app = launchDemoApp(
            hooksRowTriggerFile: hooksRowTriggerFile,
            extraArguments: [Self.appendTriggerArgumentPrefix + appendTriggerFile.path]
        )
        let opened = openLongConversation(in: app)
        swipeDown(opened.transcript, times: Self.scrollUpSwipes)
        XCTAssertTrue(
            opened.goToEnd.appears(timeout: Fixture.settleTimeout),
            "Go to End did not appear after scrolling up — " + followReport(in: opened)
        )
        let (readingRow, readingTop) = try steadyReadingRow(in: opened)
        let countBefore = try XCTUnwrap(historyCount(in: opened), followReport(in: opened))
        add(transcriptScreenshot(in: app, named: "Transcript-Live-Append-Before"))

        try Data().write(to: appendTriggerFile)
        XCTAssertTrue(
            waitUntil(timeout: Fixture.settleTimeout) {
                historyCount(in: opened) == countBefore + Self.appendedRowCount
            },
            "the wake row and the reply never reached the transcript — " + followReport(in: opened)
        )
        RunLoop.current.run(until: Date().addingTimeInterval(Self.afterAppendQuietWindow))
        add(transcriptScreenshot(in: app, named: "Transcript-Live-Append-After"))

        let readingFrame = try XCTUnwrap(
            frame(of: readingRow),
            "the row being read left the accessibility hierarchy — "
                + restingState(of: readingRow, named: "reading row", in: opened)
        )
        XCTAssertEqual(
            readingFrame.minY,
            readingTop,
            accuracy: Fixture.rePinTolerance,
            "appending rows moved the row being read — "
                + restingState(of: readingRow, named: "reading row", in: opened)
        )
        XCTAssertTrue(opened.goToEnd.exists, "Go to End disappeared after rows were appended while scrolled up")
    }

    @MainActor
    private func steadyReadingRow(in opened: OpenConversation) throws -> (XCUIElement, CGFloat) {
        var selected: XCUIElement?
        XCTAssertTrue(waitUntil(timeout: Fixture.settleTimeout) {
            guard let candidate = rows(intersecting: opened.transcript).first(where: { isInside($0, opened.transcript) }),
                  let label = (try? candidate.snapshot())?.label, !label.isEmpty else { return false }
            let matches = opened.transcript.staticTexts.matching(NSPredicate(format: "label == %@", label))
            guard matches.count == 1 else { return false }
            selected = matches.firstMatch
            return true
        }, "no uniquely labelled row is fully on screen after scrolling up")
        let row = try XCTUnwrap(selected)
        let top = try XCTUnwrap(waitUntilSteady(
            timeout: Self.readingRowSteadyTimeout,
            tolerance: Self.readingRowSteadyTolerance
        ) { frame(of: row)?.minY ?? .nan }, "the row being read kept moving after scrolling up")
        return (row, top)
    }

    @MainActor
    private func historyCount(in opened: OpenConversation) -> Int? {
        let prefix = "historyCount="
        return followReport(in: opened).split(separator: " ")
            .first { $0.hasPrefix(prefix) }
            .flatMap { Int($0.dropFirst(prefix.count)) }
    }
}
