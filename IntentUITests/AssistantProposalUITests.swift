import XCTest

nonisolated final class AssistantProposalUITests: XCTestCase {
    private static let timeout: TimeInterval = 30

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        continueAfterFailure = true
        try super.tearDownWithError()
    }

    @MainActor
    func testDismissProposal() {
        let app = openAssistant(arguments: ["--demo-assistant-proposal"])
        let dismiss = app.buttons["proposal.dismiss"]
        XCTAssertTrue(dismiss.appears(timeout: Self.timeout))
        dismiss.tap()
        let confirm = app.buttons["Dismiss proposal"]
        XCTAssertTrue(confirm.appears(timeout: Self.timeout))
        confirm.tap()
        let outcome = app.staticTexts["proposal.outcome"]
        XCTAssertTrue(outcome.appears(timeout: Self.timeout))
        XCTAssertEqual(outcome.label, "Dismissed")
    }

    @MainActor
    func testCreateWorkspaceFromProposalAndOpenIt() {
        let app = openAssistant(arguments: ["--demo-assistant-workspace-proposal"])
        let apply = app.buttons["proposal.apply"]
        XCTAssertTrue(apply.appears(timeout: Self.timeout))
        XCTAssertTrue(apply.wait(for: \.isEnabled, toEqual: true, timeout: Self.timeout))
        XCTAssertEqual(apply.label, "Create")
        captureSwitches(in: app, name: "Workspace proposal review")
        let source = app.buttons["proposal.source"]
        XCTAssertEqual(source.value as? String, "/repos/intent, main")
        source.tap()
        let defaultBranch = app.buttons["Repository default"]
        XCTAssertTrue(defaultBranch.appears(timeout: Self.timeout))
        defaultBranch.tap()
        XCTAssertTrue(defaultBranch.disappears(timeout: Self.timeout))
        XCTAssertEqual(source.value as? String, "/repos/intent, Repository default")
        let model = app.buttons["creation.modelPicker"]
        XCTAssertEqual(model.value as? String, "Named Model")
        XCTAssertEqual(app.buttons["creation.reasoningPicker"].value as? String, "high")
        model.tap()
        let defaultModel = app.buttons["Default (Default Model)"]
        XCTAssertTrue(defaultModel.appears(timeout: Self.timeout))
        defaultModel.tap()
        XCTAssertTrue(defaultModel.disappears(timeout: Self.timeout))
        XCTAssertEqual(model.value as? String, "Default (Default Model)")
        apply.tap()
        let outcome = app.staticTexts["proposal.outcome"]
        XCTAssertTrue(outcome.appears(timeout: Self.timeout))
        XCTAssertEqual(outcome.label, "Workspace created")
        let open = app.buttons["proposal.openWorkspace"]
        XCTAssertTrue(open.exists)
        captureSwitches(in: app, name: "Workspace proposal created")
        open.tap()
        XCTAssertTrue(open.disappears(timeout: Self.timeout))
        XCTAssertTrue(app.staticTexts["Investigate Mermaid tests"].firstMatch.appears(timeout: Self.timeout))
    }

    @MainActor
    private func captureSwitches(in app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func openAssistant(arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication.intent()
        app.launchArguments += ["--demo-data"] + arguments
        app.launch()
        let launcher = app.buttons["intent.menu.open"]
        XCTAssertTrue(launcher.appears(timeout: Self.timeout))
        launcher.tap()
        let assistantTile = app.buttons["intent.menu.assistant"]
        XCTAssertTrue(assistantTile.appears(timeout: Self.timeout))
        assistantTile.tap()
        app.openFirstAssistantThreadIfIndexed()
        return app
    }
}
