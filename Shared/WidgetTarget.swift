import Foundation

struct WidgetTarget: Equatable {
    let cardID: UUID
    let restoreID: UUID?

    init(cardID: UUID, restoreID: UUID?) {
        self.cardID = cardID
        self.restoreID = restoreID
    }

    var encoded: String {
        guard let restoreID else { return cardID.uuidString }
        return cardID.uuidString + ":" + restoreID.uuidString
    }

    init?(encoded: String) {
        let parts = encoded.split(separator: ":", omittingEmptySubsequences: false)
        guard let first = parts.first, let card = UUID(uuidString: String(first)) else { return nil }
        if parts.count == 1 {
            self.init(cardID: card, restoreID: nil)
        } else {
            guard parts.count == 2, let stamp = UUID(uuidString: String(parts[1])) else { return nil }
            self.init(cardID: card, restoreID: stamp)
        }
    }

    func apply(_ action: WidgetReview.Action, wasBack: Bool, in book: inout Book,
               now: Date, premium: Bool, expectedDue: Date) throws {
        guard restoreID == book.restoreID else { throw Archive.Failure.changed }
        try WidgetReview.apply(action, to: cardID, wasBack: wasBack, in: &book,
                               now: now, premium: premium, expectedDue: expectedDue)
    }
}
