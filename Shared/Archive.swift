import Darwin
import Foundation

struct Archive {
    static let group = "group.com.hgsldswk.snapcards"
    static var defaults: UserDefaults? { UserDefaults(suiteName: group) }
    static var unlocked: Bool { defaults?.bool(forKey: "premium") == true }
    enum Failure: Error { case storage, invalid, changed, limit }

    private let root: URL?
    private let fm = FileManager.default
    private let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.group)?
            .appendingPathComponent("Study", isDirectory: true)
    }

    func photoURL(_ id: UUID) -> URL? { root?.appendingPathComponent(id.uuidString + ".photo") }

    private func locked<T>(_ body: (URL) throws -> T) throws -> T {
        guard let root else { throw Failure.storage }
        try fm.createDirectory(at: root, withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        let fd = open(root.appendingPathComponent("study.lock").path, O_CREAT | O_RDWR, mode_t(S_IRUSR | S_IWUSR))
        guard fd >= 0 else { throw Failure.storage }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw Failure.storage }
        defer { flock(fd, LOCK_UN) }
        return try body(root.appendingPathComponent("current.json"))
    }

    private func read(_ url: URL) throws -> Book {
        let book = try JSONDecoder().decode(Book.self, from: Data(contentsOf: url))
        guard book.version == 1 else { throw Failure.invalid }
        return book
    }

    func load() throws -> Book {
        try locked { file in try fm.fileExists(atPath: file.path) ? read(file) : Book() }
    }

    private func snapshots() throws -> [URL] {
        guard let root else { throw Failure.storage }
        return try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "daily" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    func backups() throws -> [URL] { try locked { _ in try snapshots() } }

    func snapshot(_ url: URL) throws -> Book {
        try locked { _ in
            guard try snapshots().contains(url) else { throw Failure.invalid }
            let book = try read(url)
            for id in book.decks.flatMap({ $0.cards.compactMap(\.photoID) }) {
                guard let url = photoURL(id), fm.fileExists(atPath: url.path) else { throw Failure.storage }
            }
            return book
        }
    }

    private func backup(_ data: Data, at now: Date, overwrite: Bool, keep: Set<UUID> = []) throws {
        guard let root else { throw Failure.storage }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let url = root.appendingPathComponent(f.string(from: now) + ".daily")
        let newDay = !fm.fileExists(atPath: url.path)
        if newDay || overwrite { try data.write(to: url, options: options) }
        guard newDay else { return }
        let files = try snapshots()
        for old in files.dropFirst(7) { try fm.removeItem(at: old) }
        var live = keep
        let current = try JSONDecoder().decode(Book.self, from: data)
        live.formUnion(current.decks.flatMap { $0.cards.compactMap(\.photoID) })
        for file in files.prefix(7) {
            let copy = try read(file)
            live.formUnion(copy.decks.flatMap { $0.cards.compactMap(\.photoID) })
        }
        for url in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) where url.pathExtension == "photo" {
            if let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent), !live.contains(id) {
                try fm.removeItem(at: url)
            }
        }
    }

    @discardableResult
    func update(at now: Date = Date(), maintenance: Bool = false, restoring: Bool = false,
                _ edit: (inout Book) throws -> Void) throws -> Book {
        try locked { file in
            let exists = fm.fileExists(atPath: file.path)
            var value: Book
            do { value = try exists ? read(file) : Book() }
            catch {
                guard restoring else { throw error }
                try fm.copyItem(at: file, to: file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".damaged"))
                value = Book()
            }
            let original = value
            try edit(&value)
            value.restoreID = (restoring || !exists) ? UUID() : original.restoreID
            value.prune(at: now)
            for i in value.decks.indices {
                for j in value.decks[i].cards.indices {
                    guard let payload = value.decks[i].cards[j].payload else { continue }
                    let id = UUID()
                    guard let url = photoURL(id) else { throw Failure.storage }
                    try payload.write(to: url, options: options)
                    value.decks[i].cards[j].photoID = id
                    value.decks[i].cards[j].payload = nil
                }
            }
            let data = try JSONEncoder().encode(value)
            if restoring, !original.decks.isEmpty {
                let restoredPhotos = Set(value.decks.flatMap { $0.cards.compactMap(\.photoID) })
                try backup(JSONEncoder().encode(original), at: now, overwrite: true, keep: restoredPhotos)
            }
            try data.write(to: file, options: options)
            if !restoring && (!value.decks.isEmpty || !value.reviews.isEmpty) {
                if maintenance { try backup(data, at: now, overwrite: false) }
                else { try? backup(data, at: now, overwrite: true) }
            }
            return value
        }
    }
}
