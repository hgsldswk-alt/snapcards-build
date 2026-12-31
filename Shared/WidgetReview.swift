import Foundation

struct WidgetReview {
    static let kind = "SnapCards.Review"
    let count: Int
    let streak: Int
    let card: Card?
    let showingBack: Bool
    let next: Date?
    let restoreID: UUID?

    init(book: Book, now: Date) {
        restoreID = book.restoreID
        let due = book.due(at: now)
        count = due.count
        streak = History(book.reviews, now: now).streak
        card = due.first
        showingBack = book.flipped != nil && book.flipped == due.first?.id
        next = book.active.flatMap(\.cards).map(\.schedule.due).filter { $0 > now }.min()
    }

    enum Action: Int { case flip, again, good }
    static func apply(_ action: Action, to id: UUID, wasBack: Bool, in book: inout Book,
                      now: Date, premium: Bool, expectedDue: Date? = nil) throws {
        guard premium, let first = book.due(at: now).first, first.id == id,
              expectedDue == nil || first.schedule.due == expectedDue,
              (book.flipped == id) == wasBack else {
            throw Archive.Failure.changed
        }
        switch action {
        case .flip: book.flipped = wasBack ? nil : id
        case .again, .good: try book.grade(id, action == .again ? .again : .good, at: now)
        }
    }
}
