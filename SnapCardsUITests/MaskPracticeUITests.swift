import XCTest
import UIKit

@MainActor
final class MaskPracticeUITests: XCTestCase {
    private func openPhoto(swapOnReturn: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "home", "-mask-fixture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if swapOnReturn { app.launchArguments.append("-mask-swap") }
        app.launch()
        tap(app, "Seasonal words")
        tap(app, "maskOpen")
        XCTAssertTrue(app.buttons["maskPractice"].waitForExistence(timeout: 8))
        return app
    }

    private func tap(_ app: XCUIApplication, _ id: String) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 12), id)
        for _ in 0..<4 {
            if button.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(button.isHittable, id)
        button.tap()
    }

    private func rate(_ app: XCUIApplication, box: Int, position: String, again: Bool) {
        XCTAssertTrue(app.buttons["practiceReveal"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["practiceBox"].label, "Box \(box)")
        XCTAssertEqual(app.staticTexts["practicePosition"].label, position)
        XCTAssertFalse(app.buttons["practiceGotIt"].exists)
        XCTAssertEqual(app.staticTexts["practiceOverlap"].exists, box != 1)
        tap(app, "practiceReveal")
        let answer = app.descendants(matching: .any)["practiceAnswer"].firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 5))
        XCTAssertEqual(answer.label, "Answer for box \(box)")
        tap(app, again ? "practiceAgain" : "practiceGotIt")
    }

    func testOnlyMissedRegionsRepeatAndFreeRevealHistorySurvives() {
        let app = openPhoto()
        defer { app.terminate() }
        tap(app, "maskRegion0")
        XCTAssertEqual(app.buttons["maskRegion0"].value as? String, "Revealed")
        tap(app, "maskPractice")
        XCTAssertFalse(app.buttons["maskUndo"].exists)
        rate(app, box: 3, position: "1 / 3", again: false)
        rate(app, box: 2, position: "2 / 3", again: true)
        rate(app, box: 1, position: "3 / 3", again: false)
        XCTAssertTrue(app.staticTexts["practiceComplete"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["practiceScore"].label, "Remembered 2 of 3")
        tap(app, "practiceRetry")
        rate(app, box: 2, position: "1 / 1", again: false)
        XCTAssertTrue(app.buttons["practiceDone"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["practiceRetry"].exists)
        tap(app, "practiceDone")
        XCTAssertTrue(app.buttons["maskRegion0"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["maskRegion0"].value as? String, "Revealed")
        tap(app, "maskUndo")
        XCTAssertEqual(app.buttons["maskRegion0"].value as? String, "Covered")
    }

    func testExitWhileRevealedReopensWithAllCovered() {
        let app = openPhoto()
        defer { app.terminate() }
        tap(app, "maskPractice")
        tap(app, "practiceReveal")
        XCTAssertTrue(app.buttons["practiceGotIt"].waitForExistence(timeout: 5))
        tap(app, "practiceExit")
        tap(app, "maskPractice")
        XCTAssertTrue(app.buttons["practiceReveal"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["practicePosition"].label, "1 / 3")
        XCTAssertFalse(app.buttons["practiceAgain"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["practiceAnswer"].firstMatch.exists)
    }

    private func leaveAndReturn(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 6))
    }

    func testBackgroundConcealsFreeRevealAndClearsRevealOnlyUndo() {
        let app = openPhoto()
        defer { app.terminate() }
        tap(app, "maskRegion0")
        XCTAssertEqual(app.buttons["maskRegion0"].value as? String, "Revealed")
        leaveAndReturn(app)
        XCTAssertTrue(app.buttons["maskRegion0"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["maskRegion0"].value as? String, "Covered")
        XCTAssertFalse(app.buttons["maskUndo"].isEnabled)
    }

    func testBackgroundDuringPracticeAlsoConcealsUnderlyingFreeReveal() {
        let app = openPhoto()
        defer { app.terminate() }
        tap(app, "maskRegion0")
        tap(app, "maskPractice")
        tap(app, "practiceReveal")
        XCTAssertTrue(app.buttons["practiceGotIt"].waitForExistence(timeout: 5))
        leaveAndReturn(app)
        XCTAssertTrue(app.buttons["practiceReveal"].waitForExistence(timeout: 6))
        tap(app, "practiceExit")
        XCTAssertTrue(app.buttons["maskRegion0"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["maskRegion0"].value as? String, "Covered")
        XCTAssertFalse(app.buttons["maskUndo"].isEnabled)
    }

    func testBackgroundConcealsTheSameQuestionWithoutGradingIt() {
        let app = openPhoto()
        defer { app.terminate() }
        tap(app, "maskPractice")
        rate(app, box: 3, position: "1 / 3", again: true)
        tap(app, "practiceReveal")
        XCTAssertTrue(app.buttons["practiceGotIt"].waitForExistence(timeout: 5))
        leaveAndReturn(app)
        XCTAssertTrue(app.buttons["practiceReveal"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["practicePosition"].label, "2 / 3")
        XCTAssertFalse(app.descendants(matching: .any)["practiceAnswer"].firstMatch.exists)
        rate(app, box: 2, position: "2 / 3", again: false)
        rate(app, box: 1, position: "3 / 3", again: false)
        XCTAssertTrue(app.buttons["practiceRetry"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["practiceScore"].label, "Remembered 2 of 3")
    }

    private func rgb(_ source: CGImage, x: CGFloat, y: CGFloat) throws -> [Int] {
        let w = CGFloat(source.width), h = CGFloat(source.height)
        let rect = CGRect(x: (x - 0.05) * w, y: (y - 0.05) * h, width: w * 0.1, height: h * 0.1)
        let patch = try XCTUnwrap(source.cropping(to: rect.integral))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                         bytesPerRow: 4, space: space,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.interpolationQuality = .high
        ctx.draw(patch, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixel = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        return withExtendedLifetime(ctx) { [Int(pixel[0]), Int(pixel[1]), Int(pixel[2])] }
    }

    func testPracticePageKeepsEveryRegionCoveredEvenWhileCheckingTheAnswer() throws {
        let app = openPhoto()
        defer { app.terminate() }
        tap(app, "maskPractice")
        let page = app.descendants(matching: .any)["practicePage"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        for reveal in [false, true] {
            if reveal {
                tap(app, "practiceReveal")
                XCTAssertTrue(app.buttons["practiceGotIt"].waitForExistence(timeout: 5))
                app.swipeDown()
            }
            let shot = try XCTUnwrap(page.screenshot().image.cgImage)
            XCTAssertEqual(Double(shot.width) / Double(shot.height), 4.0 / 3.0, accuracy: 0.03)
            for (x, y, color) in [(0.31, 0.33, [36, 78, 61]),
                                  (0.68, 0.33, [186, 79, 100]), (0.42, 0.73, [186, 79, 100])] {
                let actual = try rgb(shot, x: CGFloat(x), y: CGFloat(y))
                for channel in 0..<3 { XCTAssertLessThan(abs(actual[channel] - color[channel]), 18) }
            }
        }
    }

    func testReplacingTemporaryPhotoOnSameCardDropsTheOldPractice() throws {
        let app = openPhoto(swapOnReturn: true)
        defer { app.terminate() }
        let first = app.buttons["maskRegion0"]
        tap(app, "maskRegion0")
        let original = try rgb(XCTUnwrap(first.screenshot().image.cgImage), x: 7.0 / 12, y: 1.0 / 3)
        XCTAssertLessThan(abs(original[2] - 143), 20)
        tap(app, "maskPractice")
        tap(app, "practiceReveal")
        XCTAssertTrue(app.buttons["practiceGotIt"].waitForExistence(timeout: 5))
        leaveAndReturn(app)
        XCTAssertTrue(app.buttons["maskPractice"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["practiceReveal"].exists)
        XCTAssertFalse(app.buttons["practiceGotIt"].exists)
        XCTAssertEqual(app.buttons["maskRegion0"].value as? String, "Covered")
        tap(app, "maskRegion0")
        let replacement = try rgb(XCTUnwrap(first.screenshot().image.cgImage), x: 7.0 / 12, y: 1.0 / 3)
        XCTAssertLessThan(abs(replacement[2] - 199), 20)
        XCTAssertGreaterThan(replacement[2] - original[2], 25)
    }
}
