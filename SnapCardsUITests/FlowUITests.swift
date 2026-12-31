import Foundation
import XCTest

@MainActor
final class FlowUITests: XCTestCase {
    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func launch(_ demo: String) -> XCUIApplication {
        executionTimeAllowance = 900
        let app = XCUIApplication()
        app.launchArguments = ["-demo", demo]
        app.launch()
        return app
    }

    private func capture(_ demo: String, _ name: String) {
        let app = launch(demo)
        let ready = app.descendants(matching: .any)[demo + "Ready"]
        XCTAssertTrue(ready.waitForExistence(timeout: 90))
        sleep(1)
        XCTAssertEqual(app.alerts.count, 0)
        keep(app, name)
    }

    func testHome() { capture("home", "store-01-home") }
    func testScan() { capture("scan", "store-02-scan") }
    func testFront() { capture("front", "store-03-front") }
    func testBack() { capture("back", "store-04-back") }
    func testLibrary() { capture("library", "store-05-library") }
    func testStats() { capture("stats", "store-06-stats") }
    func testPrint() { capture("print", "store-07-print") }
    func testPaywall() { capture("paywall", "store-08-paywall") }

    private func localized(_ language: String, _ locale: String, _ tag: String) {
        let screens = [("home", "01-home"), ("scan", "02-scan"), ("front", "03-front"), ("back", "04-back"),
                       ("library", "05-library"), ("stats", "06-stats"), ("print", "07-print"), ("paywall", "08-paywall")]
        for (demo, page) in screens {
            executionTimeAllowance = 900
            let app = XCUIApplication()
            app.launchArguments = ["-demo", demo, "-AppleLanguages", "(\(language))", "-AppleLocale", locale]
            app.launch()
            XCTAssertTrue(app.descendants(matching: .any)[demo + "Ready"].waitForExistence(timeout: 90), demo)
            sleep(1)
            keep(app, "store-\(tag)-\(page)")
            app.terminate()
        }
    }

    func testChineseScreens() { localized("zh-Hans", "zh_CN", "zh") }
    func testJapaneseScreens() { localized("ja", "ja_JP", "ja") }

    private func waitForReady(_ button: XCUIElement, timeout: TimeInterval = 8) {
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND enabled == true"), object: button
        )
        wait(for: [ready], timeout: timeout)
    }

    func testFlipAndRate() {
        let app = launch("front")
        waitForReady(app.buttons["frontReady"], timeout: 90)
        app.buttons["frontReady"].tap()
        waitForReady(app.buttons["backReady"])
        app.buttons["backReady"].tap()
        waitForReady(app.buttons["frontReady"])
    }

    func testSwipeBothWaysAdvancesOneCardAtATime() {
        let app = launch("back")
        let answer = app.buttons["answerFace"]
        waitForReady(answer, timeout: 90)
        answer.swipeLeft()
        waitForReady(app.buttons["frontReady"])
        XCTAssertTrue(app.staticTexts["2 / 12"].exists)
        app.buttons["frontReady"].tap()
        waitForReady(answer)
        answer.swipeRight()
        waitForReady(app.buttons["frontReady"])
        XCTAssertTrue(app.staticTexts["3 / 12"].exists)
    }
}
