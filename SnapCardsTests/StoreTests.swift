import XCTest
@testable import SnapCards

final class StoreTests: XCTestCase {
    @MainActor
    func testQuotasAreChargedOnSuccessOnly() async throws {
        let store = StudyStore(demo: .home)
        store.commit { $0 = Book() }
        func pair() -> Card { Card(front: "a", back: "b") }
        for i in 1...3 {
            XCTAssertTrue(store.save(cards: [pair()], to: nil, name: "\(i)", emoji: "📙", color: 1, scanned: false))
        }
        XCTAssertFalse(store.canCreate)
        XCTAssertFalse(store.save(cards: [pair()], to: nil, name: "4", emoji: "📕", color: 0, scanned: true))
        XCTAssertTrue(store.paywall)
        XCTAssertTrue(store.canScan)
        store.paywall = false
        let id = try XCTUnwrap(store.decks.first?.id)
        XCTAssertTrue(store.save(cards: [pair()], to: id, name: "", emoji: "", color: 0, scanned: true))
        XCTAssertFalse(store.canScan)
        XCTAssertFalse(store.save(cards: [pair()], to: id, name: "", emoji: "", color: 0, scanned: true))
        XCTAssertEqual(store.decks.first?.cards.count, 2)
        let deck = try XCTUnwrap(store.decks.first)
        _ = try Transfer.encode(.deck(deck))
        _ = try Transfer.encode(.csv(deck))
        _ = try Transfer.encode(.backup(store.book))
        XCTAssertTrue(store.canPrint)
        XCTAssertTrue(store.usePrint())
        XCTAssertFalse(store.usePrint())
        store.premium = true
        XCTAssertTrue(store.canCreate && store.canPrint && store.canScan)
        XCTAssertTrue(store.save(cards: [pair()], to: nil, name: "4", emoji: "📕", color: 0, scanned: true))
    }

    @MainActor
    func testImportedAndBuiltInDecksStayFreeAtLimit() async throws {
        let store = StudyStore(demo: .home)
        store.commit { $0 = Book() }
        for i in 0..<3 {
            store.add(Deck(name: "\(i)", emoji: "📕", color: i, cards: [Card(front: "A", back: "B")]))
        }
        let example = try XCTUnwrap(Lesson.all.first).deck()
        store.add(example)
        store.add(example)
        let (name, data) = try Transfer.encode(.deck(example))
        guard case .deck(let shared) = try Transfer.decode(data, extension: "snapdeck", name: name) else {
            return XCTFail("Invalid shared deck")
        }
        store.add(shared)
        XCTAssertEqual(store.decks.count, 5)
        XCTAssertEqual(store.book.customCount, 3)
        XCTAssertFalse(store.paywall)
        XCTAssertTrue(store.canPrint && store.canScan)
    }

    @MainActor
    func testEditKeepsScheduleAndRestoringDoesNotResetQuota() async throws {
        let store = StudyStore(demo: .home)
        store.commit { $0 = Book() }
        var card = Card(front: "A", back: "first")
        let deck = Deck(name: "Letters", emoji: "📗", color: 2, cards: [card])
        store.add(deck)
        XCTAssertTrue(store.grade(card, .easy))
        card.back = "1"
        XCTAssertTrue(store.save(cards: [card], to: deck.id, name: "", emoji: "", color: 0,
                                 scanned: false, editing: deck.cards[0]))
        let revised = try XCTUnwrap(store.decks.first?.cards.first)
        XCTAssertEqual(revised.back, "1")
        XCTAssertEqual(revised.schedule.interval, 4)
        store.mark(deck.id, card: card.id, deleted: true)
        XCTAssertTrue(store.decks.first?.cards.isEmpty == true)
        store.mark(deck.id, card: card.id, deleted: false)
        XCTAssertEqual(store.decks.first?.cards.first?.id, card.id)
        let snapshot = store.book
        XCTAssertTrue(store.usePrint())
        store.mark(deck.id, deleted: true)
        XCTAssertTrue(store.decks.isEmpty)
        store.restore(snapshot)
        XCTAssertEqual(store.decks.first?.id, deck.id)
        XCTAssertFalse(store.canPrint)
        XCTAssertEqual(store.book.reviews.count, 1)
    }
}
