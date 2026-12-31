import XCTest
@testable import SnapCards

final class AuditRegressionTests: XCTestCase {
    private func box(_ n: Int) throws -> PhotoMask {
        let x = CGFloat(n) * 10
        return try XCTUnwrap(PhotoMask(from: CGPoint(x: x, y: 0), to: CGPoint(x: x + 8, y: 8),
                                       in: CGSize(width: 320, height: 100)))
    }

    func testConcealPreservesEditsButUndoCannotRevealOldAnswers() throws {
        let a = try box(0), b = try box(1)
        var session = MaskSession([a])
        var saved = [a]
        func persist(_ next: [PhotoMask], _ old: [PhotoMask]) {
            XCTAssertEqual(old, saved)
            saved = next
        }
        for action in [MaskSession.Action.toggle(a.id), .add(b), .toggle(b.id), .remove(a.id), .hideAll] {
            try session.perform(action, save: persist)
        }
        session.conceal()
        session.conceal()
        XCTAssertEqual(saved, [b])
        XCTAssertTrue(session.open.isEmpty)
        for expected in [[a, b], [a]] {
            try session.perform(.undo, save: persist)
            XCTAssertEqual(saved, expected)
            XCTAssertTrue(session.open.isEmpty)
        }
        XCTAssertFalse(session.canUndo)
    }

    func testConcurrentMaskWritersHaveExactlyOneWinner() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), boxes = try (0..<16).map { try box($0) }
        let winners = try await withThrowingTaskGroup(of: Int?.self, returning: [Int].self) { group in
            for (index, region) in boxes.enumerated() {
                group.addTask {
                    do {
                        try PhotoMaskVault(root: root).save([region], replacing: [], for: id)
                        return index
                    } catch let error as CocoaError where error.code == .fileWriteFileExists { return nil }
                }
            }
            var result: [Int] = []
            for try await winner in group { if let winner { result.append(winner) } }
            return result
        }
        XCTAssertEqual(winners.count, 1)
        let index = try XCTUnwrap(winners.first)
        XCTAssertEqual(try PhotoMaskVault(root: root).read(id), [boxes[index]])
    }

    @MainActor
    func testStalePhotoEditRejectsWholeSaveIncludingReverseCard() async throws {
        let store = StudyStore(demo: .home)
        var old = Card(front: "White Dew", back: "白露")
        old.photoID = UUID()
        let deck = Deck(name: "Seasons", emoji: "A", color: 0, cards: [old])
        store.commit { $0 = Book(decks: [deck]) }
        var replacement = old
        replacement.photoID = UUID()
        XCTAssertTrue(store.save(cards: [replacement], to: deck.id, name: "", emoji: "", color: 0,
                                 scanned: false, editing: old))
        var stale = old
        stale.back = "Other"
        let reverse = Card(front: stale.back, back: stale.front)
        XCTAssertFalse(store.save(cards: [stale, reverse], to: deck.id, name: "", emoji: "", color: 0,
                                  scanned: false, editing: old))
        let saved = try XCTUnwrap(store.decks.first)
        XCTAssertEqual(saved.cards.count, 1)
        XCTAssertEqual(saved.cards.first?.photoID, replacement.photoID)
        XCTAssertEqual(saved.cards.first?.back, old.back)
        XCTAssertNotNil(store.message)
    }

    @MainActor
    func testPrunedCardCannotBeResurrectedByOldEditor() async {
        let store = StudyStore(demo: .home)
        let old = Card(front: "Cold Dew", back: "寒露")
        let deck = Deck(name: "Seasons", emoji: "A", color: 0, cards: [])
        store.commit { $0 = Book(decks: [deck]) }
        XCTAssertFalse(store.save(cards: [old], to: deck.id, name: "", emoji: "", color: 0,
                                  scanned: false, editing: old))
        XCTAssertTrue(store.decks.first?.cards.isEmpty == true)
    }

    @MainActor
    func testGradeOfReplacedPromptOrPhotoCannotAffectNewCardWithSameSchedule() async throws {
        let store = StudyStore(demo: .home)
        let original = Card(front: "Cold Dew", back: "寒露", image: Data([1]))
        var byPhoto = original, byText = original, byAnswer = original
        byPhoto.image = Data([2])
        byText.front = "White Dew"
        byAnswer.back = "白露"
        for live in [byPhoto, byText, byAnswer] {
            let deck = Deck(name: "Seasons", emoji: "A", color: 0, cards: [live])
            store.commit { $0 = Book(decks: [deck]) }
            store.sheet = .study([original], deck.name)
            XCTAssertFalse(store.grade(original, .good))
            XCTAssertNil(store.sheet)
            XCTAssertTrue(store.book.reviews.isEmpty)
            let current = try XCTUnwrap(store.decks.first?.cards.first)
            XCTAssertTrue(current.matchesContent(of: live))
            XCTAssertEqual(current.schedule, original.schedule)
            XCTAssertTrue(store.grade(current, .again))
            XCTAssertEqual(store.book.reviews.count, 1)
            XCTAssertEqual(store.decks.first?.cards.first?.schedule.due, store.clock.addingTimeInterval(600))
        }
    }
}
