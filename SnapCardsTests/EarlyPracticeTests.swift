import Foundation
import XCTest
@testable import SnapCards

final class EarlyPracticeTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeBook(_ cards: [Card]) -> Book {
        Book(decks: [Deck(name: "Review", emoji: "", color: 0, cards: cards)])
    }

    func testEveryEarlyRatingPreservesForgottenCardAndStats() throws {
        let card = Card(front: "arise", back: "起身")
        var book = makeBook([card])
        try book.grade(card.id, .again, at: start)
        book.flipped = card.id
        let saved = book.decks[0].cards[0].schedule
        XCTAssertEqual(saved.due, start.addingTimeInterval(600))
        for grade in Grade.allCases {
            try book.grade(card.id, grade, at: start.addingTimeInterval(240), expected: saved)
            XCTAssertEqual(book.decks[0].cards[0].schedule, saved)
            XCTAssertEqual(book.flipped, card.id)
            XCTAssertEqual(book.reviews.count, 1)
        }
        XCTAssertEqual(book.due(at: saved.due).map(\.id), [card.id])
    }

    func testRoundCrossingDueDateAndNewRoundAtExactDeadline() throws {
        let card = Card(front: "arise", back: "起身")
        var book = makeBook([card])
        try book.grade(card.id, .again, at: start)
        let saved = book.decks[0].cards[0].schedule
        try book.grade(card.id, .easy, at: saved.due, expected: saved,
                       roundStart: saved.due.addingTimeInterval(-1))
        XCTAssertEqual(book.reviews.count, 1)
        try book.grade(card.id, .again, at: saved.due, expected: saved, roundStart: saved.due)
        XCTAssertEqual(book.reviews.count, 2)
        XCTAssertEqual(book.decks[0].cards[0].schedule.due, saved.due.addingTimeInterval(600))
        XCTAssertThrowsError(try book.grade(card.id, .good, at: saved.due, expected: saved))
    }

    func testMixedQueueKeepsNewCardsGradableAndRejectsRemovedCards() throws {
        var new = Card(front: "new", back: "新")
        new.schedule.due = start.addingTimeInterval(900)
        var learned = Card(front: "learned", back: "熟")
        learned.schedule = learned.schedule.next(.good, at: start)
        var book = makeBook([new, learned])
        try book.grade(new.id, .again, at: start, expected: new.schedule)
        try book.grade(learned.id, .again, at: start, expected: learned.schedule)
        XCTAssertEqual(book.reviews.count, 1)
        XCTAssertEqual(book.decks[0].cards[0].schedule.due, start.addingTimeInterval(600))
        XCTAssertEqual(book.decks[0].cards[1].schedule, learned.schedule)
        book.decks[0].cards[1].deletedAt = start
        XCTAssertThrowsError(try book.grade(learned.id, .again, at: start, expected: learned.schedule))
    }

    func testLegacyLapseAndNewNeutralEaseRoundTrip() throws {
        let legacy = Data(#"{"repetitions":0,"interval":0,"ease":2.3,"due":600}"#.utf8)
        let old = try JSONDecoder().decode(Schedule.self, from: legacy)
        XCTAssertTrue(old.isPractice(at: old.due.addingTimeInterval(-1)))
        XCTAssertFalse(old.isPractice(at: old.due))
        var prior = Schedule()
        prior.ease = 2.7
        let lapse = prior.next(.again, at: start)
        let restored = try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(lapse))
        XCTAssertEqual(restored.ease, 2.5, accuracy: 0.00001)
        XCTAssertTrue(restored.isPractice(at: start))
    }
}
