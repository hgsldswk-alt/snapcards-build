import Foundation

func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }

enum Grade: Int, CaseIterable, Codable {
    case again, hard, good, easy
    var recalled: Bool { self == .good || self == .easy }
}

struct Schedule: Codable, Equatable {
    var repetitions = 0
    var interval = 0
    var ease = 2.5
    var due = Date.distantPast
    var hasReview: Bool? = false

    func isPractice(at start: Date) -> Bool {
        return due > start && hasReview != false
    }

    func next(_ grade: Grade, at now: Date, calendar: Calendar = .current) -> Schedule {
        var result = self
        result.hasReview = true
        switch grade {
        case .again:
            result.ease = max(1.3, ease - 0.2)
            result.repetitions = 0
            result.interval = 0
            result.due = now.addingTimeInterval(600)
            return result
        case .hard:
            result.ease = max(1.3, ease - 0.15)
            result.interval = max(1, Int((Double(interval) * 1.2).rounded()))
        case .good:
            result.interval = repetitions == 0 ? 1 : repetitions == 1 ? max(6, interval + 1)
                : max(interval + 1, Int((Double(interval) * ease).rounded()))
        case .easy:
            result.ease = min(3.5, ease + 0.15)
            result.interval = repetitions == 0 ? 4 : max(8, Int((Double(interval) * result.ease * 1.3).rounded()))
        }
        result.interval = min(36500, result.interval)
        result.repetitions += 1
        result.due = calendar.date(byAdding: .day, value: result.interval, to: calendar.startOfDay(for: now)) ?? now
        return result
    }
}

struct Card: Identifiable, Codable {
    var id = UUID()
    var front: String
    var back: String
    var schedule = Schedule()
    var deletedAt: Date?
    var photoID: UUID?
    var payload: Data?
    var image: Data? {
        get {
            if let payload { return payload }
            guard let photoID, let url = Archive().photoURL(photoID) else { return nil }
            return try? Data(contentsOf: url)
        }
        set { photoID = nil; payload = newValue }
    }

    init(front: String, back: String, image: Data? = nil) {
        self.front = front
        self.back = back
        payload = image
    }
}

enum DeckSource: String, Codable { case custom, builtIn, shared }

struct Deck: Identifiable, Codable {
    var id = UUID()
    var name: String
    var emoji: String
    var color: Int
    var cards: [Card]
    var source: DeckSource = .custom
    var libraryID: String?
    var deletedAt: Date?
    var speakingRetryIDs: Set<UUID>?

    var visibleCards: [Card] { cards.filter { $0.deletedAt == nil } }
    func due(at date: Date) -> [Card] { cards.filter { $0.deletedAt == nil && $0.schedule.due <= date } }
    var progress: Double {
        let visible = visibleCards
        guard !visible.isEmpty else { return 0 }
        return Double(visible.filter { $0.schedule.interval > 0 }.count) / Double(visible.count)
    }
}

struct Usage: Codable, Equatable {
    var scanned = false
    var printed = false
    func canCreate(_ count: Int, pro: Bool) -> Bool { pro || count < 3 }
    func canScan(pro: Bool) -> Bool { pro || !scanned }
    func canPrint(pro: Bool) -> Bool { pro || !printed }
    mutating func preserve(_ other: Usage) {
        scanned = scanned || other.scanned
        printed = printed || other.printed
    }
}

struct Review: Codable {
    let date: Date
    let grade: Grade
}

struct History {
    let counts: [Date: Int]
    let rate: Int
    let streak: Int

    init(_ reviews: [Review], now: Date, calendar: Calendar = .current) {
        var days: [Date: Int] = [:]
        var success = 0
        for review in reviews {
            days[calendar.startOfDay(for: review.date), default: 0] += 1
            if review.grade.recalled { success += 1 }
        }
        counts = days
        rate = Int((100 * Double(success) / Double(max(1, reviews.count))).rounded())
        var day = calendar.startOfDay(for: now)
        if days[day] == nil { day = calendar.date(byAdding: .day, value: -1, to: day) ?? day }
        var run = 0
        while days[day] != nil, let previous = calendar.date(byAdding: .day, value: -1, to: day), previous < day {
            run += 1
            day = previous
        }
        streak = run
    }
}

struct Book: Codable {
    var version = 1
    var decks: [Deck] = []
    var reviews: [Review] = []
    var usage = Usage()
    var flipped: UUID?
    var restoreID: UUID?
    var active: [Deck] {
        decks.compactMap { deck in
            guard deck.deletedAt == nil else { return nil }
            var copy = deck
            copy.cards = deck.visibleCards
            return copy
        }
    }
    var customCount: Int { decks.filter { $0.source == .custom && $0.deletedAt == nil }.count }

    func due(at date: Date) -> [Card] {
        decks.filter { $0.deletedAt == nil }.flatMap { $0.due(at: date) }
            .sorted { $0.schedule.due < $1.schedule.due }
    }

    mutating func grade(_ id: UUID, _ grade: Grade, at date: Date,
                        expected: Schedule? = nil, roundStart: Date? = nil) throws {
        for i in decks.indices where decks[i].deletedAt == nil {
            guard let j = decks[i].cards.firstIndex(where: { $0.id == id && $0.deletedAt == nil }) else { continue }
            let previous = decks[i].cards[j].schedule
            guard expected == nil || previous == expected else { throw Archive.Failure.changed }
            let opened = roundStart ?? date
            guard !previous.isPractice(at: opened) else { return }
            let reviewedAt = max(opened, date)
            decks[i].cards[j].schedule = previous.next(grade, at: reviewedAt)
            reviews.append(Review(date: reviewedAt, grade: grade))
            if flipped == id { flipped = nil }
            return
        }
        throw Archive.Failure.changed
    }

    mutating func prune(at now: Date, calendar: Calendar = .current) {
        guard let cutoff = calendar.date(byAdding: .day, value: -30, to: now) else { return }
        decks.removeAll { ($0.deletedAt ?? .distantFuture) <= cutoff }
        for i in decks.indices {
            decks[i].cards.removeAll { ($0.deletedAt ?? .distantFuture) <= cutoff }
            if var ids = decks[i].speakingRetryIDs {
                ids.formIntersection(decks[i].cards.map(\.id))
                decks[i].speakingRetryIDs = ids.isEmpty ? nil : ids
            }
        }
    }
}
