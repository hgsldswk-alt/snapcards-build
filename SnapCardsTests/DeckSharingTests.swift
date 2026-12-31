import XCTest
import UIKit
@testable import SnapCards

final class DeckSharingTests: XCTestCase {
    private func image() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 6, height: 9)).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 6, height: 9))
        }
    }

    func testTextFileRoundTripDoesNotLoadMissingPhotoOrSendInlineBytes() throws {
        var stored = Card(front: "駅", back: "Station")
        stored.photoID = UUID()
        let inline = Card(front: "桜", back: "樱花", image: image())
        var deleted = Card(front: "removed", back: "private", image: image())
        deleted.deletedAt = Date()
        var deck = Deck(name: "散歩", emoji: "🌿", color: 1, cards: [stored, inline, deleted])
        deck.speakingRetryIDs = [inline.id]
        XCTAssertTrue(deck.hasSharePhotos)
        let (name, data) = try Transfer.encode(.textDeck(deck))
        XCTAssertEqual(name, "SnapCards.snapdeck")
        let raw = String(decoding: data, as: UTF8.self)
        for marker in ["payload", "photoID", "speakingRetryIDs", "private", inline.id.uuidString,
                       try XCTUnwrap(stored.photoID).uuidString, try XCTUnwrap(inline.payload).base64EncodedString()] {
            XCTAssertFalse(raw.contains(marker))
        }
        guard case .deck(let result) = try Transfer.decode(data, extension: "snapdeck", name: name) else {
            return XCTFail("Expected an importable deck")
        }
        XCTAssertEqual(result.name, deck.name)
        XCTAssertEqual(result.cards.map(\.front), ["駅", "桜"])
        XCTAssertEqual(result.cards.map(\.back), ["Station", "樱花"])
        XCTAssertFalse(result.hasSharePhotos)
        XCTAssertEqual(deck.cards[0].photoID, stored.photoID)
        XCTAssertEqual(deck.cards[1].payload, inline.payload)
        XCTAssertThrowsError(try Transfer.encode(.deck(deck)))
    }

    func testEachChoiceIsIndependentAndBackupPreservesOriginals() throws {
        let bytes = image()
        let card = Card(front: "表", back: "裏", image: bytes)
        let deck = Deck(name: "原页", emoji: "📚", color: 2, cards: [card])
        XCTAssertTrue(deck.hasSharePhotos)
        for photos in [false, true, false] {
            let (_, data) = try Transfer.encode(photos ? .deck(deck) : .textDeck(deck))
            let package = try JSONDecoder().decode(Transfer.Package.self, from: data)
            XCTAssertEqual(package.format, "SnapCards.deck.1")
            XCTAssertEqual(package.deck.cards.first?.payload, photos ? bytes : nil)
        }
        let (_, backup) = try Transfer.encode(.backup(Book(decks: [deck])))
        XCTAssertEqual(try JSONDecoder().decode(Book.self, from: backup).decks.first?.cards.first?.payload, bytes)
    }

    func testDeletedPhotosDoNotPromptOrLeak() throws {
        var hidden = Card(front: "discard", back: "discard", image: image())
        hidden.deletedAt = Date()
        var deck = Deck(name: "公开", emoji: "🌿", color: 0, cards: [hidden])
        XCTAssertFalse(deck.hasSharePhotos)
        XCTAssertThrowsError(try Transfer.encode(.textDeck(deck)))
        deck.cards.append(Card(front: "yes", back: "no"))
        XCTAssertFalse(deck.hasSharePhotos)
        let (_, data) = try Transfer.encode(.textDeck(deck))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("discard"))
    }
}
