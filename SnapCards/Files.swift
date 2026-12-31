import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension UTType {
    static let snapdeck = UTType(exportedAs: "com.hgsldswk.snapcards.deck", conformingTo: .json)
    static let snapbackup = UTType(exportedAs: "com.hgsldswk.snapcards.backup", conformingTo: .json)
}

enum CSV {
    static func encode(_ cards: [Card]) -> String {
        func quote(_ value: String) -> String {
            "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let rows = cards.map { quote($0.front) + "," + quote($0.back) }
        return "\u{feff}front,back\r\n" + rows.joined(separator: "\r\n") + "\r\n"
    }

    static func decode(_ input: String) throws -> [Card] {
        var text = input.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.first == "\u{feff}" { text.removeFirst() }
        var iterator = (text + "\n").makeIterator()
        var field = "", fields: [String] = [], cards: [Card] = []
        var quoted = false, closed = false, first = true
        while let char = iterator.next() {
            if quoted {
                if char == "\"" { quoted = false; closed = true }
                else { field.append(char) }
            } else if char == "," || char == "\n" {
                fields.append(field)
                field = ""
                closed = false
                if char == "\n" {
                    defer { fields.removeAll(keepingCapacity: true) }
                    if fields.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { continue }
                    guard fields.count == 2 else { throw Archive.Failure.invalid }
                    let header = fields.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
                    if first && [["front", "back"], ["正面", "背面"], ["表", "裏"]].contains(header) {
                        first = false
                        continue
                    }
                    first = false
                    guard fields.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                        throw Archive.Failure.invalid
                    }
                    cards.append(Card(front: fields[0], back: fields[1]))
                }
            } else if char == "\"" && (field.isEmpty || closed) {
                if closed { field.append("\"") }
                quoted = true
                closed = false
            } else {
                guard !closed && char != "\"" else { throw Archive.Failure.invalid }
                field.append(char)
            }
        }
        guard !quoted, !cards.isEmpty else { throw Archive.Failure.invalid }
        return cards
    }
}

extension Deck {
    var hasSharePhotos: Bool {
        cards.contains { $0.deletedAt == nil && ($0.photoID != nil || $0.payload != nil) }
    }
}

enum Transfer {
    struct Package: Codable {
        var format = "SnapCards.deck.1"
        var deck: Deck
    }
    enum Incoming { case deck(Deck), backup(Book) }
    enum Item { case csv(Deck), textDeck(Deck), deck(Deck), backup(Book) }

    static func portable(_ deck: Deck) throws -> Deck {
        var copy = deck
        for i in copy.cards.indices where copy.cards[i].photoID != nil {
            guard let bytes = copy.cards[i].image else { throw Archive.Failure.storage }
            copy.cards[i].image = bytes
        }
        return copy
    }

    static func encode(_ item: Item) throws -> (String, Data) {
        switch item {
        case .csv(let deck):
            return ("SnapCards.csv", Data(CSV.encode(deck.visibleCards).utf8))
        case .textDeck(let deck):
            return try deckFile(deck, includePhotos: false)
        case .deck(let deck):
            return try deckFile(deck, includePhotos: true)
        case .backup(var book):
            book.decks = try book.decks.map(portable)
            book.flipped = nil
            book.restoreID = nil
            return ("SnapCards.snapbackup", try JSONEncoder().encode(book))
        }
    }

    private static func deckFile(_ deck: Deck, includePhotos: Bool) throws -> (String, Data) {
        let cards = try deck.visibleCards.map { card -> Card in
            guard includePhotos else { return Card(front: card.front, back: card.back) }
            let image = card.image
            if card.photoID != nil && image == nil { throw Archive.Failure.invalid }
            return Card(front: card.front, back: card.back, image: image)
        }
        guard !cards.isEmpty else { throw Archive.Failure.invalid }
        let clean = Deck(name: deck.name, emoji: deck.emoji, color: deck.color, cards: cards, source: .shared)
        return ("SnapCards.snapdeck", try JSONEncoder().encode(Package(deck: clean)))
    }

    static func write(_ item: Item) throws -> URL {
        let (name, data) = try encode(item)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    static func read(_ url: URL) throws -> Incoming {
        guard url.isFileURL else { throw Archive.Failure.invalid }
        let scope = url.startAccessingSecurityScopedResource()
        defer { if scope { url.stopAccessingSecurityScopedResource() } }
        var result: Result<Incoming, Error>?
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &error) { file in
            result = Result {
                let data = try Data(contentsOf: file, options: .mappedIfSafe)
                return try decode(data, extension: url.pathExtension, name: url.deletingPathExtension().lastPathComponent)
            }
        }
        if let error { throw error }
        guard let result else { throw Archive.Failure.invalid }
        return try result.get()
    }

    static func decode(_ data: Data, extension ext: String, name: String) throws -> Incoming {
        switch ext.lowercased() {
        case "csv":
            guard let text = String(data: data, encoding: .utf8) else { throw Archive.Failure.invalid }
            return .deck(Deck(name: name, emoji: "📝", color: 2, cards: try CSV.decode(text)))
        case "snapdeck":
            let pack = try JSONDecoder().decode(Package.self, from: data)
            guard pack.format == "SnapCards.deck.1", !pack.deck.cards.isEmpty else { throw Archive.Failure.invalid }
            try validate(Book(decks: [pack.deck]))
            let cards = pack.deck.cards.map { Card(front: $0.front, back: $0.back, image: $0.payload) }
            return .deck(Deck(name: pack.deck.name, emoji: pack.deck.emoji, color: pack.deck.color, cards: cards, source: .shared))
        case "snapbackup":
            let book = try JSONDecoder().decode(Book.self, from: data)
            try validate(book)
            return .backup(book)
        default: throw Archive.Failure.invalid
        }
    }

    static func validate(_ book: Book) throws {
        var ids = Set<UUID>()
        guard book.version == 1 else { throw Archive.Failure.invalid }
        for deck in book.decks {
            guard ids.insert(deck.id).inserted, (0..<6).contains(deck.color),
                  !deck.name.isEmpty, !deck.emoji.isEmpty else { throw Archive.Failure.invalid }
            for card in deck.cards {
                guard ids.insert(card.id).inserted, card.photoID == nil,
                      !card.front.isEmpty, !card.back.isEmpty,
                      (1.3...3.5).contains(card.schedule.ease),
                      (0...36500).contains(card.schedule.interval),
                      (0...10000000).contains(card.schedule.repetitions)
                else { throw Archive.Failure.invalid }
                if let bytes = card.payload, CardPhoto.read(bytes, maxSize: 32) == nil { throw Archive.Failure.invalid }
            }
        }
    }
}

struct ShareFile: Identifiable {
    var id: URL { url }
    let url: URL
}

struct FileShareSheet: UIViewControllerRepresentable {
    let file: ShareFile
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: file.url) }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension StudyStore {
    func receive(_ url: URL) async {
        do {
            let incoming = try await Task.detached { try Transfer.read(url) }.value
            switch incoming {
            case .deck(let deck):
                let count = decks.count
                add(deck)
                if decks.count > count { message = L("已导入卡组") + " · " + deck.name }
            case .backup(let book): pendingRestore = book
            }
        } catch { message = L("文件无效。CSV 请用 UTF-8 编码，每行正反两列。") }
    }
}
