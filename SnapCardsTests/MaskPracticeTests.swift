import XCTest
import SwiftUI
import UIKit
@testable import SnapCards

final class MaskPracticeTests: XCTestCase {
    private let page = CGSize(width: 1000, height: 1000)

    private func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 120, _ h: CGFloat = 80) throws -> PhotoMask {
        try XCTUnwrap(PhotoMask(from: CGPoint(x: x, y: y), to: CGPoint(x: x + w, y: y + h), in: page))
    }

    func testEmptyPageCannotRevealOrRestart() {
        var round = MaskPractice([])
        let turn = round.token
        round.reveal(turn)
        round.rate(turn, again: true)
        round.retry(turn)
        XCTAssertNil(round.current)
        XCTAssertEqual(round.retryCount, 0)
        XCTAssertEqual(round.token, turn)
        XCTAssertFalse(round.revealed)
    }

    func testReadingOrderKeepsOriginalNumbersAndDoesNotDriftThroughRows() throws {
        let regions = try [box(400, 140), box(500, 100), box(200, 120), box(50, 140), box(200, 120)]
        let round = MaskPractice(regions)
        XCTAssertEqual(round.queue.map(\.number), [3, 5, 2, 4, 1])
        XCTAssertEqual(round.queue.map(\.box), [regions[2], regions[4], regions[1], regions[3], regions[0]])
        XCTAssertEqual(Set(round.queue.map(\.id)).count, 5)
    }

    func testNestedOverlappingAndCoincidentBoxesUseTheirOwnPixels() throws {
        let regions = try [box(100, 100, 700, 400), box(200, 200), box(200, 200), box(250, 201)]
        let round = MaskPractice(regions)
        XCTAssertEqual(round.queue.map(\.number), [1, 2, 3, 4])
        let pixels = CGSize(width: 100, height: 200)
        let rects = round.queue.compactMap { $0.cropRect(in: pixels) }
        XCTAssertEqual(rects.count, 4)
        XCTAssertEqual(rects[1], rects[2])
        XCTAssertTrue(rects[0].contains(rects[1]))
        XCTAssertTrue(rects[1].intersects(rects[3]))
        XCTAssertNotEqual(rects[1], rects[3])
        XCTAssertNil(round.queue.first?.cropRect(in: .zero))
        XCTAssertNil(round.queue.first?.cropRect(in: CGSize(width: CGFloat.infinity, height: 2)))
    }

    @MainActor
    func testOrientedPhotoFixtureCropsAtThePageBoundary() async throws {
        let data = try XCTUnwrap(UIImage(named: ArtAsset.scanBook.rawValue)?.pngData())
        let photo = try XCTUnwrap(CardPhoto.read(data, maxSize: 3200))
        let size = CGSize(width: CGFloat(photo.width), height: CGFloat(photo.height))
        let item = try XCTUnwrap(MaskPractice([try box(900, 900, 140, 150)]).current)
        let rect = try XCTUnwrap(item.cropRect(in: size))
        XCTAssertEqual(rect.maxX, size.width)
        XCTAssertEqual(rect.maxY, size.height)
        let crop = try XCTUnwrap(MaskAnswerGraphic(image: photo, item: item)).crop
        XCTAssertEqual(crop.width, Int(rect.width))
        XCTAssertEqual(crop.height, Int(rect.height))
        XCTAssertEqual(item.cropRect(in: size), rect)
    }

    @MainActor
    func testRenderedNestedAndOverlappingAnswersMatchSelectedPhotoPixels() async throws {
        let data = try XCTUnwrap(UIImage(named: ArtAsset.scanBook.rawValue)?.pngData())
        let image = try XCTUnwrap(CardPhoto.read(data, maxSize: 3200))
        let rects = [CGRect(x: 64, y: 48, width: 256, height: 192),
                     CGRect(x: 192, y: 96, width: 128, height: 96),
                     CGRect(x: 256, y: 144, width: 128, height: 96)]
        let size = CGSize(width: CGFloat(image.width), height: CGFloat(image.height))
        XCTAssertEqual(size, CGSize(width: 512, height: 384))
        let regions = try rects.map { rect in
            try XCTUnwrap(PhotoMask(from: rect.origin, to: CGPoint(x: rect.maxX, y: rect.maxY), in: size))
        }
        let rgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        func sample(_ picture: CGImage) throws -> [UInt8] {
            let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 24, bitsPerComponent: 8,
                                                  bytesPerRow: 128, space: rgb,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.interpolationQuality = .high
            context.draw(picture, in: CGRect(x: 0, y: 0, width: 32, height: 24))
            let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            return Array(UnsafeBufferPointer(start: bytes, count: 128 * 24))
        }
        for item in MaskPractice(regions).queue {
            let area = rects[item.number - 1]
            let expected = try sample(XCTUnwrap(image.cropping(to: area)))
            let graphic = try XCTUnwrap(MaskAnswerGraphic(image: image, item: item))
            let renderer = ImageRenderer(content: graphic.frame(width: area.width, height: area.height))
            renderer.scale = 1
            let actual = try sample(XCTUnwrap(renderer.cgImage))
            let delta = zip(expected, actual).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            XCTAssertLessThan(Double(delta) / Double(actual.count), 2.0, "Wrong answer for box \(item.number)")
        }
    }

    func testSummaryCallbackCannotCloseARetryOfTheSameRegion() throws {
        var round = MaskPractice(try [box(50, 70)])
        let initial = round.token
        round.reveal(initial)
        round.rate(initial, again: true)
        let done = round.token
        XCTAssertTrue(round.canClose(done))
        let session = UUID()
        var presented: UUID? = session
        let oldExit = { round.close(done, session: session, presented: &presented) }
        round.retry(done)
        oldExit()
        XCTAssertEqual(presented, session)
        XCTAssertFalse(round.canClose(initial))
        XCTAssertFalse(round.canClose(done))
        XCTAssertTrue(round.canClose(round.token))
        XCTAssertNotNil(round.current)
        let current = round.token
        let exit = { round.close(current, session: session, presented: &presented) }
        exit()
        XCTAssertNil(presented)
        let reopened = UUID()
        presented = reopened
        exit()
        XCTAssertEqual(presented, reopened)
    }

    func testUnrevealedDoubleAndExpiredRatingsDoNotSkipABox() throws {
        var round = MaskPractice(try [box(10, 10), box(10, 300)])
        let turn = round.token
        round.rate(turn, again: true)
        XCTAssertEqual(round.index, 0)
        round.reveal(turn)
        round.rate(turn, again: true)
        round.rate(turn, again: false)
        round.reveal(turn)
        XCTAssertEqual(round.index, 1)
        XCTAssertEqual(round.retryCount, 1)
        XCTAssertFalse(round.revealed)
        let second = round.token
        round.reveal(second)
        round.rate(turn, again: true)
        XCTAssertTrue(round.revealed)
        XCTAssertEqual(round.current?.number, 2)
        round.rate(second, again: false)
        XCTAssertEqual(round.remembered, 1)
        XCTAssertNil(round.current)
    }

    func testBackgroundConcealsWithoutScoringOrAcceptingStaleCallbacks() throws {
        var round = MaskPractice(try [box(10, 10)])
        let stale = round.token
        round.reveal(stale)
        round.conceal()
        round.reveal(stale)
        round.rate(stale, again: true)
        XCTAssertEqual(round.index, 0)
        XCTAssertFalse(round.revealed)
        XCTAssertEqual(round.retryCount, 0)
        XCTAssertNotEqual(stale, round.token)
    }

    func testRetriesShrinkWithoutReorderingOrResurrectingPreviousResults() throws {
        var round = MaskPractice(try [box(15, 300), box(15, 200), box(15, 100)])
        let first = round.token
        for again in [true, false, true] {
            let t = round.token
            round.reveal(t)
            round.rate(t, again: again)
            if round.current != nil { round.retry(round.token); XCTAssertEqual(round.queue.count, 3) }
        }
        XCTAssertEqual(round.remembered, 1)
        round.retry(round.token)
        XCTAssertEqual(round.queue.map(\.number), [3, 1])
        XCTAssertEqual(round.retryCount, 0)
        round.reveal(first)
        XCTAssertFalse(round.revealed)
        for again in [true, false] {
            round.reveal(round.token)
            round.rate(round.token, again: again)
        }
        round.retry(round.token)
        XCTAssertEqual(round.queue.map(\.number), [3])
        round.reveal(round.token)
        round.rate(round.token, again: false)
        round.retry(round.token)
        XCTAssertNil(round.current)
        XCTAssertEqual(round.remembered, 1)
    }

    func testMoreThanFortyAnswersCannotEvictFreeModeUndo() throws {
        let regions = try (0..<50).map { try box(15, CGFloat($0 * 18), 80, 14) }
        var free = MaskSession(regions)
        try free.perform(.toggle(regions[2].id)) { _, _ in XCTFail("Reveal wrote a file") }
        var round = MaskPractice(free.regions)
        for _ in regions {
            round.reveal(round.token)
            round.rate(round.token, again: true)
        }
        round.retry(round.token)
        XCTAssertEqual(round.queue.map(\.box), regions)
        XCTAssertEqual(free.open, [regions[2].id])
        try free.perform(.undo) { _, _ in XCTFail("Undo wrote a file") }
        XCTAssertTrue(free.open.isEmpty)
        XCTAssertFalse(free.canUndo)
        XCTAssertEqual(free.regions, regions)
    }
}
