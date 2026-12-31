import Foundation
import XCTest
@testable import SnapCards

final class WidgetRestoreTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func archive() throws -> Archive {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return Archive(root: root)
    }

    private func sample() -> Book {
        var card = Card(front: "arise", back: "出现")
        card.schedule.due = now
        return Book(decks: [Deck(name: "Test", emoji: "📖", color: 0, cards: [card])])
    }

    private func tap(_ action: WidgetReview.Action, _ view: WidgetReview, _ archive: Archive) throws -> Book {
        let card = try XCTUnwrap(view.card)
        let text = WidgetTarget(cardID: card.id, restoreID: view.restoreID).encoded
        let target = try XCTUnwrap(WidgetTarget(encoded: text))
        return try archive.update(at: now) { book in
            try target.apply(action, wasBack: view.showingBack, in: &book,
                             now: now, premium: true, expectedDue: card.schedule.due)
        }
    }

    func testIdenticalRestoresRejectOldButtonsAndAllowFreshGradeOnce() throws {
        let disk = try archive()
        let source = sample()
        let initial = try disk.update(at: now) { $0 = source }
        XCTAssertNotNil(initial.restoreID)
        let first = try disk.update(at: now, restoring: true) { $0 = initial }
        let second = try disk.update(at: now, restoring: true) { $0 = initial }
        XCTAssertNotNil(second.restoreID)
        XCTAssertNotEqual(first.restoreID, second.restoreID)
        XCTAssertNotEqual(initial.restoreID, second.restoreID)
        for old in [source, initial, first] {
            let view = WidgetReview(book: old, now: now)
            for action in [WidgetReview.Action.flip, .again, .good] {
                XCTAssertThrowsError(try tap(action, view, disk)) { error in
                    guard case Archive.Failure.changed = error else { return XCTFail("Unexpected error: \(error)") }
                }
            }
        }
        let current = try disk.load()
        XCTAssertNil(current.flipped)
        XCTAssertTrue(current.reviews.isEmpty)
        let visible = WidgetReview(book: current, now: now)
        let result = try tap(.again, visible, disk)
        XCTAssertEqual(result.reviews.map(\.grade), [.again])
        XCTAssertEqual(result.decks[0].cards[0].schedule.due, now.addingTimeInterval(600))
        XCTAssertThrowsError(try tap(.good, visible, disk))
        XCTAssertEqual(try disk.load().reviews.count, 1)
    }

    func testFailedRestoreAndOrdinaryEditsKeepCurrentFlipUsable() throws {
        let disk = try archive()
        let saved = try disk.update(at: now) { $0 = sample() }
        let front = WidgetReview(book: saved, now: now)
        XCTAssertThrowsError(try disk.update(at: now, restoring: true) { _ in throw Archive.Failure.changed })
        try disk.update(at: now) { $0.decks[0].name = "New title" }
        let flipped = try tap(.flip, front, disk)
        XCTAssertEqual(flipped.restoreID, saved.restoreID)
        XCTAssertEqual(flipped.flipped, front.card?.id)
        let back = WidgetReview(book: flipped, now: now)
        let replacement = try disk.update(at: now, restoring: true) { $0 = saved }
        _ = try tap(.flip, WidgetReview(book: replacement, now: now), disk)
        XCTAssertThrowsError(try tap(.good, back, disk))
        let fresh = WidgetReview(book: try disk.load(), now: now)
        XCTAssertEqual(try tap(.good, fresh, disk).reviews.map(\.grade), [.good])
    }

    func testLegacyButtonsCannotFollowAnImportedBackup() throws {
        let disk = try archive()
        let saved = try disk.update(at: now) { $0 = sample() }
        let (_, data) = try Transfer.encode(.backup(saved))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(json["restoreID"])
        guard case .backup(let legacy) = try Transfer.decode(data, extension: "snapbackup", name: "SnapCards") else {
            return XCTFail("Expected an importable library backup")
        }
        XCTAssertNil(legacy.restoreID)
        let old = WidgetReview(book: legacy, now: now)
        let card = try XCTUnwrap(old.card)
        let button = try XCTUnwrap(WidgetTarget(encoded: card.id.uuidString))
        var live = legacy
        try button.apply(.flip, wasBack: false, in: &live, now: now, premium: true, expectedDue: card.schedule.due)
        XCTAssertEqual(live.flipped, card.id)
        let newBook = try disk.update(at: now, restoring: true) { $0 = legacy }
        XCTAssertNotNil(newBook.restoreID)
        XCTAssertThrowsError(try tap(.good, old, disk))
    }

    func testRestoreIntoExistingEmptyLibraryAlwaysReplacesBothStamps() throws {
        let disk = try archive()
        let empty = try disk.update(at: now) { $0 = Book() }
        XCTAssertNotNil(empty.restoreID)
        XCTAssertNil(WidgetReview(book: empty, now: now).card)
        var incoming = sample()
        incoming.restoreID = UUID()
        let oldButton = WidgetReview(book: incoming, now: now)
        let restored = try disk.update(at: now, restoring: true) { $0 = incoming }
        XCTAssertNotNil(restored.restoreID)
        XCTAssertNotEqual(restored.restoreID, empty.restoreID)
        XCTAssertNotEqual(restored.restoreID, incoming.restoreID)
        XCTAssertEqual(try disk.load().restoreID, restored.restoreID)
        XCTAssertThrowsError(try tap(.again, oldButton, disk))
        let fresh = WidgetReview(book: try disk.load(), now: now)
        XCTAssertEqual(try tap(.good, fresh, disk).reviews.map(\.grade), [.good])
    }

    func testMalformedButtonNeverFallsBackToLegacyID() {
        let id = UUID().uuidString
        for text in ["", ":", id + ":", id + ":bad", ":" + id, id + ":" + id + ":" + id] {
            XCTAssertNil(WidgetTarget(encoded: text))
        }
    }
}
