import Foundation
import XCTest
@testable import SnapCards

final class StudyMotionTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 100)

    func testSwipeKeepsHorizontalAndVerticalThresholds() {
        XCTAssertNil(StudyMotion.grade(for: CGSize(width: 75, height: 0)))
        XCTAssertNil(StudyMotion.grade(for: CGSize(width: -90, height: 60)))
        XCTAssertNil(StudyMotion.grade(for: CGSize(width: 100, height: -80)))
        XCTAssertEqual(StudyMotion.grade(for: CGSize(width: -76, height: 0)), .again)
        XCTAssertEqual(StudyMotion.grade(for: CGSize(width: 91, height: -60)), .good)
    }

    func testBothSwipesContinueFromReleaseAndLiftNextFront() {
        for distance in [CGFloat(-140), CGFloat(140)] {
            let sign: CGFloat = distance < 0 ? -1 : 1
            let move = StudyMotion(started: start, release: distance, grade: distance < 0 ? .again : .good)
            let drag = StudyMotion.dragging(distance)
            let first = move.frame(at: start, viewportWidth: 390)
            let mid = move.frame(at: start.addingTimeInterval(move.duration * 0.5), viewportWidth: 390)
            let end = move.frame(at: start.addingTimeInterval(move.duration), viewportWidth: 390)
            XCTAssertEqual(first.top, drag.top)
            XCTAssertEqual(first.below, drag.below)
            XCTAssertEqual(first.top.x, distance * 0.40)
            XCTAssertGreaterThan(sign * mid.top.x, sign * first.top.x)
            XCTAssertLessThan(mid.top.y, 0)
            XCTAssertGreaterThan(abs(mid.top.tilt), abs(first.top.tilt))
            XCTAssertGreaterThan(mid.lift, 0)
            XCTAssertLessThan(mid.lift, 1)
            XCTAssertLessThan(abs(mid.below.tilt), abs(first.below.tilt))
            XCTAssertGreaterThan(mid.below.scale, first.below.scale)
            XCTAssertFalse(mid.finished)
            XCTAssertGreaterThan(sign * end.top.x, 390)
            XCTAssertEqual(end.below, StudyMotion.Pose())
            XCTAssertTrue(end.finished)
        }
    }

    func testRatingButtonsStartAtRestAndClearWideViewport() {
        for grade in Grade.allCases {
            let move = StudyMotion(started: start, release: 0, grade: grade)
            let sign: CGFloat = (grade == .again || grade == .hard) ? -1 : 1
            let first = move.frame(at: start.addingTimeInterval(-1), viewportWidth: 1366)
            let turn = move.frame(at: start.addingTimeInterval(0.12), viewportWidth: 1366)
            let end = move.frame(at: start.addingTimeInterval(1), viewportWidth: 1366)
            XCTAssertEqual(first.top, StudyMotion.Pose())
            XCTAssertGreaterThan(turn.top.x * sign, 0)
            XCTAssertLessThan(turn.below.tilt * Double(sign), 0)
            XCTAssertGreaterThan(end.top.x * sign, 1366)
            XCTAssertEqual(end.below, StudyMotion.Pose())
        }
    }

    func testShortDragAndFailedGradeReturnWithoutPromoting() {
        for distance in [CGFloat(52), CGFloat(-160)] {
            let move = StudyMotion(started: start, release: distance, grade: nil)
            let first = move.frame(at: start, viewportWidth: 390)
            let mid = move.frame(at: start.addingTimeInterval(0.06), viewportWidth: 390)
            let rebound = move.frame(at: start.addingTimeInterval(0.18), viewportWidth: 390)
            let end = move.frame(at: start.addingTimeInterval(move.duration), viewportWidth: 390)
            XCTAssertEqual(first.top, StudyMotion.dragging(distance).top)
            XCTAssertLessThan(abs(mid.top.x), abs(first.top.x))
            XCTAssertGreaterThan(mid.top.x * distance, 0)
            XCTAssertLessThan(rebound.top.x * distance, 0)
            XCTAssertEqual(end.top, StudyMotion.Pose())
            XCTAssertEqual(end.lift, 0)
            XCTAssertTrue(end.finished)
        }
    }

    func testShadowNarrowsContinuouslyAndIsVisibleAtBothRestingAngles() {
        let front = StudyMotion.shadowWidth(degrees: 0)
        let oblique = StudyMotion.shadowWidth(degrees: 45)
        let edge = StudyMotion.shadowWidth(degrees: 90)
        XCTAssertGreaterThan(front, oblique)
        XCTAssertGreaterThan(oblique, edge)
        XCTAssertGreaterThan(edge, 0)
        XCTAssertEqual(StudyMotion.shadowWidth(degrees: 135), oblique, accuracy: 0.0001)
        XCTAssertEqual(StudyMotion.shadowWidth(degrees: 180), front, accuracy: 0.0001)
    }
}
