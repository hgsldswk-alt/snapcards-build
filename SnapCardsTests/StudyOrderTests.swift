import Foundation
import XCTest
@testable import SnapCards

final class StudyOrderTests: XCTestCase {
    private func round(_ cards: [Card]) throws -> [Card] {
        guard case let .study(result, title) = Presentation.spacedStudy(cards, "Desk") else {
            throw NSError(domain: "UnexpectedPresentation", code: 1)
        }
        XCTAssertEqual(title, "Desk")
        XCTAssertEqual(result.first?.id, cards.first?.id)
        XCTAssertEqual(result.count, cards.count)
        XCTAssertEqual(Set(result.map(\.id)), Set(cards.map(\.id)))
        return result
    }

    func testSamePromptAndReverseCanUseDifferentSeparators() throws {
        let cards = [Card(front: "bank", back: "銀行"), Card(front: " bank\n", back: "岸"),
                     Card(front: "岸", back: "bank"), Card(front: "apple", back: "りんご"),
                     Card(front: "glass", back: "グラス")]
        let result = try round(cards)
        XCTAssertEqual(result.map(\.id), [0, 3, 1, 4, 2].map { cards[$0].id })
        XCTAssertEqual(result[2].front, " bank\n")
        XCTAssertEqual(try round(result).map(\.id), result.map(\.id))
    }

    func testTailCanBorrowWithoutMovingTheFirstCard() throws {
        let cards = [Card(front: "A", back: "1"), Card(front: "B", back: "2"),
                     Card(front: "cat", back: "猫"), Card(front: "猫", back: "cat")]
        XCTAssertEqual(try round(cards).map(\.front), ["A", "cat", "B", "猫"])
    }

    func testRemovingADividerMustNotExposeASecondPair() throws {
        let cards = [Card(front: "A", back: "B"), Card(front: "B", back: "A"),
                     Card(front: "X", back: "Y"), Card(front: "B", back: "C"),
                     Card(front: "Z", back: "W")]
        XCTAssertEqual(try round(cards).map(\.front), ["A", "Z", "B", "X", "B"])
    }

    func testAnEssentialSeparatorStaysBetweenTwoMeaningsOfTheSamePrompt() throws {
        let cards = [Card(front: "銀行", back: "bank"), Card(front: "bank", back: "銀行"),
                     Card(front: "apple", back: "りんご"), Card(front: "bank", back: "岸")]
        let result = try round(cards)
        XCTAssertEqual(result.map(\.id), [0, 3, 2, 1].map { cards[$0].id })
        XCTAssertEqual(result.map(\.back), ["bank", "岸", "りんご", "銀行"])
    }

    func testNoCardIsBuriedWhenSeparationIsImpossible() throws {
        let repeated = (0..<30).map { Card(front: "same", back: String($0)) }
        for count in [0, 1, 2, 30] {
            let input = Array(repeated.prefix(count))
            XCTAssertEqual(try round(input).map(\.id), input.map(\.id))
        }
        let pair = [Card(front: "A", back: "B"), Card(front: "B", back: "A")]
        XCTAssertEqual(try round(pair).map(\.id), pair.map(\.id))
    }

    func testSharedPhotoBlankPromptsAndCaseDoNotImplyAPair() throws {
        let photo = UUID()
        var cards = [Card(front: "", back: "1"), Card(front: " \n", back: "2"),
                     Card(front: "US", back: "country"), Card(front: "us", back: "pronoun"),
                     Card(front: "C++", back: "language"), Card(front: "C", back: "language")]
        for i in cards.indices { cards[i].photoID = photo }
        let result = try round(cards)
        XCTAssertEqual(result.map(\.id), cards.map(\.id))
        XCTAssertTrue(result.allSatisfy { $0.photoID == photo })
    }

    func testDueRoundKeepsScheduleIdentityTrashAndWidgetGuards() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var cards = [Card(front: "red", back: "赤"), Card(front: "赤", back: "red"),
                     Card(front: "blue", back: "青"), Card(front: "later", back: "future"),
                     Card(front: "gone", back: "deleted")]
        for i in cards.indices { cards[i].schedule.due = now.addingTimeInterval(Double(i - 2)) }
        cards[4].deletedAt = now
        cards[4].schedule.due = .distantPast
        cards[2].payload = Data([17, 19])
        let deck = Deck(name: "Colours", emoji: "", color: 0, cards: cards)
        var book = Book(decks: [deck])
        let due = book.due(at: now)
        let result = try round(due)
        XCTAssertEqual(result.map(\.front), ["red", "blue", "赤"])
        XCTAssertEqual(result[1].payload, cards[2].payload)
        XCTAssertEqual(book.due(at: now).map(\.id), due.map(\.id))
        XCTAssertEqual(deck.due(at: now).map(\.id), due.map(\.id))
        XCTAssertEqual(WidgetReview(book: book, now: now).card?.id, result[0].id)
        for card in result {
            try book.grade(card.id, .good, at: now, expected: card.schedule)
            XCTAssertThrowsError(try book.grade(card.id, .easy, at: now, expected: card.schedule))
        }
        XCTAssertEqual(book.reviews.count, 3)
        XCTAssertEqual(book.decks[0].cards.map(\.id), cards.map(\.id))
        XCTAssertTrue(book.due(at: now).isEmpty)
        XCTAssertEqual(book.decks[0].cards[3].schedule, cards[3].schedule)
        XCTAssertEqual(book.decks[0].cards[4].deletedAt, now)
    }

    func testRealLessonPairsRetainBothDirectionsInAllThreeLanguages() throws {
        let lesson = try XCTUnwrap(Lesson.all.first { $0.id == "hiragana" })
        for language in 0..<3 {
            let sample = lesson.deck(language: language).cards.prefix(8)
            let input = sample.flatMap { [$0, Card(front: $0.back, back: $0.front)] }
            let result = try round(input)
            XCTAssertEqual(result.count, 16)
            for (a, b) in zip(result, result.dropFirst()) {
                XCTAssertFalse(a.front == b.back && a.back == b.front)
            }
        }
    }
}
