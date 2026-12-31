import XCTest
import PDFKit
import UIKit
@testable import SnapCards

final class PaperRangeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func deck(_ cards: [Card]) -> Deck {
        Deck(name: "Trip", emoji: "🚆", color: 1, cards: cards)
    }

    func testHomeAndPrintNumberTwinsBeforeSkippingEmptyDecks() {
        let first = deck([Card(front: "Q", back: "A")])
        let second = deck([Card(front: "Q", back: "B")])
        var removed = deck([Card(front: "Gone", back: "A")])
        removed.deletedAt = now
        var empty = deck([Card(front: "Hidden", back: "A")])
        empty.cards[0].deletedAt = now
        let book = Book(decks: [removed, first, empty, second])
        let home = PaperDeckOption.list(in: book, nonemptyOnly: true)
        let menu = PaperDeckOption.list(in: book)
        XCTAssertEqual(home.map(\.id), [first.id, second.id])
        XCTAssertEqual(home.map(\.title), ["1. 🚆 Trip", "3. 🚆 Trip"])
        XCTAssertEqual(menu.map(\.id), [first.id, empty.id, second.id])
        XCTAssertEqual(menu.first { $0.id == second.id }?.title, home.last?.title)
        XCTAssertTrue(PaperDeckOption.list(in: Book(decks: [removed])).isEmpty)
    }

    func testEmptyRangesAndManualRemovalOfLastCard() throws {
        var source = deck([])
        for range in PaperRange.allCases {
            let selection = PaperSelection(deckID: source.id, range: range)
            let empty = try XCTUnwrap(selection.choice(in: Book(decks: [source]), at: now))
            XCTAssertTrue(empty.batch.cards.isEmpty)
            XCTAssertFalse(empty.hasCandidates)
            XCTAssertFalse(empty.includePhotos)
        }
        let card = Card(front: "Q", back: "A", image: Data([1]))
        source.cards = [card]
        let book = Book(decks: [source])
        var selection = PaperSelection(deckID: source.id)
        selection.photoApproval = selection.choice(in: book, at: now)?.batch
        selection.pickedIDs = []
        let empty = try XCTUnwrap(selection.choice(in: book, at: now))
        XCTAssertTrue(empty.batch.cards.isEmpty)
        XCTAssertTrue(empty.hasCandidates)
        XCTAssertFalse(empty.includePhotos)
        XCTAssertFalse(empty.batch.hasPhotos)
        selection.pickedIDs = nil
        let restored = try XCTUnwrap(selection.choice(in: book, at: now))
        XCTAssertEqual(restored.batch.cards.map(\.id), [card.id])
        XCTAssertFalse(restored.includePhotos)
    }

    func testStaleExclusionCannotOfferSelectAllAfterLastCandidateLeaves() throws {
        let card = Card(front: "Q", back: "A")
        var source = deck([card])
        source.speakingRetryIDs = [card.id]
        for range in PaperRange.allCases {
            var book = Book(decks: [source])
            var selection = PaperSelection(deckID: source.id, range: range)
            selection.pickedIDs = []
            let manual = try XCTUnwrap(selection.choice(in: book, at: now))
            XCTAssertTrue(manual.hasCandidates)
            XCTAssertTrue(manual.batch.cards.isEmpty)
            switch range {
            case .all: book.decks[0].cards[0].deletedAt = now
            case .due: book.decks[0].cards[0].schedule.due = .distantFuture
            case .retry: try book.recordSpeaking(card, in: source.id, needsRetry: false)
            }
            let stale = try XCTUnwrap(selection.choice(in: book, at: now))
            XCTAssertFalse(stale.hasCandidates)
            XCTAssertTrue(stale.batch.cards.isEmpty)
            XCTAssertNotEqual(stale, manual)
        }
    }

    func testPicksDoNotSilentlyGrowAsCardsBecomeDue() throws {
        let a = Card(front: "A", back: "1")
        let b = Card(front: "B", back: "2")
        var c = Card(front: "C", back: "3")
        c.schedule.due = now.addingTimeInterval(60)
        let source = deck([a, b, c])
        var book = Book(decks: [source])
        var selection = PaperSelection(deckID: source.id, range: .due)
        selection.pickedIDs = [a.id]
        let later = now.addingTimeInterval(60)
        XCTAssertEqual(selection.choice(in: book, at: later)?.batch.cards.map(\.id), [a.id])
        book.decks[0].cards[0].deletedAt = later
        XCTAssertTrue(try XCTUnwrap(selection.choice(in: book, at: later)).batch.cards.isEmpty)
        selection.select(deckID: source.id, range: .all)
        XCTAssertNil(selection.pickedIDs)
        XCTAssertEqual(selection.choice(in: book, at: later)?.batch.cards.map(\.id), [b.id, c.id])
    }

    func testLeavingTheRangeRequiresPickingTheSameCardAgain() throws {
        let a = Card(front: "A", back: "1", image: Data([1]))
        let b = Card(front: "B", back: "2")
        let source = deck([a, b])
        for softDelete in [true, false] {
            var book = Book(decks: [source])
            var selection = PaperSelection(deckID: source.id, range: .due)
            selection.pickedIDs = [a.id, b.id]
            selection.photoApproval = selection.choice(in: book, at: now)?.batch
            if softDelete { book.decks[0].cards[0].deletedAt = now }
            else { book.decks[0].cards[0].schedule = a.schedule.next(.again, at: now) }
            let reduced = try XCTUnwrap(selection.choice(in: book, at: now))
            XCTAssertEqual(reduced.batch.cards.map(\.id), [b.id])
            selection.reconcile(with: reduced.batch)
            book.decks[0].cards[0].deletedAt = nil
            let later = now.addingTimeInterval(600)
            XCTAssertEqual(source.due(at: later).count, 2)
            XCTAssertEqual(book.decks[0].due(at: later).count, 2)
            XCTAssertEqual(selection.choice(in: book, at: later)?.batch.cards.map(\.id), [b.id])
            XCTAssertNil(selection.photoApproval)
            selection.reconcile(with: nil)
            XCTAssertEqual(selection.pickedIDs, Set<UUID>())
        }
    }

    func testIdenticalTextIsExcludedByIDOnly() throws {
        let a = Card(front: "bank", back: "銀行")
        let b = Card(front: a.front, back: a.back)
        let source = deck([a, b])
        let book = Book(decks: [source])
        var selection = PaperSelection(deckID: source.id)
        selection.pickedIDs = [b.id, UUID()]
        let first = try XCTUnwrap(selection.choice(in: book, at: now))
        XCTAssertEqual(first.batch.cards.map(\.id), [b.id])
        selection.pickedIDs = [a.id]
        let second = try XCTUnwrap(selection.choice(in: book, at: now))
        XCTAssertEqual(second.batch.cards.map(\.id), [a.id])
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(book.decks[0].cards.map(\.id), [a.id, b.id])
    }

    func testDuePreservesDeckOrderIncludesNewAndWaitsTenMinutesAfterAgain() {
        let fresh = Card(front: "New", back: "A")
        var overdue = Card(front: "Past", back: "B")
        overdue.schedule.repetitions = 3
        overdue.schedule.due = now.addingTimeInterval(-60)
        var justDue = Card(front: "Now", back: "C")
        justDue.schedule.due = now
        var again = Card(front: "Again", back: "D")
        again.schedule = again.schedule.next(.again, at: now)
        let source = deck([justDue, again, overdue, fresh])
        let selection = PaperSelection(deckID: source.id, range: .due)
        let book = Book(decks: [source])
        let initial = selection.choice(in: book, at: now)
        XCTAssertEqual(initial?.batch.cards.map(\.id), [justDue.id, overdue.id, fresh.id])
        XCTAssertEqual(initial, selection.choice(in: book, at: now.addingTimeInterval(599)))
        let later = selection.choice(in: book, at: now.addingTimeInterval(600))
        XCTAssertNotEqual(later, initial)
        XCTAssertEqual(later?.batch.cards.map(\.id), source.cards.map(\.id))
    }

    func testRetryUsesSpeakingMarksOnlyAndIgnoresStaleOrInvalidCards() throws {
        var marked = Card(front: "Q", back: "A")
        marked.schedule.due = .distantFuture
        let missed = Card(front: "Q", back: "A")
        let hard = Card(front: "Hard", back: "B")
        let blank = Card(front: " \n", back: "C")
        var source = deck([missed, marked, hard, blank])
        source.speakingRetryIDs = [UUID(), blank.id]
        var book = Book(decks: [source])
        let selection = PaperSelection(deckID: source.id, range: .retry)
        try book.grade(missed.id, .again, at: now)
        try book.grade(hard.id, .hard, at: now)
        XCTAssertEqual(selection.choice(in: book, at: now)?.batch.cards.count, 0)
        try book.recordSpeaking(marked, in: source.id, needsRetry: true)
        XCTAssertEqual(selection.choice(in: book, at: now)?.batch.cards.map(\.id), [marked.id])
        try book.recordSpeaking(marked, in: source.id, needsRetry: false)
        XCTAssertEqual(selection.choice(in: book, at: now)?.batch.cards.count, 0)
    }

    func testDeletedCardAndDeckNeverFallBackToOpeningSnapshot() throws {
        let card = Card(front: "Q", back: "A", image: Data([1]))
        var source = deck([card])
        source.speakingRetryIDs = [card.id]
        for range in PaperRange.allCases {
            var book = Book(decks: [source])
            var selection = PaperSelection(deckID: source.id, range: range)
            let opening = try XCTUnwrap(selection.choice(in: book, at: now))
            XCTAssertEqual(opening.batch.cards.map(\.id), [card.id])
            selection.photoApproval = opening.batch
            book.decks[0].cards[0].deletedAt = now
            let after = try XCTUnwrap(selection.choice(in: book, at: now))
            XCTAssertTrue(after.batch.cards.isEmpty)
            XCTAssertFalse(after.includePhotos)
            book.decks[0].cards[0].deletedAt = nil
            book.decks[0].deletedAt = now
            XCTAssertNil(selection.choice(in: book, at: now))
            XCTAssertNil(selection.choice(in: Book(), at: now))
        }
    }

    func testSameNameDeckAndRangeSwitchesResetPhotosEvenWhenSwitchingBack() throws {
        let card = Card(front: "Q", back: "A", image: Data([1]))
        let a = deck([card, Card(front: "Extra", back: "B")])
        let b = deck([Card(front: card.front, back: card.back, image: card.payload)])
        let book = Book(decks: [a, b])
        var selection = PaperSelection(deckID: a.id)
        selection.pickedIDs = [a.cards[0].id]
        let plain = try XCTUnwrap(selection.choice(in: book, at: now))
        XCTAssertFalse(plain.includePhotos)
        XCTAssertNil(try XCTUnwrap(PaperCards.pieces(for: card, number: 1).first).image)
        selection.photoApproval = plain.batch
        let photos = try XCTUnwrap(selection.choice(in: book, at: now))
        XCTAssertTrue(photos.includePhotos)
        XCTAssertNotEqual(plain, photos)
        let pieces = PaperCards.pieces(for: card, number: 1, includePhotos: photos.includePhotos)
        XCTAssertEqual(pieces.first?.image, card.payload)
        selection.select(deckID: b.id, range: .all)
        let other = try XCTUnwrap(selection.choice(in: book, at: now))
        XCTAssertEqual(other.batch.cards.map(\.id), [b.cards[0].id])
        XCTAssertFalse(other.includePhotos)
        XCTAssertNil(selection.pickedIDs)
        selection.photoApproval = other.batch
        selection.select(deckID: b.id, range: .due)
        let due = try XCTUnwrap(selection.choice(in: book, at: now))
        XCTAssertNotEqual(due, other)
        XCTAssertFalse(due.includePhotos)
        selection.select(deckID: b.id, range: .all)
        XCTAssertEqual(selection.choice(in: book, at: now), other)
        selection.select(deckID: a.id, range: .all)
        XCTAssertEqual(selection.choice(in: book, at: now)?.includePhotos, false)
    }

    func testReorderInvalidatesPreviewAndPreservesExclusions() throws {
        let source = deck((1...3).map { Card(front: "\($0)", back: "A") })
        var selection = PaperSelection(deckID: source.id)
        selection.pickedIDs = [source.cards[0].id, source.cards[2].id]
        var book = Book(decks: [source])
        let original = try XCTUnwrap(selection.choice(in: book, at: now))
        book.decks[0].cards.reverse()
        let reversed = try XCTUnwrap(selection.choice(in: book, at: now))
        XCTAssertNotEqual(reversed, original)
        XCTAssertEqual(reversed.batch.cards.map(\.front), ["3", "1"])
    }

    func testTextPhotoAndTitleEditsInvalidateSameIDRequest() throws {
        let source = deck([Card(front: "Q", back: "A", image: Data([1]))])
        var selection = PaperSelection(deckID: source.id)
        let book = Book(decks: [source])
        selection.photoApproval = selection.choice(in: book, at: now)?.batch
        let approved = try XCTUnwrap(selection.choice(in: book, at: now))
        XCTAssertTrue(approved.includePhotos)
        let edits: [(inout Deck) -> Void] = [
            { $0.name = "Updated" }, { $0.cards[0].front = "New" },
            { $0.cards[0].back = "New" }, { $0.cards[0].payload = Data([2]) }
        ]
        for edit in edits {
            var copy = source
            edit(&copy)
            let changed = try XCTUnwrap(selection.choice(in: Book(decks: [copy]), at: now))
            XCTAssertNotEqual(changed.batch, approved.batch)
            XCTAssertFalse(changed.includePhotos)
        }
        var referenced = source
        referenced.cards[0].payload = nil
        referenced.cards[0].photoID = UUID()
        let first = selection.choice(in: Book(decks: [referenced]), at: now)
        referenced.cards[0].photoID = UUID()
        XCTAssertNotEqual(selection.choice(in: Book(decks: [referenced]), at: now), first)
    }

    func testArchiveReplacementAndRemovalRevokeOriginalPhotoApproval() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let archive = Archive(root: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = deck([Card(front: "Q", back: "A", image: Data([1]))])
        let saved = try archive.update(at: now) { $0.decks = [source] }
        let original = try XCTUnwrap(saved.decks[0].cards[0].photoID)
        var selection = PaperSelection(deckID: source.id)
        let plain = try XCTUnwrap(selection.choice(in: saved, at: now))
        XCTAssertFalse(plain.includePhotos)
        XCTAssertNil(PaperCards.pieces(for: plain.batch.cards[0], number: 1).first?.image)
        selection.photoApproval = plain.batch
        XCTAssertEqual(selection.choice(in: saved, at: now)?.includePhotos, true)

        let tomorrow = now.addingTimeInterval(86400)
        let changed = try archive.update(at: tomorrow) { $0.decks[0].cards[0].image = Data([2]) }
        let replacement = try XCTUnwrap(changed.decks[0].cards[0].photoID)
        XCTAssertNotEqual(original, replacement)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(archive.photoURL(original))), Data([1]))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(archive.photoURL(replacement))), Data([2]))
        let updated = try XCTUnwrap(selection.choice(in: changed, at: tomorrow))
        XCTAssertFalse(updated.includePhotos)
        selection.photoApproval = updated.batch
        let removed = try archive.update(at: tomorrow) { $0.decks[0].cards[0].image = nil }
        let text = try XCTUnwrap(selection.choice(in: removed, at: tomorrow))
        XCTAssertFalse(text.batch.hasPhotos)
        XCTAssertFalse(text.includePhotos)
    }

    func testDelayedExportRequiresCurrentPreviewAndLivePhotoChoice() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let card = Card(front: "Q", back: "A", image: image)
        let source = deck([card, Card(front: "Other", back: "B")])
        var book = Book(decks: [source])
        var selection = PaperSelection(deckID: source.id)
        selection.photoApproval = selection.choice(in: book, at: now)?.batch
        let approved = try XCTUnwrap(selection.choice(in: book, at: now))
        XCTAssertTrue(approved.includePhotos)
        let bytes = PaperCards.pdf(cards: approved.batch.cards, includePhotos: approved.includePhotos)
        let result = PaperResult(choice: approved, data: bytes)
        func export() -> Data? {
            result.exportData(for: result.id, current: selection.choice(in: book, at: now))
        }
        XCTAssertEqual(export(), bytes)
        XCTAssertNil(result.exportData(for: UUID(), current: approved))
        selection.photoApproval = nil
        XCTAssertNil(export())
        selection.pickedIDs = [source.cards[0].id]
        selection.photoApproval = selection.choice(in: book, at: now)?.batch
        XCTAssertEqual(selection.choice(in: book, at: now)?.includePhotos, true)
        XCTAssertNil(export())
        selection.pickedIDs = nil
        selection.photoApproval = approved.batch
        book.decks[0].cards[0].image = nil
        XCTAssertNil(export())
        book.decks[0].cards[0] = card
        book.decks[0].cards[0].deletedAt = now
        XCTAssertNil(export())
        book.decks[0].deletedAt = now
        XCTAssertNil(export())
    }

    func testExcludingNinthCardRemovesSecondSheetAndItsContents() throws {
        let source = deck((1...9).map { Card(front: "Prompt\($0)", back: "Answer\($0)") })
        let book = Book(decks: [source])
        var selection = PaperSelection(deckID: source.id)
        for expected in [2, 1] {
            let request = try XCTUnwrap(selection.choice(in: book, at: now))
            let bytes = PaperCards.pdf(cards: request.batch.cards, includePhotos: request.includePhotos)
            let preview = try XCTUnwrap(PaperDocument(data: bytes))
            XCTAssertEqual(preview.sheets, expected)
            let text = try XCTUnwrap(preview.document.string).filter { !$0.isWhitespace }
            XCTAssertEqual(text.contains("Prompt9"), expected == 2)
            XCTAssertEqual(text.contains("Answer9"), expected == 2)
            selection.pickedIDs = Set(source.cards.prefix(8).map(\.id))
        }
    }

    func testOneLongCardUsesActualPDFPagePairs() throws {
        let long = Card(front: "One", back: String(repeating: "Continuation\n", count: 200))
        let source = deck([long])
        let selection = PaperSelection(deckID: source.id)
        let request = try XCTUnwrap(selection.choice(in: Book(decks: [source]), at: now))
        let bytes = PaperCards.pdf(cards: request.batch.cards, includePhotos: request.includePhotos)
        let preview = try XCTUnwrap(PaperDocument(data: bytes))
        let pdf = try XCTUnwrap(PDFDocument(data: bytes))
        XCTAssertEqual(request.batch.cards.count, 1)
        XCTAssertGreaterThan(preview.sheets, 1)
        XCTAssertEqual(preview.sheets * 2, pdf.pageCount)
        pdf.removePage(at: pdf.pageCount - 1)
        XCTAssertNil(PaperDocument(data: try XCTUnwrap(pdf.dataRepresentation())))
    }
}
