import XCTest
@testable import SnapCards

final class SpeakingTests: XCTestCase {
    func testArchiveReopenAfterOneAnswerKeepsWidgetAndScheduleIntact() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = Archive(root: root)
        let deck = try XCTUnwrap(Lesson.all.first).deck(language: 2)
        let card = try XCTUnwrap(deck.cards.first)
        try archive.update { $0.decks = [deck] }
        let scheduled = try archive.update { book in
            try book.grade(card.id, .easy, at: Date())
            book.flipped = card.id
        }
        try archive.update { try $0.recordSpeaking(card, in: deck.id, needsRetry: true) }
        let reopened = try Archive(root: root).load()
        XCTAssertEqual(reopened.decks[0].speakingCards(retryOnly: true).map(\.id), [card.id])
        XCTAssertEqual(reopened.decks[0].cards[0].schedule, scheduled.decks[0].cards[0].schedule)
        XCTAssertEqual(reopened.reviews.count, 1)
        XCTAssertEqual(reopened.reviews.first?.grade, .easy)
        XCTAssertEqual(reopened.flipped, card.id)
        XCTAssertEqual(reopened.usage, scheduled.usage)
        XCTAssertEqual(reopened.decks[0].cards[0].front, card.front)
        XCTAssertEqual(reopened.decks[0].cards[0].back, card.back)
        try archive.update { try $0.recordSpeaking(card, in: deck.id, needsRetry: false) }
        let cleared = try Archive(root: root).load()
        XCTAssertTrue(cleared.decks[0].speakingCards(retryOnly: true).isEmpty)
    }

    func testRevealRequiredAndFailedOrRepeatedTapDoesNotAdvance() throws {
        let deck = try XCTUnwrap(Demo.sample().decks.first)
        var round = SpeakingRound(deck: deck, retryOnly: false)
        let first = try XCTUnwrap(round.current)
        round.answer(first.id, needsRetry: true) { _, _ in XCTFail("Hidden answer"); return true }
        round.reveal(first.id)
        round.answer(first.id, needsRetry: true) { _, _ in false }
        XCTAssertTrue(round.revealed)
        XCTAssertEqual(round.current?.id, first.id)
        round.answer(first.id, needsRetry: true) { _, _ in true }
        XCTAssertFalse(round.revealed)
        let second = try XCTUnwrap(round.current)
        round.reveal(first.id)
        XCTAssertFalse(round.revealed)
        round.reveal(second.id)
        round.answer(first.id, needsRetry: false) { _, _ in XCTFail("Stale tap"); return true }
        XCTAssertEqual(round.index, 1)
        XCTAssertEqual(round.mastered, 0)
        XCTAssertEqual(round.current?.id, second.id)
    }

    func testRetryQueueStaysInDeckOrderAndDoesNotSkipOnRemoval() throws {
        let deck = try XCTUnwrap(Demo.sample().decks.first)
        var book = Book(decks: [deck])
        XCTAssertNil(SpeakingRound(deck: deck, retryOnly: true).current)
        let a = deck.cards[0], b = deck.cards[2]
        for card in [b, a, a] { try book.recordSpeaking(card, in: deck.id, needsRetry: true) }
        var round = SpeakingRound(deck: book.decks[0], retryOnly: true)
        XCTAssertEqual(round.count, 2)
        for card in [a, b] {
            XCTAssertEqual(round.current?.id, card.id)
            round.reveal(card.id)
            round.answer(card.id, needsRetry: card.id == b.id) { current, retry in
                do { try book.recordSpeaking(current, in: deck.id, needsRetry: retry); return true }
                catch { XCTFail(String(describing: error)); return false }
            }
        }
        XCTAssertNil(round.current)
        XCTAssertEqual(round.mastered, 1)
        XCTAssertEqual(book.decks[0].speakingCards(retryOnly: true).map(\.id), [b.id])
        XCTAssertTrue(book.reviews.isEmpty)
    }

    func testIdenticalTextInDifferentDecksAndStaleOrDeletedCards() throws {
        func makeDeck() -> Deck {
            Deck(name: "旅行", emoji: "🚆", color: 1, cards: [Card(front: "駅はどこですか。", back: "Where is the station?")])
        }
        let a = makeDeck(), b = makeDeck(), card = a.cards[0]
        var book = Book(decks: [a, b])
        try book.recordSpeaking(card, in: a.id, needsRetry: true)
        XCTAssertThrowsError(try book.recordSpeaking(card, in: b.id, needsRetry: true))
        XCTAssertNil(book.decks[1].speakingRetryIDs)
        book.decks[0].cards[0].back = "New answer"
        XCTAssertThrowsError(try book.recordSpeaking(card, in: a.id, needsRetry: false))
        let edited = book.decks[0].cards[0]
        book.decks[0].cards[0].deletedAt = Demo.now
        XCTAssertTrue(book.decks[0].speakingCards(retryOnly: true).isEmpty)
        XCTAssertThrowsError(try book.recordSpeaking(edited, in: a.id, needsRetry: false))
        book.decks[0].cards[0].deletedAt = nil
        XCTAssertEqual(book.decks[0].speakingCards(retryOnly: true).first?.back, edited.back)
        book.decks[0].deletedAt = Demo.now
        XCTAssertTrue(book.decks[0].speakingCards(retryOnly: false).isEmpty)
        XCTAssertThrowsError(try book.recordSpeaking(edited, in: a.id, needsRetry: false))
        book.decks[0].deletedAt = nil
        book.decks[0].cards[0].deletedAt = .distantPast
        book.prune(at: Demo.now)
        XCTAssertNil(book.decks[0].speakingRetryIDs)
    }

    func testV1WithoutMarksAndPrivateBackupVersusPublicShare() throws {
        let deck = try XCTUnwrap(Demo.sample().decks.first)
        let legacy = try JSONEncoder().encode(Book(decks: [deck]))
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("speakingRetryIDs"))
        var book = try JSONDecoder().decode(Book.self, from: legacy)
        try book.recordSpeaking(deck.cards[0], in: deck.id, needsRetry: true)
        let (_, backup) = try Transfer.encode(.backup(book))
        let (_, share) = try Transfer.encode(.deck(book.decks[0]))
        guard case .backup(let restored) = try Transfer.decode(backup, extension: "snapbackup", name: "test")
        else { return XCTFail("Could not restore") }
        XCTAssertEqual(restored.decks[0].speakingRetryIDs, Set([deck.cards[0].id]))
        XCTAssertFalse(String(decoding: share, as: UTF8.self).contains("speakingRetryIDs"))
        XCTAssertNil(try JSONDecoder().decode(Transfer.Package.self, from: share).deck.speakingRetryIDs)
    }
}
