import Foundation

extension Deck {
    func speakingCards(retryOnly: Bool) -> [Card] {
        guard deletedAt == nil else { return [] }
        return cards.filter { card in
            card.deletedAt == nil && (!retryOnly || speakingRetryIDs?.contains(card.id) == true) &&
                !card.front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !card.back.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

extension Book {
    mutating func recordSpeaking(_ card: Card, in deckID: UUID, needsRetry: Bool) throws {
        guard let i = decks.firstIndex(where: { $0.id == deckID && $0.deletedAt == nil }),
              let live = decks[i].cards.first(where: { $0.id == card.id && $0.deletedAt == nil }),
              live.front == card.front, live.back == card.back else { throw Archive.Failure.changed }
        var ids = decks[i].speakingRetryIDs ?? []
        if needsRetry { ids.insert(card.id) } else { ids.remove(card.id) }
        decks[i].speakingRetryIDs = ids.isEmpty ? nil : ids
    }
}

struct SpeakingRound {
    private let cards: [Card]
    let retryOnly: Bool
    private(set) var index = 0
    private(set) var revealed = false
    private(set) var mastered = 0

    init(deck: Deck, retryOnly: Bool) {
        self.retryOnly = retryOnly
        cards = deck.speakingCards(retryOnly: retryOnly)
    }

    var count: Int { cards.count }
    var current: Card? { cards.indices.contains(index) ? cards[index] : nil }

    mutating func reveal(_ id: UUID) {
        guard current?.id == id else { return }
        revealed = true
    }

    mutating func answer(_ id: UUID, needsRetry: Bool, save: (Card, Bool) -> Bool) {
        guard revealed, let card = current, card.id == id, save(card, needsRetry) else { return }
        if !needsRetry { mastered += 1 }
        revealed = false
        index += 1
    }
}
