import XCTest
import UIKit
@testable import SnapCards

final class StorageTests: XCTestCase {
    private let origin = Date(timeIntervalSince1970: 1_746_000_000)

    private func day(_ number: Int) throws -> Date {
        try XCTUnwrap(Calendar.current.date(byAdding: .day, value: number, to: origin))
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func sample() -> Deck {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 6)).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 6))
        }
        var visible = Card(front: "sun, \"light\"", back: "光\nひかり 🌤️", image: image)
        visible.schedule = Schedule().next(.easy, at: origin)
        var trashed = Card(front: "rain", back: "雨")
        trashed.deletedAt = origin
        return Deck(name: "Weather", emoji: "🌦️", color: 3, cards: [visible, trashed])
    }

    func testCSVQuotesNewlinesUnicodeAndHeaders() throws {
        let deck = sample()
        let (filename, data) = try Transfer.encode(.csv(deck))
        XCTAssertEqual(filename, "SnapCards.csv")
        XCTAssertEqual(String(decoding: data, as: UTF8.self),
                       "\u{feff}front,back\r\n\"sun, \"\"light\"\"\",\"光\nひかり 🌤️\"\r\n")
        guard case let .deck(copy) = try Transfer.decode(data, extension: "CSV", name: deck.name) else {
            return XCTFail("Expected a deck")
        }
        XCTAssertEqual(copy.cards.count, 1)
        XCTAssertEqual(copy.cards.first?.front, deck.cards.first?.front)
        XCTAssertEqual(copy.cards.first?.back, deck.cards.first?.back)
        XCTAssertNil(copy.cards.first?.payload)
        XCTAssertEqual(copy.source, .custom)
        for header in ["", " FRONT ,Back\n", "正面,背面\r\n", "表,裏\r"] {
            let result = try CSV.decode(header + "\"a\"\"b\",答案\r\n\n🌠,star")
            XCTAssertEqual(result.map(\.front), ["a\"b", "🌠"])
            XCTAssertEqual(result.map(\.back), ["答案", "star"])
        }
    }

    func testInvalidRowsAndUnsupportedFilesFailAtomically() {
        for malformed in ["", "front,back", "one", "a,b,c", "a,   ", " ,b", "a,\"b", "a,b\"c",
                          "a,\"b\"tail", "valid,row\npartial"] {
            XCTAssertThrowsError(try CSV.decode(malformed), malformed)
        }
        XCTAssertThrowsError(try Transfer.decode(Data([0xff, 0xfe]), extension: "csv", name: "bad"))
        XCTAssertThrowsError(try Transfer.decode(Data("a,b".utf8), extension: "zip", name: "bad"))
    }

    func testSharedDeckPreservesPhotoButStripsProgressTrashAndIDs() throws {
        let source = sample()
        let (filename, data) = try Transfer.encode(.deck(source))
        let file = try folder().appendingPathComponent(filename)
        try data.write(to: file)
        let package = try JSONDecoder().decode(Transfer.Package.self, from: data)
        XCTAssertEqual(package.deck.cards.count, 1)
        XCTAssertEqual(package.deck.cards.first?.schedule, Schedule())
        XCTAssertNotEqual(package.deck.id, source.id)
        XCTAssertNotEqual(package.deck.cards.first?.id, source.cards.first?.id)
        guard case let .deck(received) = try Transfer.read(file) else { return XCTFail("Expected a deck") }
        XCTAssertEqual(received.source, .shared)
        XCTAssertEqual(received.name, source.name)
        XCTAssertEqual(received.cards.count, 1)
        let card = try XCTUnwrap(received.cards.first)
        XCTAssertNotEqual(card.id, package.deck.cards.first?.id)
        XCTAssertEqual(card.schedule, Schedule())
        XCTAssertEqual(card.payload, source.cards.first?.payload)
        XCTAssertNotNil(card.payload)
        XCTAssertNil(card.photoID)
        XCTAssertNil(card.deletedAt)
    }

    func testPortableBackupRestoresHistoryTrashAndPhoto() throws {
        let deck = sample()
        let book = Book(decks: [deck], reviews: [Review(date: origin, grade: .easy)],
                        usage: Usage(scanned: true, printed: true), flipped: deck.cards.first?.id)
        let (filename, bytes) = try Transfer.encode(.backup(book))
        XCTAssertEqual(filename, "SnapCards.snapbackup")
        guard case let .backup(copy) = try Transfer.decode(bytes, extension: "snapbackup", name: "test")
        else { return XCTFail("Expected a backup") }
        XCTAssertEqual(copy.usage, book.usage)
        XCTAssertNil(copy.flipped)
        XCTAssertEqual(copy.reviews.first?.grade, .easy)
        XCTAssertEqual(copy.reviews.first?.date, origin)
        let restored = try XCTUnwrap(copy.decks.first)
        XCTAssertEqual(restored.id, deck.id)
        XCTAssertEqual(restored.cards.count, 2)
        XCTAssertEqual(restored.visibleCards.count, 1)
        XCTAssertEqual(restored.cards.last?.deletedAt, origin)
        XCTAssertEqual(restored.cards.first?.schedule, deck.cards.first?.schedule)
        XCTAssertEqual(restored.cards.first?.payload, deck.cards.first?.payload)
    }

    func testInvalidPackagesAreRejectedBeforeRestore() throws {
        var package = Transfer.Package(deck: sample())
        package.format = "unknown"
        let bytes = try JSONEncoder().encode(package)
        XCTAssertThrowsError(try Transfer.decode(bytes, extension: "snapdeck", name: "bad"))
        let book = Book(decks: [sample()])
        func rejects(_ mutate: (inout Book) -> Void) throws {
            var copy = book
            mutate(&copy)
            let data = try JSONEncoder().encode(copy)
            XCTAssertThrowsError(try Transfer.decode(data, extension: "snapbackup", name: "bad"))
        }
        try rejects { $0.version = 2 }
        try rejects { $0.decks.append(book.decks[0]) }
        try rejects { $0.decks[0].cards[1].id = book.decks[0].cards[0].id }
        try rejects { $0.decks[0].cards[0].photoID = UUID() }
        try rejects { $0.decks[0].cards[0].payload = Data("invalid".utf8) }
        try rejects { $0.decks[0].cards[0].schedule.ease = 0 }
        try rejects { $0.decks[0].cards[0].schedule.interval = -1 }
        try rejects { $0.decks[0].color = 6 }
    }

    func testSameDaySnapshotUpdatesAndOnlySevenDaysSurvive() throws {
        let archive = Archive(root: try folder())
        let deck = sample()
        let saved = try archive.update(at: origin) { $0.decks = [deck] }
        let photoID = try XCTUnwrap(saved.decks.first?.cards.first?.photoID)
        let photo = try XCTUnwrap(archive.photoURL(photoID))
        XCTAssertNil(saved.decks.first?.cards.first?.payload)
        XCTAssertEqual(try Data(contentsOf: photo), deck.cards.first?.payload)
        try archive.update(at: origin) { $0.decks[0].name = "latest" }
        let today = try archive.backups()
        XCTAssertEqual(today.count, 1)
        let first = try XCTUnwrap(today.first)
        XCTAssertEqual(try archive.snapshot(first).decks.first?.name, "latest")
        for i in 1...6 {
            try archive.update(at: day(i), maintenance: true) {
                $0.decks[0].name = "day \(i)"
                $0.decks[0].cards[0].image = nil
            }
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: photo.path))
        XCTAssertEqual(try archive.backups().count, 7)
        try archive.update(at: day(7)) { $0.decks[0].name = "seventh" }
        let remaining = try archive.backups()
        XCTAssertEqual(remaining.count, 7)
        XCTAssertEqual(try archive.snapshot(XCTUnwrap(remaining.first)).decks.first?.name, "seventh")
        XCTAssertFalse(FileManager.default.fileExists(atPath: photo.path))
        XCTAssertThrowsError(try archive.snapshot(first))
    }

    func testCrossDayRestoreKeepsBothBeforeAndAfterPhotos() throws {
        let archive = Archive(root: try folder())
        let old = try archive.update(at: origin) { $0.decks = [sample()] }
        var replacement = sample()
        replacement.name = "replacement"
        try archive.update(at: day(1), restoring: true) { $0 = Book(decks: [replacement]) }
        let archived = try archive.snapshot(XCTUnwrap(archive.backups().first))
        XCTAssertEqual(archived.decks.first?.id, old.decks.first?.id)
        let current = try archive.load()
        XCTAssertEqual(current.decks.first?.id, replacement.id)
        let newID = try XCTUnwrap(current.decks.first?.cards.first?.photoID)
        let url = try XCTUnwrap(archive.photoURL(newID))
        XCTAssertEqual(try Data(contentsOf: url), replacement.cards.first?.payload)
    }

    func testRollbackAndExplicitRepairOfDamagedFile() throws {
        let root = try folder()
        let archive = Archive(root: root)
        let original = sample()
        try archive.update(at: origin) { $0.decks = [original] }
        XCTAssertThrowsError(try archive.update(at: origin) { book in
            book.decks.removeAll()
            throw Archive.Failure.limit
        })
        XCTAssertEqual(try archive.load().decks.first?.id, original.id)
        let source = try archive.snapshot(XCTUnwrap(archive.backups().first))
        let damage = Data("not JSON".utf8)
        try damage.write(to: root.appendingPathComponent("current.json"))
        XCTAssertThrowsError(try archive.update(at: origin) { _ in })
        try archive.update(at: origin, restoring: true) { $0 = source }
        XCTAssertEqual(try archive.load().decks.first?.id, original.id)
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let evidence = try XCTUnwrap(files.first { $0.pathExtension == "damaged" })
        XCTAssertEqual(try Data(contentsOf: evidence), damage)
    }
}
