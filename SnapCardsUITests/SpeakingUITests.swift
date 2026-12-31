import XCTest

@MainActor
final class SpeakingUITests: XCTestCase {
    func testMarkCloseReopenRetryAndMaster() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "home", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        func tap(_ name: String) {
            let button = app.buttons[name]
            XCTAssertTrue(button.waitForExistence(timeout: 15), name)
            button.tap()
        }
        tap("Seasonal words")
        tap("speakingStart")
        let prompt = app.staticTexts["speakingPrompt"]
        let answer = app.staticTexts["speakingAnswer"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        XCTAssertEqual(prompt.label, "木漏れ日")
        XCTAssertFalse(answer.exists)
        XCTAssertFalse(app.buttons["speakingMastered"].exists)
        tap("speakingReveal")
        XCTAssertTrue(answer.waitForExistence(timeout: 10))
        XCTAssertTrue(answer.label.contains("Sunlight filtering through leaves"))
        tap("speakingAgain")
        XCTAssertTrue(app.buttons["speakingReveal"].waitForExistence(timeout: 10))
        XCTAssertEqual(prompt.label, "夕焼け")
        tap("speakingClose")
        tap("speakingRetry")
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        XCTAssertEqual(prompt.label, "木漏れ日")
        XCTAssertEqual(app.staticTexts["speakingPosition"].label, "1 / 1")
        XCTAssertFalse(answer.exists)
        tap("speakingReveal")
        tap("speakingAgain")
        tap("speakingRepeat")
        tap("speakingReveal")
        tap("speakingMastered")
        XCTAssertTrue(app.staticTexts["speakingComplete"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["speakingRepeat"].exists)
        tap("speakingDone")
        XCTAssertTrue(app.buttons["speakingStart"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["speakingRetry"].exists)
    }
}
