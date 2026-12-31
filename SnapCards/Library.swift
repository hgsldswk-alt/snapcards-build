import Foundation

struct Lesson: Decodable, Identifiable {
    struct Pair: Decodable {
        let front: [String]
        let back: [String]
    }
    let id: String
    let name: [String]
    let emoji: String
    let color: Int
    let cards: [Pair]

    static let all: [Lesson] = {
        guard let url = Bundle.main.url(forResource: "Library", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Lesson].self, from: data)) ?? []
    }()

    static var language: Int {
        let language = Bundle.main.preferredLocalizations.first ?? "zh-Hans"
        if language.hasPrefix("ja") { return 2 }
        return language.hasPrefix("en") ? 1 : 0
    }

    func deck(language: Int = Lesson.language) -> Deck {
        Deck(name: name[language], emoji: emoji, color: color, cards: cards.map {
            Card(front: $0.front[language], back: $0.back[language])
        }, source: .builtIn, libraryID: id)
    }

    static func localize(_ book: inout Book) {
        for i in book.decks.indices where book.decks[i].source == .builtIn {
            guard let lesson = all.first(where: { $0.id == book.decks[i].libraryID }),
                  lesson.cards.count == book.decks[i].cards.count else { continue }
            book.decks[i].name = lesson.name[language]
            for j in lesson.cards.indices {
                book.decks[i].cards[j].front = lesson.cards[j].front[language]
                book.decks[i].cards[j].back = lesson.cards[j].back[language]
            }
        }
    }
}
