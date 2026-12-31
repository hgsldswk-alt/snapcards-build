import XCTest
@testable import SnapCards

final class Study20Tests: XCTestCase {
    func testTwentyGradesSurviveReopenAndRejectDuplicateLastAndEarlierEvents() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let lesson = try XCTUnwrap(Lesson.all.first { $0.id == "nato" })
        var deck = lesson.deck(language: 1)
        deck.cards = Array(deck.cards.prefix(20))
        let ids = deck.cards.map(\.id)
        XCTAssertEqual(Set(ids).count, 20)
        let start = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12)))
        let initial = try Archive(root: root).update(at: start) { $0 = Book(decks: [deck]) }
        guard case let .study(queue, _) = Presentation.spacedStudy(initial.decks[0].due(at: start), deck.name) else {
            return XCTFail("Expected the actual review queue")
        }
        XCTAssertEqual(queue.map(\.id), ids)
        XCTAssertEqual(queue.map(\.front).joined(), "ABCDEFGHIJKLMNOPQRST")
        var dates: [Date] = []
        var grades: [Grade] = []
        for (index, card) in queue.enumerated() {
            let now = start.addingTimeInterval(Double(index * 2))
            let grade: Grade = index == 19 ? .again : .good
            try Archive(root: root).update(at: now) { book in
                try book.grade(card.id, grade, at: now, expected: card.schedule, roundStart: start)
            }
            grades.append(grade)
            dates.append(now)
            for extra in [grade, grade == .again ? .good : .again] {
                XCTAssertThrowsError(try Archive(root: root).update(at: now) { book in
                    try book.grade(card.id, extra, at: now, expected: card.schedule, roundStart: start)
                }) { error in
                    guard case Archive.Failure.changed = error else { return XCTFail("Unexpected failure: \(error)") }
                }
            }
            let reopened = try Archive(root: root).load()
            XCTAssertEqual(reopened.reviews.map(\.date), dates)
            XCTAssertEqual(reopened.reviews.map(\.grade), grades)
            XCTAssertEqual(reopened.decks[0].cards.map(\.id), ids)
            XCTAssertEqual(reopened.decks[0].due(at: now).map(\.id), Array(ids.dropFirst(index + 1)))
            for (i, saved) in reopened.decks[0].cards.enumerated() {
                XCTAssertTrue(saved.matchesContent(of: deck.cards[i]))
                XCTAssertEqual(saved.schedule, i <= index ? Schedule().next(grades[i], at: dates[i]) : Schedule())
            }
        }
        let last = try XCTUnwrap(dates.last)
        let saved = try Archive(root: root).load()
        XCTAssertEqual(History(saved.reviews, now: last).rate, 95)
        XCTAssertTrue(saved.due(at: last.addingTimeInterval(599)).isEmpty)
        XCTAssertEqual(saved.due(at: last.addingTimeInterval(600)).map(\.id), [try XCTUnwrap(ids.last)])
        let late = last.addingTimeInterval(600)
        let stale = try XCTUnwrap(queue.last)
        XCTAssertThrowsError(try Archive(root: root).update(at: late) { book in
            try book.grade(stale.id, .easy, at: late, expected: stale.schedule, roundStart: start)
        })
        let final = try Archive(root: root).load()
        XCTAssertEqual(final.reviews.map(\.grade), grades)
        XCTAssertEqual(final.reviews.map(\.date), dates)
        XCTAssertEqual(final.decks[0].cards.map(\.schedule), saved.decks[0].cards.map(\.schedule))
    }
}
