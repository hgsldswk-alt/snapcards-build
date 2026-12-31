import XCTest
import UIKit
import PDFKit
@testable import SnapCards

final class PrintReselectionTests: XCTestCase {
    @MainActor
    private func checkReselection(count: Int, pages: Int) throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12)).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 12))
        }
        let photo = Card(front: "Photo", back: "Blue", image: image)
        let cards = (1..<count).map { Card(front: "Q\($0)", back: "A\($0)") } + [photo]
        let deck = Deck(name: "Proof", emoji: "A", color: 1, cards: cards)
        let book = Book(decks: [deck])
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let allIDs = Set(cards.map(\.id))
        var selection = PaperSelection(deckID: deck.id, range: .all)
        selection.pickedIDs = allIDs
        selection.photoApproval = try XCTUnwrap(selection.choice(in: book, at: now)).batch
        let first = try XCTUnwrap(selection.choice(in: book, at: now))
        XCTAssertTrue(first.includePhotos)
        let firstBytes = PaperCards.pdf(cards: first.batch.cards, includePhotos: first.includePhotos)
        var visible = PaperResult(choice: first, data: firstBytes)
        let originalID = visible.id

        func export(_ id: UUID) -> Data? {
            visible.exportData(for: id, current: selection.choice(in: book, at: now))
        }
        XCTAssertEqual(try XCTUnwrap(export(originalID)), firstBytes)
        XCTAssertEqual(PDFDocument(data: firstBytes)?.pageCount, pages)

        selection.pickedIDs = allIDs.subtracting([photo.id])
        XCTAssertNil(selection.photoApproval)
        XCTAssertEqual(selection.choice(in: book, at: now)?.batch.cards.count ?? 0, count - 1)
        XCTAssertNil(export(originalID))
        selection.pickedIDs = allIDs
        let plain = try XCTUnwrap(selection.choice(in: book, at: now))
        XCTAssertEqual(plain.batch, first.batch)
        XCTAssertFalse(plain.includePhotos)
        XCTAssertNil(export(originalID))

        selection.photoApproval = plain.batch
        let again = try XCTUnwrap(selection.choice(in: book, at: now))
        XCTAssertEqual(again, first)
        let newBytes = PaperCards.pdf(cards: again.batch.cards, includePhotos: again.includePhotos)
        visible = PaperResult(choice: again, data: newBytes)
        XCTAssertNotEqual(visible.id, originalID)
        XCTAssertEqual(PDFDocument(data: newBytes)?.pageCount, pages)
        XCTAssertNil(export(originalID), "An earlier successful preview must not export its replacement")
        XCTAssertEqual(try XCTUnwrap(export(visible.id)), newBytes)
    }

    @MainActor
    func testReselectingOnlyCardDoesNotReviveFirstPreview() throws {
        try checkReselection(count: 1, pages: 2)
    }

    @MainActor
    func testReselectingNinthCardDoesNotReviveFirstPreview() throws {
        try checkReselection(count: 9, pages: 4)
    }
}
