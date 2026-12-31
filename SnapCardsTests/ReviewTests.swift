import Foundation
import XCTest
@testable import SnapCards

final class ReviewTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 86400

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    private func deck(_ cards: [Card], source: DeckSource = .custom) -> Deck {
        Deck(name: "Sample", emoji: "🌱", color: 0, cards: cards, source: source)
    }

    func testNewCardAndFourGrades() {
        let initial = Schedule()
        let tomorrow = utc.startOfDay(for: now).addingTimeInterval(day)
        let hard = initial.next(.hard, at: now, calendar: utc)
        let good = initial.next(.good, at: now, calendar: utc)
        let easy = initial.next(.easy, at: now, calendar: utc)
        XCTAssertEqual(hard.interval, 1)
        XCTAssertLessThan(hard.ease, good.ease)
        XCTAssertEqual(good.due, tomorrow)
        XCTAssertEqual(good.repetitions, 1)
        XCTAssertEqual(easy.interval, 4)
        XCTAssertGreaterThan(easy.ease, good.ease)
        XCTAssertEqual(initial.repetitions, 0)
        let reset = easy.next(.again, at: now, calendar: utc)
        XCTAssertEqual(reset.due, now.addingTimeInterval(600))
        XCTAssertEqual(reset.repetitions, 0)
        XCTAssertEqual(reset.interval, 0)
        XCTAssertEqual(reset.next(.good, at: reset.due, calendar: utc).interval, 1)
    }

    func testGrowingIntervalsAndDifficultyLimits() {
        var good = Schedule()
        for expected in [1, 6, 15, 38] {
            good = good.next(.good, at: now, calendar: utc)
            XCTAssertEqual(good.interval, expected)
        }
        var easy = good
        var missed = good
        for _ in 0..<60 {
            easy = easy.next(.easy, at: now, calendar: utc)
            missed = missed.next(.again, at: now, calendar: utc)
        }
        XCTAssertEqual(easy.interval, 36500)
        XCTAssertEqual(easy.ease, 3.5, accuracy: 0.0001)
        XCTAssertEqual(missed.ease, 1.3, accuracy: 0.0001)
    }

    func testNextDayUsesLocalMidnightAcrossSpringClockChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12)))
        let next = Schedule().next(.good, at: date, calendar: calendar).due
        XCTAssertEqual(calendar.component(.hour, from: next), 0)
        XCTAssertEqual(calendar.component(.day, from: next), 9)
        XCTAssertEqual(next.timeIntervalSince(calendar.startOfDay(for: date)), 23 * 3600, accuracy: 0.01)
    }

    func testFreeQuotaExcludesBuiltInSharedAndDeletedDecks() {
        var trash = deck([])
        trash.deletedAt = now
        var book = Book(decks: [deck([]), deck([]), deck([], source: .builtIn), deck([], source: .shared), trash])
        XCTAssertEqual(book.customCount, 2)
        XCTAssertTrue(book.usage.canCreate(book.customCount, pro: false))
        book.decks.append(deck([]))
        XCTAssertEqual(book.customCount, 3)
        XCTAssertFalse(book.usage.canCreate(book.customCount, pro: false))
        XCTAssertTrue(book.usage.canCreate(100, pro: true))
        XCTAssertTrue(book.usage.canScan(pro: false))
        XCTAssertTrue(book.usage.canPrint(pro: false))
        book.usage.scanned = true
        XCTAssertFalse(book.usage.canScan(pro: false))
        XCTAssertTrue(book.usage.canPrint(pro: false))
        book.usage.printed = true
        XCTAssertFalse(book.usage.canPrint(pro: false))
        XCTAssertTrue(book.usage.canScan(pro: true))
        XCTAssertTrue(book.usage.canPrint(pro: true))
    }

    func testRestoreCannotResetFreeTrials() {
        var imported = Usage(scanned: false, printed: true)
        imported.preserve(Usage(scanned: true, printed: false))
        imported.preserve(Usage())
        XCTAssertEqual(imported, Usage(scanned: true, printed: true))
    }

    func testHistoryGroupsDaysAndPreservesYesterdayUntilTonight() {
        let empty = History([], now: now, calendar: utc)
        XCTAssertEqual(empty.rate, 0)
        XCTAssertEqual(empty.streak, 0)
        let records = [
            Review(date: now.addingTimeInterval(-4 * day), grade: .again),
            Review(date: now.addingTimeInterval(-2 * day), grade: .good),
            Review(date: now.addingTimeInterval(-day), grade: .hard),
            Review(date: now.addingTimeInterval(-day + 30), grade: .easy)
        ]
        let history = History(records, now: now, calendar: utc)
        XCTAssertEqual(history.rate, 50)
        XCTAssertEqual(history.streak, 2)
        XCTAssertEqual(history.counts.count, 3)
        XCTAssertEqual(history.counts[utc.startOfDay(for: now.addingTimeInterval(-day))], 2)
        let today = records + [Review(date: now, grade: .good)]
        XCTAssertEqual(History(today, now: now, calendar: utc).streak, 3)
        XCTAssertEqual(History(records, now: now.addingTimeInterval(day), calendar: utc).streak, 0)
    }

    func testTrashIsHiddenAndRestorableBeforeThirtyDays() throws {
        let expired = now.addingTimeInterval(-30 * day)
        var removed = Card(front: "A", back: "1")
        removed.deletedAt = expired.addingTimeInterval(1)
        var tooOld = Card(front: "B", back: "2")
        tooOld.deletedAt = expired
        var recentDeck = deck([Card(front: "C", back: "3")])
        recentDeck.deletedAt = removed.deletedAt
        var oldDeck = deck([])
        oldDeck.deletedAt = expired
        let retained = deck([removed, tooOld])
        var book = Book(decks: [retained, recentDeck, oldDeck])
        XCTAssertTrue(book.due(at: now).isEmpty)
        XCTAssertEqual(book.active.count, 1)
        XCTAssertTrue(try XCTUnwrap(book.active.first).cards.isEmpty)
        XCTAssertThrowsError(try book.grade(removed.id, .easy, at: now))
        book.prune(at: now, calendar: utc)
        XCTAssertEqual(book.decks.map(\.id), [retained.id, recentDeck.id])
        guard book.decks.count == 2 else { return }
        XCTAssertEqual(book.decks[0].cards.map(\.id), [removed.id])
        guard !book.decks[0].cards.isEmpty else { return }
        book.decks[0].cards[0].deletedAt = nil
        book.decks[1].deletedAt = nil
        XCTAssertEqual(book.due(at: now).count, 2)
        try book.grade(removed.id, .good, at: now)
        XCTAssertEqual(book.decks[0].progress, 1)
        XCTAssertEqual(book.due(at: now).count, 1)
        book.prune(at: now.addingTimeInterval(day), calendar: utc)
        XCTAssertEqual(book.active.count, 2)
    }

    func testStaleSessionCannotGradeTwice() throws {
        let card = Card(front: "A", back: "1")
        var book = Book(decks: [deck([card])])
        try book.grade(card.id, .hard, at: now, expected: card.schedule)
        let saved = book.decks[0].cards[0].schedule
        XCTAssertThrowsError(try book.grade(card.id, .good, at: now, expected: card.schedule))
        XCTAssertEqual(book.reviews.count, 1)
        XCTAssertEqual(book.decks[0].cards[0].schedule, saved)
    }

    func testWidgetFlipRequiresAccessAndMatchesVisibleSideAndCard() throws {
        let first = Card(front: "A", back: "1")
        var second = Card(front: "B", back: "2")
        second.schedule.due = now
        var book = Book(decks: [deck([second, first])])
        let entry = WidgetReview(book: book, now: now)
        XCTAssertEqual(entry.count, 2)
        XCTAssertEqual(entry.card?.id, first.id)
        XCTAssertFalse(entry.showingBack)
        XCTAssertThrowsError(try WidgetReview.apply(.flip, to: first.id, wasBack: false, in: &book, now: now, premium: false))
        XCTAssertThrowsError(try WidgetReview.apply(.good, to: second.id, wasBack: false, in: &book, now: now, premium: true))
        try WidgetReview.apply(.flip, to: first.id, wasBack: false, in: &book, now: now, premium: true)
        XCTAssertTrue(WidgetReview(book: book, now: now).showingBack)
        XCTAssertThrowsError(try WidgetReview.apply(.flip, to: first.id, wasBack: false, in: &book, now: now, premium: true))
        XCTAssertThrowsError(try WidgetReview.apply(.again, to: first.id, wasBack: false, in: &book, now: now, premium: true))
        XCTAssertTrue(book.reviews.isEmpty)
        try WidgetReview.apply(.good, to: first.id, wasBack: true, in: &book, now: now, premium: true)
        XCTAssertNil(book.flipped)
        XCTAssertEqual(WidgetReview(book: book, now: now).card?.id, second.id)
        XCTAssertThrowsError(try WidgetReview.apply(.good, to: first.id, wasBack: true, in: &book, now: now, premium: true))
        XCTAssertEqual(book.reviews.map(\.grade), [.good])
    }

    func testWidgetForgottenCardReturnsAfterTenMinutes() throws {
        let card = Card(front: "A", back: "1")
        var book = Book(decks: [deck([card])])
        try WidgetReview.apply(.again, to: card.id, wasBack: false, in: &book, now: now, premium: true)
        let hidden = WidgetReview(book: book, now: now)
        XCTAssertNil(hidden.card)
        XCTAssertEqual(hidden.next, now.addingTimeInterval(600))
        XCTAssertEqual(hidden.streak, 1)
        XCTAssertEqual(WidgetReview(book: book, now: now.addingTimeInterval(599)).count, 0)
        XCTAssertEqual(WidgetReview(book: book, now: now.addingTimeInterval(600)).card?.id, card.id)
        XCTAssertThrowsError(try WidgetReview.apply(.good, to: card.id, wasBack: false, in: &book,
                                                     now: now.addingTimeInterval(600), premium: true,
                                                     expectedDue: card.schedule.due))
        XCTAssertEqual(book.reviews.count, 1)
    }

    func testDemoArgumentAndRepeatableFixture() {
        XCTAssertNil(Demo.fromArguments(["SnapCards"]))
        XCTAssertNil(Demo.fromArguments(["SnapCards", "-demo"]))
        XCTAssertNil(Demo.fromArguments(["SnapCards", "-demo", "missing"]))
        let names = ["home", "scan", "front", "back", "library", "stats", "print", "paywall"]
        XCTAssertEqual(Set(Demo.allCases.map(\.rawValue)), Set(names))
        for name in names {
            XCTAssertEqual(Demo.fromArguments(["SnapCards", "-demo", name])?.rawValue, name)
        }
        let first = Demo.sample()
        let next = Demo.sample()
        let home = Demo.sample(forHome: true)
        XCTAssertEqual(home.active.count, 4)
        XCTAssertEqual(home.due(at: Demo.now).count, 18)
        XCTAssertEqual(first.active.count, 5)
        XCTAssertEqual(first.due(at: Demo.now).count, 18)
        XCTAssertEqual(first.active.map(\.name), next.active.map(\.name))
        XCTAssertEqual(first.active.flatMap(\.cards).map(\.front), next.active.flatMap(\.cards).map(\.front))
        XCTAssertEqual(History(first.reviews, now: Demo.now).streak, 16)
        XCTAssertEqual(first.usage, Usage())
    }

    func testBundledLessonsAreCompleteAndLocalized() throws {
        let all = Lesson.all
        let ids = ["flags", "elements", "hiragana", "katakana", "times", "verbs",
                   "japanese", "seasons", "zodiac", "morse", "nato", "roman"]
        XCTAssertEqual(all.count, ids.count)
        XCTAssertEqual(Set(all.map(\.id)), Set(ids))
        XCTAssertGreaterThanOrEqual(all.reduce(0) { $0 + $1.cards.count }, 600)
        for lesson in all {
            guard lesson.name.count == 3, !lesson.cards.isEmpty,
                  lesson.cards.allSatisfy({ $0.front.count == 3 && $0.back.count == 3 }) else {
                XCTFail(lesson.id)
                continue
            }
            XCTAssertTrue((0...5).contains(lesson.color))
            XCTAssertFalse(lesson.emoji.isEmpty)
            for language in 0..<3 {
                let deck = lesson.deck(language: language)
                XCTAssertEqual(deck.source, .builtIn)
                XCTAssertEqual(deck.libraryID, lesson.id)
                XCTAssertEqual(deck.name, lesson.name[language])
                XCTAssertEqual(Set(deck.cards.map(\.front)).count, lesson.cards.count)
                XCTAssertTrue(deck.cards.allSatisfy { !$0.front.isEmpty && !$0.back.isEmpty })
            }
        }
        let elements = try XCTUnwrap(all.first { $0.id == "elements" })
        XCTAssertEqual(elements.cards.count, 118)
        XCTAssertEqual(elements.cards.first?.front.first, "H")
        XCTAssertEqual(elements.cards.last?.front.first, "Og")
        let flags = try XCTUnwrap(all.first { $0.id == "flags" })
        XCTAssertGreaterThanOrEqual(flags.cards.count, 100)
        XCTAssertTrue(flags.cards.allSatisfy { pair in
            pair.back.allSatisfy { $0.split(separator: "\n").count == 3 }
        })
        let verbs = try XCTUnwrap(all.first { $0.id == "verbs" })
        XCTAssertGreaterThanOrEqual(verbs.cards.count, 100)
    }
}
