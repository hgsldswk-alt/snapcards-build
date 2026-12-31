import XCTest
import PDFKit
@testable import SnapCards

final class PrintTests: XCTestCase {
    func testLongEdgeDuplexHasEightMatchingSlots() {
        var fronts: [CGRect] = []
        for index in 0..<PaperCards.capacity {
            let front = PaperCards.slot(index, back: false)
            let back = PaperCards.slot(index, back: true)
            XCTAssertTrue(PaperCards.page.contains(front))
            XCTAssertTrue(PaperCards.page.contains(back))
            XCTAssertEqual(front.minX + back.maxX, PaperCards.page.width, accuracy: 0.001)
            XCTAssertEqual(front.minY, back.minY)
            XCTAssertEqual(front.size, back.size)
            XCTAssertTrue(fronts.allSatisfy { $0.intersection(front).width < 0.001 || $0.intersection(front).height < 0.001 })
            fronts.append(front)
        }
        XCTAssertEqual(fronts.count, 8)
        XCTAssertEqual(PaperCards.slot(0, back: true), fronts[1])
        XCTAssertEqual(PaperCards.slot(7, back: true), fronts[6])
    }

    func testPDFPageCountPaperSizeAndDeletedCards() throws {
        var cards = (1...9).map { Card(front: String($0), back: "back") }
        for (count, expected) in [(1, 2), (8, 2), (9, 4)] {
            let data = PaperCards.pdf(cards: Array(cards.prefix(count)))
            let document = try XCTUnwrap(PDFDocument(data: data))
            XCTAssertEqual(document.pageCount, expected)
            for i in 0..<expected {
                let page = try XCTUnwrap(document.page(at: i))
                let rect = page.bounds(for: .mediaBox)
                XCTAssertEqual(rect.width, 595.28, accuracy: 0.1)
                XCTAssertEqual(rect.height, 841.89, accuracy: 0.1)
            }
        }
        cards[0].deletedAt = Date()
        let document = try XCTUnwrap(PDFDocument(data: PaperCards.pdf(cards: cards)))
        XCTAssertEqual(document.pageCount, 2)
    }

    func testContinuationPreservesUnicodeAndPairing() {
        let long = String(repeating: "東京 👩🏻‍🔬\n海と春\n", count: 120)
        let card = Card(front: "Spring", back: long)
        let pieces = PaperCards.pieces(for: card, number: 8)
        XCTAssertGreaterThan(pieces.count, 1)
        XCTAssertEqual(pieces.map(\.back).joined(), long)
        XCTAssertEqual(pieces.map(\.part), Array(1...pieces.count))
        XCTAssertTrue(pieces.allSatisfy {
            $0.number == 8 && $0.total == pieces.count && $0.front == card.front
        })
    }

    func testTwoDifferentLengthsDoNotRepeatEarlierChunks() {
        let front = String(repeating: "one\n", count: 60)
        let back = String(repeating: "two\n", count: 240)
        let pieces = PaperCards.pieces(for: Card(front: front, back: back), number: 9)
        XCTAssertTrue(pieces.last?.front.isEmpty == true)
        XCTAssertEqual(pieces.map(\.front).joined(), front)
        XCTAssertEqual(pieces.map(\.back).joined(), back)
    }
}
