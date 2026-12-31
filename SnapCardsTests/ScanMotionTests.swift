import Foundation
import XCTest
@testable import SnapCards

final class ScanMotionTests: XCTestCase {
    private let finder = CGRect(x: 20, y: 36, width: 360, height: 420)
    private let thumbnail = CGRect(x: 40, y: 20, width: 78, height: 94)
    private let page = CGSize(width: 600, height: 400)
    private let open = ScanMotion.RowPose(angle: 0, offset: 0, opacity: 1)

    private func motion(_ elapsed: TimeInterval?, reviewing: Bool = true, reduced: Bool = false) -> ScanMotion {
        ScanMotion(reviewing: reviewing, elapsed: elapsed, reduceMotion: reduced)
    }

    func testPageMovesFromAspectFitToThumbnailCropWithoutStretching() {
        let start = motion(-0.01).photo(page, finder: finder, thumbnail: thumbnail)
        XCTAssertEqual(start.frame, finder)
        XCTAssertEqual(start.imageSize, CGSize(width: 360, height: 240))
        XCTAssertEqual(start.radius, 18)

        let half = motion(ScanMotion.travel / 2).photo(page, finder: finder, thumbnail: thumbnail)
        XCTAssertEqual(half.frame, CGRect(x: 30, y: 28, width: 219, height: 257))
        XCTAssertEqual(half.imageSize.width / half.imageSize.height, 1.5, accuracy: 0.001)
        XCTAssertEqual(half.radius, 13.5)

        let end = motion(ScanMotion.travel).photo(page, finder: finder, thumbnail: thumbnail)
        XCTAssertEqual(end.frame, thumbnail)
        XCTAssertEqual(end.imageSize.width, 141, accuracy: 0.001)
        XCTAssertEqual(end.imageSize.height, 94, accuracy: 0.001)
        XCTAssertEqual(end.radius, 9)
    }

    func testRowsUnfoldInOrderOnlyAfterThePageLands() {
        let landing = motion(ScanMotion.travel)
        XCTAssertFalse(landing.movingPhoto)
        XCTAssertFalse(landing.finished(rowCount: 3))
        XCTAssertEqual(landing.row(0).opacity, 0)
        let unfolding = motion(ScanMotion.travel + 0.04)
        XCTAssertGreaterThan(unfolding.row(0).angle, unfolding.row(1).angle)
        XCTAssertGreaterThan(unfolding.row(1).offset, unfolding.row(2).offset)
        XCTAssertLessThan(unfolding.row(0).angle, 0)
        XCTAssertEqual(unfolding.row(2).opacity, 0)
        XCTAssertEqual(motion(1).row(999), open)
        XCTAssertTrue(motion(1).finished(rowCount: 1_000))
    }

    func testRetakeRetracesThePhotoWithoutReplayingTheRows() {
        XCTAssertEqual(motion(0, reviewing: false).position, 1)
        let reverse = motion(ScanMotion.travel * 0.75, reviewing: false)
        XCTAssertEqual(reverse.position, motion(ScanMotion.travel * 0.25).position, accuracy: 0.001)
        XCTAssertEqual(reverse.row(0), open)
        XCTAssertFalse(reverse.finished(rowCount: 0))
        let scrolled = thumbnail.offsetBy(dx: 0, dy: -2_000)
        let frame = reverse.photo(page, finder: finder, thumbnail: scrolled).frame
        XCTAssertGreaterThan(frame.maxY, 0)
        let end = motion(ScanMotion.travel, reviewing: false)
        XCTAssertTrue(end.finished(rowCount: 8))
        XCTAssertEqual(end.photo(page, finder: finder, thumbnail: scrolled).frame, finder)
    }

    func testReduceMotionAndDemoResolveImmediately() {
        for reviewing in [true, false] {
            let reduced = motion(0.08, reviewing: reviewing, reduced: true)
            XCTAssertFalse(reduced.movingPhoto)
            XCTAssertTrue(reduced.finished(rowCount: 50))
            XCTAssertEqual(reduced.position, reviewing ? 1 : 0)
            XCTAssertEqual(reduced.row(5), open)
        }
        let demo = motion(nil)
        XCTAssertEqual(demo.position, 1)
        XCTAssertTrue(demo.finished(rowCount: 8))
        XCTAssertEqual(demo.row(7), open)
    }
}
