import XCTest

@MainActor
final class Study20UITests: XCTestCase {
    private func ready(_ element: XCUIElement) {
        let predicate = NSPredicate(format: "exists == true AND enabled == true AND hittable == true")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 12), .completed, element.identifier)
    }

    private func runRound(duplicate: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "front", "-study20-fixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        let words = "Alfa Bravo Charlie Delta Echo Foxtrot Golf Hotel India Juliett Kilo Lima Mike November Oscar Papa Quebec Romeo Sierra Tango".split(separator: " ")
        for (index, word) in words.enumerated() {
            let front = app.buttons["frontReady"]
            ready(front)
            XCTAssertTrue(app.staticTexts["\(index + 1) / 20"].exists)
            let cue = app.buttons["promptFace"].label.components(separatedBy: CharacterSet.letters.inverted)
            XCTAssertTrue(cue.contains(String(word.prefix(1))))
            front.tap()
            let grade = app.buttons[index == 19 ? "grade0" : "backReady"]
            ready(grade)
            XCTAssertTrue(app.buttons["answerFace"].label.contains(String(word)))
            if duplicate && [0, 9, 18, 19].contains(index) { grade.doubleTap() }
            else { grade.tap() }
        }
        XCTAssertTrue(app.staticTexts["Session complete"].waitForExistence(timeout: 10))
        for value in ["95%", "Cards reviewed: 20", "Got it", "19", "Forgot", "1"] {
            XCTAssertTrue(app.staticTexts[value].exists, value)
        }
        XCTAssertFalse(app.buttons["frontReady"].exists)
        XCTAssertFalse(app.buttons["backReady"].exists)
    }

    func testTwentyRealFlipsAndFinalForgot() { runRound(duplicate: false) }
    func testRepeatedGesturesCannotSkipOrDoubleGradeIncludingFinalCard() { runRound(duplicate: true) }
}
