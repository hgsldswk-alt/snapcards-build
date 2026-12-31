import XCTest

@MainActor
final class SentenceScanUITests: XCTestCase {
    func testRePairWithoutRescanningAndProtectEditsOnCancel() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "scan", "-sentenceExample", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let save = app.buttons["scanReady"]
        XCTAssertTrue(save.waitForExistence(timeout: 45))
        XCTAssertTrue(save.isEnabled)
        func layout(_ title: String) {
            if !app.buttons[title].exists { app.buttons["scanLayout"].tap() }
            XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 5))
            app.buttons[title].tap()
        }
        layout("Word list")
        XCTAssertFalse(save.isEnabled)
        layout("Japanese first")
        XCTAssertTrue(save.isEnabled)
        app.buttons["Swap sides"].firstMatch.tap()
        layout("English first")
        XCTAssertTrue(app.buttons["Pair again"].waitForExistence(timeout: 5))
        let keep = app.buttons["Keep edits"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        keep.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: keep)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed)
        XCTAssertTrue(save.isEnabled)
        layout("English first")
        XCTAssertTrue(app.buttons["Pair again"].waitForExistence(timeout: 5))
        app.buttons["Pair again"].tap()
        XCTAssertFalse(save.isEnabled)
    }
}
