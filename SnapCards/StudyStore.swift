import SwiftUI
import StoreKit
import WidgetKit
#if DEBUG
import UIKit
#endif

extension Card {
    func matchesContent(of other: Card) -> Bool {
        id == other.id && front == other.front && back == other.back &&
            photoID == other.photoID && payload == other.payload
    }
}

enum Presentation: Identifiable {
    case study([Card], String), scan, editor(UUID?, Card?), paper(Deck)
    case speaking(Deck, retryOnly: Bool)
    var id: String {
        switch self {
        case .study: return "study"
        case .speaking: return "speaking"
        case .scan: return "scan"
        case .editor: return "editor"
        case .paper: return "paper"
        }
    }
}

@MainActor
final class StudyStore: ObservableObject {
    let demo: Demo?
    let archive = Archive()
    @Published private(set) var book = Book()
    @Published var clock: Date
    @Published var sheet: Presentation?
    @Published var paywall = false
    @Published var message: String?
    @Published var pendingRestore: Book?
    @Published var premium = false
    @Published var product: Product?
    @Published var buying = false
    @Published var purchaseNote: String?
    @Published var theme: Int {
        didSet { if !isDemo { UserDefaults.standard.set(theme, forKey: "theme") } }
    }
    @Published var cardSize: Double {
        didSet { if !isDemo { UserDefaults.standard.set(cardSize, forKey: "size") } }
    }
    private var started = false
    private var openedFile = false

    var isDemo: Bool { demo != nil }
    var decks: [Deck] { book.active }
    var due: [Card] { book.due(at: clock) }
    var canCreate: Bool { book.usage.canCreate(book.customCount, pro: premium) }
    var canScan: Bool { book.usage.canScan(pro: premium) }
    var canPrint: Bool { book.usage.canPrint(pro: premium) }

    init(demo: Demo? = Demo.fromArguments()) {
        self.demo = demo
        clock = demo == nil ? Date() : Demo.now
        theme = demo == nil ? UserDefaults.standard.integer(forKey: "theme") : 0
        let size = UserDefaults.standard.double(forKey: "size")
        cardSize = demo == nil && (22...52).contains(size) ? size : 32
        if let demo {
            book = Demo.sample(forHome: demo == .home)
            #if DEBUG
            if demo == .home, ProcessInfo.processInfo.arguments.contains("-mask-fixture"),
               let data = UIImage(named: ArtAsset.scanBook.rawValue)?.pngData() {
                book.decks[0].cards[0].image = data
            }
            #endif
        } else {
            premium = Archive.unlocked
            reload()
        }
    }

    func reload() {
        guard !isDemo else { return }
        clock = Date()
        do {
            book = try archive.update(maintenance: true) { Lesson.localize(&$0) }
        } catch {
            if let saved = try? archive.load() { book = saved }
            message = L("无法读取或备份，请检查存储空间或从设置恢复。")
        }
    }

    #if DEBUG
    func replaceDemoPhotoIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard demo == .home, args.contains("-mask-fixture"), args.contains("-mask-swap"),
              let data = UIImage(named: ArtAsset.cardFan.rawValue)?.pngData(),
              !book.decks.isEmpty, !book.decks[0].cards.isEmpty else { return }
        book.decks[0].cards[0].image = data
    }
    #endif

    func start() async {
        guard !isDemo, !started else { return }
        started = true
        await Task.yield()
        if !openedFile && !UserDefaults.standard.bool(forKey: "welcomed") && !premium && message == nil && sheet == nil {
            UserDefaults.standard.set(true, forKey: "welcomed")
            showPaywall()
        }
        await refreshPurchases()
    }

    func showPaywall() { purchaseNote = nil; paywall = true }

    func openDocument(_ url: URL) async {
        guard !isDemo else { return }
        openedFile = true
        if paywall {
            paywall = false
            try? await Task.sleep(for: .milliseconds(400))
        }
        await receive(url)
    }

    @discardableResult
    func commit(restoring: Bool = false, _ edit: (inout Book) throws -> Void) -> Bool {
        do {
            if isDemo {
                var draft = book
                try edit(&draft)
                book = draft
            } else {
                book = try archive.update(restoring: restoring, edit)
                clock = Date()
                WidgetCenter.shared.reloadTimelines(ofKind: WidgetReview.kind)
            }
            return true
        } catch Archive.Failure.limit { showPaywall() }
        catch Archive.Failure.changed {
            reload()
            if case .some(.study(_, _)) = sheet { sheet = nil }
            if case .some(.speaking(_, _)) = sheet { sheet = nil }
            message = L("卡片已更新，请重新打开。")
        } catch { message = L("未能保存，请检查存储空间。") }
        return false
    }

    func save(cards: [Card], to id: UUID?, name: String, emoji: String, color: Int, scanned: Bool,
              editing original: Card? = nil) -> Bool {
        guard !cards.isEmpty else { return false }
        return commit { book in
            if scanned && !book.usage.canScan(pro: premium) { throw Archive.Failure.limit }
            if let original {
                guard id != nil, cards.first?.id == original.id else { throw Archive.Failure.changed }
            }
            if let id {
                guard let index = book.decks.firstIndex(where: { $0.id == id && $0.deletedAt == nil && $0.source == .custom })
                else { throw Archive.Failure.changed }
                for card in cards {
                    if let j = book.decks[index].cards.firstIndex(where: { $0.id == card.id }) {
                        let old = book.decks[index].cards[j]
                        guard let original, old.deletedAt == nil, old.matchesContent(of: original) else {
                            throw Archive.Failure.changed
                        }
                        book.decks[index].cards[j] = card
                        book.decks[index].cards[j].schedule = old.schedule
                    } else {
                        guard card.id != original?.id else { throw Archive.Failure.changed }
                        book.decks[index].cards.append(card)
                    }
                }
            } else {
                guard book.usage.canCreate(book.customCount, pro: premium) else { throw Archive.Failure.limit }
                book.decks.insert(Deck(name: name, emoji: emoji, color: color, cards: cards), at: 0)
            }
            if scanned { book.usage.scanned = true }
        }
    }

    func add(_ deck: Deck) {
        commit { book in
            if deck.source == .custom && !book.usage.canCreate(book.customCount, pro: premium) { throw Archive.Failure.limit }
            if let key = deck.libraryID, let i = book.decks.firstIndex(where: { $0.libraryID == key }) {
                book.decks[i].deletedAt = nil
            } else { book.decks.insert(deck, at: 0) }
        }
    }

    func mark(_ id: UUID, card: UUID? = nil, deleted: Bool) {
        let date: Date? = deleted ? (isDemo ? clock : Date()) : nil
        commit { book in
            guard let i = book.decks.firstIndex(where: { $0.id == id }) else { throw Archive.Failure.changed }
            if let card {
                guard let j = book.decks[i].cards.firstIndex(where: { $0.id == card }) else { throw Archive.Failure.changed }
                book.decks[i].cards[j].deletedAt = date
            } else {
                if !deleted && book.decks[i].source == .custom && !book.usage.canCreate(book.customCount, pro: premium) {
                    throw Archive.Failure.limit
                }
                book.decks[i].deletedAt = date
            }
        }
    }

    func grade(_ card: Card, _ grade: Grade, roundStart: Date? = nil) -> Bool {
        let time = isDemo ? clock : Date()
        return commit { book in
            guard book.decks.contains(where: { deck in
                deck.deletedAt == nil && deck.cards.contains { $0.deletedAt == nil && $0.matchesContent(of: card) }
            }) else { throw Archive.Failure.changed }
            try book.grade(card.id, grade, at: time, expected: card.schedule, roundStart: roundStart)
        }
    }

    func usePrint() -> Bool {
        commit { book in
            guard book.usage.canPrint(pro: premium) else { throw Archive.Failure.limit }
            book.usage.printed = true
        }
    }

    func restore(_ other: Book) {
        if commit(restoring: true, { book in
            let used = book.usage
            book = other
            book.usage.preserve(used)
            book.flipped = nil
            Lesson.localize(&book)
        }) {
            sheet = nil
            message = L("已恢复备份")
        }
    }
}
