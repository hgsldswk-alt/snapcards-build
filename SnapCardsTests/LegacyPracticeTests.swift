import Foundation
import XCTest
@testable import SnapCards

final class LegacyPracticeTests: XCTestCase {
    private func oldCard() throws -> Card {
        let data = Data(#"{"repetitions":0,"interval":0,"ease":2.5,"due":600}"#.utf8)
        var card = Card(front: "arise", back: "出现")
        card.schedule = try JSONDecoder().decode(Schedule.self, from: data)
        return card
    }

    func testLegacyNeutralLapseSurvivesReencodingAndMixedRound() throws {
        let old = try oldCard()
        var new = Card(front: "new", back: "新")
        new.schedule.due = old.schedule.due
        let initial = Book(decks: [Deck(name: "Mixed", emoji: "", color: 0, cards: [old, new])])
        let encoded = try JSONEncoder().encode(initial)
        var restored = try JSONDecoder().decode(Book.self, from: encoded)
        let early = old.schedule.due.addingTimeInterval(-60)
        try restored.grade(old.id, .easy, at: early, expected: old.schedule)
        try restored.grade(new.id, .again, at: early, expected: new.schedule)
        XCTAssertEqual(restored.decks[0].cards[0].schedule, old.schedule)
        XCTAssertEqual(restored.reviews.count, 1)
        XCTAssertEqual(restored.due(at: old.schedule.due).map(\.id), [old.id])
    }

    func testClockRollbackAfterOpeningAtDeadlineDoesNotDropReview() throws {
        let old = try oldCard()
        let due = old.schedule.due
        var book = Book(decks: [Deck(name: "Clock", emoji: "", color: 0, cards: [old])])
        try book.grade(old.id, .again, at: due.addingTimeInterval(-1),
                       expected: old.schedule, roundStart: due)
        XCTAssertEqual(book.reviews.map(\.date), [due])
        XCTAssertEqual(book.decks[0].cards[0].schedule.due, due.addingTimeInterval(600))
        XCTAssertThrowsError(try book.grade(old.id, .good, at: due, expected: old.schedule))
        XCTAssertEqual(book.reviews.count, 1)
    }
}
