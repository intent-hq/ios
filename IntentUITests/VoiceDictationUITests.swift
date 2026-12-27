import XCTest

nonisolated final class VoiceDictationUITests: XCTestCase {
    private enum Fixture {
        static let timeout: TimeInterval = 15
        static let navigationSettleTime: TimeInterval = 2
        static let workspace = "Workspace agent design"
        static let agent = "Continue Spec Writer"
        static let transcript = "Add a settings page and keep the existing tests green."
        static let serverTranscript = "Rename the settings page and update its screenshots."
        static let maximumSwipes = 8
    }

    @MainActor
    func testRecordingBecomesAReviewableDraftInBothThemes() {
        for theme in ["light", "dark"] {
            let app = launch(voice: "ready", theme: theme)
            attach(app, "voice-keyboard-\(theme)")
            app.buttons["composer.dictate"].tap()

            let stop = app.buttons["voice.stop"]
            XCTAssertTrue(stop.appears(timeout: Fixture.timeout))
            attach(app, "voice-recording-\(theme)")
            stop.tap()

            let composer = app.textViews["composer.textView"]
            XCTAssertTrue(composer.appears(timeout: Fixture.timeout))
            XCTAssertEqual(composer.value as? String, Fixture.transcript, "The transcript is a draft, not a sent message")
            XCTAssertTrue(app.buttons["voice.talk"].isHittable)
            attach(app, "voice-draft-\(theme)")

            app.buttons["composer.send"].tap()
            XCTAssertTrue(composer.disappears(timeout: Fixture.timeout), "Voice mode returns to the Talk button after sending")
            XCTAssertTrue(app.buttons["voice.talk"].isHittable)
            attach(app, "voice-talk-\(theme)")

            app.buttons["voice.keyboard"].tap()
            XCTAssertTrue(app.keyboards.firstMatch.appears(timeout: Fixture.timeout))
            XCTAssertTrue(app.buttons["composer.dictate"].exists)
            app.terminate()
        }
    }

    @MainActor
    func testDiscardingARecordingOrTranscriptionLeavesNoDraft() {
        let app = launch(voice: "holdsTranscription")
        app.buttons["composer.dictate"].tap()
        XCTAssertTrue(app.buttons["voice.stop"].appears(timeout: Fixture.timeout))
        app.buttons["voice.cancel"].tap()

        let talk = app.buttons["voice.talk"]
        XCTAssertTrue(talk.appears(timeout: Fixture.timeout))
        talk.tap()
        XCTAssertTrue(app.buttons["voice.stop"].appears(timeout: Fixture.timeout))
        app.buttons["voice.stop"].tap()
        XCTAssertTrue(app.staticTexts["Transcribing…"].appears(timeout: Fixture.timeout))
        attach(app, "voice-transcribing-light")
        app.buttons["voice.cancel"].tap()
        XCTAssertTrue(talk.appears(timeout: Fixture.timeout))
        XCTAssertFalse(app.textViews["composer.textView"].exists)
    }

    @MainActor
    func testModelDownloadNeedsConsentAndCanBeCancelled() {
        let app = launch(voice: "downloading")
        app.buttons["composer.dictate"].tap()
        let prompt = app.alerts["Download voice model?"]
        XCTAssertTrue(prompt.appears(timeout: Fixture.timeout))
        attach(app, "voice-consent-light")
        prompt.buttons["Download"].tap()
        XCTAssertTrue(app.staticTexts["voice.installing"].appears(timeout: Fixture.timeout))
        attach(app, "voice-downloading-light")
        app.buttons["voice.cancelInstall"].tap()
        XCTAssertTrue(app.buttons["voice.talk"].appears(timeout: Fixture.timeout))
    }

    @MainActor
    func testFailuresKeepTheRecordingAndExplainMissingAccess() {
        var app = launch(voice: "fails")
        app.buttons["composer.dictate"].tap()
        XCTAssertTrue(app.buttons["voice.stop"].appears(timeout: Fixture.timeout))
        app.buttons["voice.stop"].tap()
        XCTAssertTrue(app.buttons["voice.retry"].appears(timeout: Fixture.timeout))
        attach(app, "voice-retry-light")
        app.terminate()

        app = launch(voice: "microphoneDenied")
        app.buttons["composer.dictate"].tap()
        XCTAssertTrue(app.buttons["voice.notice"].appears(timeout: Fixture.timeout))
        attach(app, "voice-microphone-denied-light")
    }

    @MainActor
    func testServerProviderIsOfferedBeforeAnyDownload() {
        for theme in ["light", "dark"] {
            let app = launch(voice: "server", theme: theme)
            app.buttons["composer.dictate"].tap()
            let provider = app.buttons["voice.engine.fal"]
            XCTAssertTrue(provider.appears(timeout: Fixture.timeout))
            XCTAssertTrue(app.buttons["voice.engine.onDevice"].isHittable)
            attach(app, "voice-choose-\(theme)")
            provider.tap()

            XCTAssertTrue(app.buttons["voice.stop"].appears(timeout: Fixture.timeout))
            app.buttons["voice.stop"].tap()
            let composer = app.textViews["composer.textView"]
            XCTAssertTrue(composer.appears(timeout: Fixture.timeout))
            XCTAssertEqual(composer.value as? String, Fixture.serverTranscript)
            app.buttons["composer.send"].tap()

            let talk = app.buttons["voice.talk"]
            XCTAssertTrue(talk.wait(for: \.isHittable, toEqual: true, timeout: Fixture.timeout))
            talk.tap()
            XCTAssertTrue(app.buttons["voice.stop"].appears(timeout: Fixture.timeout), "The choice is remembered")
            app.terminate()
        }
    }

    @MainActor
    func testSettingsChangeTheEngineAndManageTheLocalModel() {
        for theme in ["light", "dark"] {
            let app = XCUIApplication.intent()
            app.launchArguments += ["--demo-data", "--demo-voice=server", "-appThemePreference", theme]
            app.launch()
            app.openHomeAction("settings")

            let provider = app.buttons["voice.engine.fal"]
            XCTAssertTrue(provider.appears(timeout: Fixture.timeout))
            let download = app.buttons["settings.downloadVoiceModel"]
            for _ in 0..<Fixture.maximumSwipes where !download.isHittable { app.scrollViews["settings.scroll"].swipeUp() }
            provider.tap()
            XCTAssertTrue(provider.wait(for: \.isSelected, toEqual: true, timeout: Fixture.timeout))
            attach(app, "voice-settings-server-\(theme)")

            download.tap()
            let remove = app.buttons["settings.removeVoiceModel"]
            XCTAssertTrue(remove.appears(timeout: Fixture.timeout))
            let device = app.buttons["voice.engine.onDevice"]
            device.tap()
            XCTAssertTrue(device.wait(for: \.isSelected, toEqual: true, timeout: Fixture.timeout))
            XCTAssertFalse(provider.isSelected)
            attach(app, "voice-settings-device-\(theme)")

            remove.tap()
            app.buttons["Remove"].firstMatch.tap()
            XCTAssertTrue(download.appears(timeout: Fixture.timeout))
            app.terminate()
        }
    }

    @MainActor
    private func launch(voice: String, theme: String = "light") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication.intent()
        app.launchArguments += [
            "--demo-data", "--demo-design-scenario=composer", "--demo-voice=\(voice)", "-appThemePreference", theme
        ]
        app.launch()
        let workspace = app.staticTexts[Fixture.workspace].firstMatch
        XCTAssertTrue(workspace.appears(timeout: Fixture.timeout))
        workspace.tap()
        let agent = app.staticTexts[Fixture.agent].firstMatch
        XCTAssertTrue(agent.appears(timeout: Fixture.timeout))
        agent.tap()
        XCTAssertTrue(app.textViews["composer.textView"].appears(timeout: Fixture.timeout))
        RunLoop.current.run(until: Date().addingTimeInterval(Fixture.navigationSettleTime))
        return app
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
