import XCTest

nonisolated final class QuestionWizardUITests: XCTestCase {
    private static let timeout: TimeInterval = 15

    @MainActor
    func testAnswersStayStackedAcrossKeyboardSelectionAndBack() throws {
        let app = try openQuestions(scenario: "question-cards", collapsed: false)
        tap(app.buttons["question.skip"])
        XCTAssertTrue(app.staticTexts["Short answers"].appears(timeout: Self.timeout))
        let first = app.buttons["question.option.0"]
        let second = app.buttons["question.option.1"]
        XCTAssertTrue(second.appears(timeout: Self.timeout))
        assertStackedCards(first, second)
        tap(first)
        XCTAssertTrue(app.staticTexts["Short answers"].exists, "Selecting must wait for explicit Next")
        XCTAssertEqual(first.value as? String, "Selected")
        assertStackedCards(first, second)

        tap(answerField(in: app))
        XCTAssertTrue(app.keyboards.firstMatch.appears(timeout: Self.timeout))
        assertStackedCards(first, second)
        attachScreenshot("question-cards-stacked-keyboard", in: app)
        tapQuestionAction("question.next", in: app)
        XCTAssertTrue(app.staticTexts["Detailed answers"].appears(timeout: Self.timeout))
        tapQuestionAction("question.back", in: app)
        XCTAssertTrue(app.staticTexts["Short answers"].appears(timeout: Self.timeout))
        XCTAssertEqual(first.value as? String, "Selected")
        XCTAssertTrue(app.keyboards.firstMatch.isHittable)
        assertStackedCards(first, second)
    }

    @MainActor
    private func assertStackedCards(_ first: XCUIElement, _ second: XCUIElement) {
        XCTAssertLessThan(first.frame.maxY, second.frame.minY, "Answers must stay vertically stacked")
        XCTAssertEqual(first.frame.minX, second.frame.minX, accuracy: 1)
        XCTAssertEqual(first.frame.width, second.frame.width, accuracy: 1)
        XCTAssertGreaterThanOrEqual(first.frame.height, 44 - 0.001)
        XCTAssertGreaterThanOrEqual(second.frame.height, 44 - 0.001)
    }

    @MainActor
    func testSelectionFreeTextAndMultiSelectSurviveBackThenSend() throws {
        let app = try openQuestions()
        let composer = app.textViews["composer.textView"]
        tap(composer)
        composer.typeText("Keep this draft")
        tap(app.buttons["question.answer"])
        XCTAssertFalse(app.buttons["question.next"].isEnabled)
        XCTAssertFalse(app.buttons["question.back"].exists, "The first question has no Back control")
        tap(app.buttons["question.option.0"])
        XCTAssertTrue(app.staticTexts["Question One"].exists)
        tap(app.buttons["question.next"])
        XCTAssertTrue(app.staticTexts["Question Two"].appears(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["question.back"].isHittable)
        tapOption(0, in: app)
        tapOption(1, in: app)
        tap(app.buttons["question.back"])
        XCTAssertEqual(app.buttons["question.option.0"].value as? String, "Selected")

        tap(app.buttons["Write your own answer"])
        let editor = answerField(in: app)
        XCTAssertTrue(app.keyboards.firstMatch.appears(timeout: Self.timeout), "The plus button must focus the native field")
        tap(editor)
        editor.typeText("Only after review")
        XCTAssertEqual(editor.value as? String, "Only after review")
        tap(app.buttons["question.collapse"])
        XCTAssertTrue(app.buttons["question.answer"].appears(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["question.next"].exists, "The collapsed panel must be hidden from accessibility")
        XCTAssertTrue(app.textViews["composer.textView"].isHittable)
        assertKeyboardClosed(in: app)
        XCTAssertEqual(composer.value as? String, "Keep this draft")
        attachScreenshot("questions-collapsed-with-draft", in: app)
        tap(app.buttons["question.answer"])
        XCTAssertTrue(app.buttons["question.next"].appears(timeout: Self.timeout))
        XCTAssertEqual(editor.value as? String, "Only after review", "Collapsing must preserve the answer draft")
        XCTAssertEqual(app.buttons["question.option.0"].value as? String, "Selected")
        attachScreenshot("questions-reopened-with-draft", in: app)
        tap(app.buttons["question.next"])
        XCTAssertTrue(app.staticTexts["Question Two"].appears(timeout: Self.timeout))
        XCTAssertEqual(app.buttons["question.option.0"].value as? String, "Selected")
        XCTAssertEqual(app.buttons["question.option.1"].value as? String, "Selected")
        tap(app.buttons["question.back"])
        XCTAssertEqual(editor.value as? String, "Only after review", "Back must preserve the typed answer")
        XCTAssertFalse(app.buttons["question.back"].exists)
        tap(app.buttons["question.next"])
        XCTAssertTrue(app.staticTexts["Question Two"].appears(timeout: Self.timeout))
        tap(app.buttons["question.next"])

        assertSentMessage(in: app, contains: [
            "A: Yes, confirmed, (Other) Only after review",
            "A: Local tests, Hosted benchmark"
        ])
        XCTAssertTrue(app.buttons["question.next"].disappears(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["question.answer"].exists, "Submitting must remove the pending banner")
    }

    @MainActor
    func testCustomAnswersSubmitBesideTheKeyboardWithoutScrolling() throws {
        let app = try openQuestions()
        let composer = app.textViews["composer.textView"]
        tap(composer)
        composer.typeText("Keep this draft")
        tap(app.buttons["question.answer"])
        let editor = answerField(in: app)
        let submit = app.buttons["question.freeText.submit"]
        tap(editor)
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.appears(timeout: Self.timeout))
        editor.typeText(" \n")
        XCTAssertFalse(submit.exists, "Whitespace alone must not offer submission")
        let firstAnswer = "Use the staging repository\nand keep production unchanged"
        editor.typeText(firstAnswer)
        let typedAnswer = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", " \n" + firstAnswer), object: editor
        )
        XCTAssertEqual(XCTWaiter.wait(for: [typedAnswer], timeout: Self.timeout), .completed)
        XCTAssertEqual(editor.value as? String, " \n" + firstAnswer, "Return must preserve multiline answers")
        XCTAssertTrue(submit.appears(timeout: Self.timeout))
        XCTAssertEqual(submit.label, "Next")
        XCTAssertTrue(submit.isHittable)
        XCTAssertLessThanOrEqual(submit.frame.maxY, keyboard.frame.minY)
        attachScreenshot("questions-custom-answer-next", in: app)
        tap(submit)

        XCTAssertTrue(app.staticTexts["Question Two"].appears(timeout: Self.timeout))
        XCTAssertFalse(submit.exists, "The next question starts with an empty custom answer")
        editor.typeText("Run the focused checks")
        XCTAssertTrue(submit.appears(timeout: Self.timeout))
        XCTAssertEqual(submit.label, "Send")
        XCTAssertTrue(submit.isHittable)
        XCTAssertLessThanOrEqual(submit.frame.maxY, keyboard.frame.minY)
        attachScreenshot("questions-custom-answer-send", in: app)
        tap(submit)

        assertSentMessage(in: app, contains: [
            "A: (Other) " + firstAnswer,
            "A: (Other) Run the focused checks"
        ])
        XCTAssertTrue(submit.disappears(timeout: Self.timeout))
        XCTAssertFalse(app.buttons["question.answer"].exists)
        assertKeyboardClosed(in: app)
    }

    @MainActor
    func testDismissRequiresConfirmationAndCancelPreservesQuestions() throws {
        let app = try openQuestions()
        let transcript = app.scrollViews["transcript.scrollView"]
        let lastTool = app.buttons["3 tool calls"]
        XCTAssertTrue(waitUntilVisible(lastTool, in: transcript, timeout: Self.timeout))
        tap(app.buttons["question.dismiss"])
        let confirmation = app.sheets["Dismiss questions?"]
        XCTAssertTrue(confirmation.appears(timeout: Self.timeout))
        XCTAssertTrue(confirmation.buttons["Dismiss questions"].isHittable)
        let cancel = confirmation.buttons["Cancel"]
        if cancel.exists {
            tap(cancel)
        } else {
            cancelQuestionPopover(in: app)
        }
        XCTAssertTrue(confirmation.disappears(timeout: Self.timeout))
        XCTAssertTrue(app.buttons["question.answer"].appears(timeout: Self.timeout))
        tap(app.buttons["question.dismiss"])
        XCTAssertTrue(confirmation.appears(timeout: Self.timeout))
        tap(confirmation.buttons["Dismiss questions"])
        XCTAssertTrue(app.buttons["question.answer"].disappears(timeout: Self.timeout))
        XCTAssertTrue(app.textViews["composer.textView"].firstMatch.appears(timeout: Self.timeout))
        attachScreenshot("questions-dismissed-transcript", in: app)
        XCTAssertTrue(isVisible(lastTool, in: transcript), "The transcript tail must remain visible after dismissal")
    }
}

extension QuestionWizardUITests {
    @MainActor
    private func assertKeyboardClosed(in app: XCUIApplication) {
        XCTAssertTrue(app.keyboards.firstMatch.disappears(timeout: Self.timeout), "Finishing questions must dismiss the keyboard")
        let composer = app.textViews["composer.textView"]
        XCTAssertTrue(composer.appears(timeout: Self.timeout))
        XCTAssertEqual(composer.value(forKey: "hasKeyboardFocus") as? Bool, false, "The main composer must wait for an explicit tap to focus")
        let reopened = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: app.keyboards.firstMatch)
        reopened.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [reopened], timeout: 2), .completed, "The keyboard must not reopen after the panel collapses")
    }

    @MainActor
    private func attachScreenshot(_ name: String, in app: XCUIApplication) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    private func cancelQuestionPopover(in app: XCUIApplication) {
        let popover = app.popovers.containing(.sheet, identifier: "Dismiss questions?").element
        let dismissRegion = app.otherElements["PopoverDismissRegion"]
        XCTAssertTrue(popover.exists)
        XCTAssertTrue(dismissRegion.exists)
        XCTAssertTrue(dismissRegion.isHittable)

        let regionFrame = dismissRegion.frame.intersection(app.frame)
        let popoverFrame = popover.frame
        XCTAssertGreaterThan(popoverFrame.minX, regionFrame.minX)
        let point = CGPoint(x: (regionFrame.minX + popoverFrame.minX) / 2, y: popoverFrame.midY)
        XCTAssertTrue(regionFrame.contains(point))
        XCTAssertFalse(popoverFrame.contains(point), "Cancellation must not tap a confirmation action")
        dismissRegion
            .coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(
                dx: point.x - dismissRegion.frame.minX,
                dy: point.y - dismissRegion.frame.minY
            ))
            .tap()
        XCTAssertTrue(dismissRegion.disappears(timeout: Self.timeout))
    }

    @MainActor
    private func openQuestions(scenario: String = "question-flow", collapsed: Bool = true) throws -> XCUIApplication {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Workspace phone presentation")
        continueAfterFailure = false
        let app = XCUIApplication.intent()
        app.launchArguments += ["--demo-data", "--demo-design-scenario=\(scenario)"]
        app.launch()
        tap(app.staticTexts["Workspace agent design"].firstMatch)
        tap(app.staticTexts["Continue Spec Writer"].firstMatch)
        XCTAssertTrue(app.buttons["question.answer"].appears(timeout: Self.timeout))
        if !collapsed { tap(app.buttons["question.answer"]) }
        return app
    }

    @MainActor
    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.appears(timeout: Self.timeout))
        element.tap()
    }

    @MainActor private func answerField(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "question.freeText").firstMatch
    }

    @MainActor
    private func tapQuestionAction(_ identifier: String, in app: XCUIApplication) {
        let button = app.buttons[identifier]
        XCTAssertTrue(button.appears(timeout: Self.timeout))
        let scroll = app.scrollViews.containing(.button, identifier: "question.option.0").firstMatch
        if scroll.exists {
            for _ in 0..<4 {
                if scroll.frame.contains(button.frame) { break }
                scroll.swipeUp()
            }
            XCTAssertTrue(scroll.frame.contains(button.frame), "The complete action must be reachable by vertical scrolling")
        }
        XCTAssertLessThanOrEqual(button.frame.maxY, answerField(in: app).frame.minY)
        XCTAssertTrue(button.isHittable)
        tap(button)
    }

    @MainActor
    private func tapOption(_ index: Int, in app: XCUIApplication) {
        let option = app.buttons["question.option.\(index)"]
        XCTAssertTrue(option.appears(timeout: Self.timeout))
        if !option.isHittable {
            app.scrollViews.containing(.button, identifier: "question.option.0").firstMatch.swipeUp()
        }
        tap(option)
    }

    @MainActor
    private func assertSentMessage(in app: XCUIApplication, contains fragments: [String]) {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: fragments.map { fragment in
            NSPredicate(format: "label CONTAINS %@", fragment)
        })
        let sent = app.descendants(matching: .any).matching(predicate).firstMatch
        XCTAssertTrue(sent.appears(timeout: Self.timeout), "Submitted answers were not echoed by the demo RPC")
        attachScreenshot("questions-submitted-transcript", in: app)
        let transcript = app.scrollViews["transcript.scrollView"]
        XCTAssertTrue(transcript.frame.intersects(sent.frame), "Submitted answers must be visible without scrolling")
        let opened = OpenConversation(lastMessage: sent, goToEnd: app.buttons["transcript.goToEnd"], transcript: transcript)
        assertRestsAtBottom(
            lastRow: sent,
            named: "submitted answers",
            endRow: .thinkingIndicator(in: app),
            in: opened,
            context: "after answering questions"
        )
    }
}
