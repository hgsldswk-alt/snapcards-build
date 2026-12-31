import Foundation

struct PhotoMask: Codable, Identifiable, Equatable {
    let id: UUID
    let left: CGFloat
    let top: CGFloat
    let right: CGFloat
    let bottom: CGFloat

    init?(from a: CGPoint, to b: CGPoint, in size: CGSize) {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              a.x.isFinite, a.y.isFinite, b.x.isFinite, b.y.isFinite else { return nil }
        left = max(0, min(a.x, b.x) / size.width)
        top = max(0, min(a.y, b.y) / size.height)
        right = min(1, max(a.x, b.x) / size.width)
        bottom = min(1, max(a.y, b.y) / size.height)
        id = UUID()
        guard valid, (right - left) * size.width >= 6, (bottom - top) * size.height >= 6 else { return nil }
    }

    var valid: Bool {
        left >= 0 && left < right && right <= 1 && top >= 0 && top < bottom && bottom <= 1
    }

    func frame(in size: CGSize) -> CGRect {
        CGRect(x: left * size.width, y: top * size.height,
               width: (right - left) * size.width, height: (bottom - top) * size.height)
    }

    static func fitted(_ image: CGSize, in available: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0, available.width > 0, available.height > 0 else { return .zero }
        let ratio = min(available.width / image.width, available.height / image.height)
        return CGSize(width: image.width * ratio, height: image.height * ratio)
    }
}

struct PhotoMaskVault {
    private static let lock = NSLock()
    private let root: URL
    init(root: URL = URL.applicationSupportDirectory.appendingPathComponent("PhotoMasks", isDirectory: true)) {
        self.root = root
    }

    private func file(_ photoID: UUID) -> URL { root.appendingPathComponent(photoID.uuidString + ".json") }

    func read(_ photoID: UUID) throws -> [PhotoMask] {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        return try readLocked(photoID)
    }

    private func readLocked(_ photoID: UUID) throws -> [PhotoMask] {
        let data: Data
        do { data = try Data(contentsOf: file(photoID)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
        let regions = try JSONDecoder().decode([PhotoMask].self, from: data)
        guard regions.allSatisfy(\.valid), Set(regions.map(\.id)).count == regions.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return regions
    }

    func save(_ regions: [PhotoMask], replacing old: [PhotoMask], for photoID: UUID) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard try readLocked(photoID) == old else { throw CocoaError(.fileWriteFileExists) }
        if regions.isEmpty {
            if !old.isEmpty { try FileManager.default.removeItem(at: file(photoID)) }
            return
        }
        var directory = root
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try directory.setResourceValues(attributes)
        try JSONEncoder().encode(regions).write(to: file(photoID), options: [.atomic, .completeFileProtection])
    }
}

struct MaskSession {
    enum Action { case add(PhotoMask), toggle(UUID), hideAll, remove(UUID), clear, undo }
    private struct Snapshot: Equatable {
        var regions: [PhotoMask]
        var open = Set<UUID>()
    }
    private var state: Snapshot
    private var history: [Snapshot] = []
    var regions: [PhotoMask] { state.regions }
    var open: Set<UUID> { state.open }
    var canUndo: Bool { !history.isEmpty }

    init(_ regions: [PhotoMask] = []) { state = Snapshot(regions: regions) }

    mutating func conceal() {
        state.open.removeAll()
        var edits: [Snapshot] = []
        for snapshot in history where edits.last?.regions != snapshot.regions {
            edits.append(Snapshot(regions: snapshot.regions))
        }
        if edits.last?.regions == regions { edits.removeLast() }
        history = edits
    }

    mutating func perform(_ action: Action, save: ([PhotoMask], [PhotoMask]) throws -> Void) throws {
        var next = state
        switch action {
        case .add(let box):
            guard box.valid, !regions.contains(where: { $0.id == box.id }) else { return }
            next.regions.append(box)
        case .toggle(let id):
            guard regions.contains(where: { $0.id == id }) else { return }
            if !next.open.insert(id).inserted { next.open.remove(id) }
        case .hideAll: next.open.removeAll()
        case .remove(let id):
            next.regions.removeAll { $0.id == id }
            next.open.remove(id)
        case .clear: next = Snapshot(regions: [])
        case .undo:
            guard let previous = history.last else { return }
            next = previous
        }
        guard next != state else { return }
        if next.regions != regions { try save(next.regions, regions) }
        if case .undo = action { history.removeLast() }
        else {
            history.append(state)
            if history.count > 40 { history.removeFirst() }
        }
        state = next
    }
}
