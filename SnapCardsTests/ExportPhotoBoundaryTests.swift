import XCTest
import PDFKit
import UIKit
@testable import SnapCards

final class ExportPhotoBoundaryTests: XCTestCase {
    private enum Mark: Hashable { case magenta, cyan, blue }

    private func fixture(_ mark: Mark) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let rect = CGRect(x: 0, y: 0, width: 120, height: 80)
        return UIGraphicsImageRenderer(bounds: rect, format: format).pngData { renderer in
            renderer.cgContext.setFillColor(red: mark == .magenta ? 1 : 0,
                                            green: mark == .cyan ? 1 : 0, blue: 1, alpha: 1)
            renderer.fill(rect)
        }
    }

    private func fingerprint(_ page: CGPDFPage, in box: CGRect, label: String) throws -> Mark? {
        let width = Int(ceil(box.width)), height = Int(ceil(box.height))
        let rgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmap = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: rgb,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: box.width, height: box.height))
        bitmap.translateBy(x: -box.minX, y: -box.minY)
        bitmap.drawPDFPage(page)
        defer { withExtendedLifetime(bitmap) {} }
        let pixels = try XCTUnwrap(bitmap.data).assumingMemoryBound(to: UInt8.self)
        var hits: [Mark: Int] = [:]
        for i in stride(from: 0, to: width * height * 4, by: 4) where pixels[i + 2] > 200 {
            let red = pixels[i], green = pixels[i + 1]
            if red > 200 && green < 60 { hits[.magenta, default: 0] += 1 }
            if red < 60 && green > 200 { hits[.cyan, default: 0] += 1 }
            if red < 60 && green < 60 { hits[.blue, default: 0] += 1 }
        }
        guard let mark = hits.keys.first else { return nil }
        XCTAssertEqual(hits.count, 1, "\(label) mixed photos: \(hits)")
        XCTAssertGreaterThan(hits[mark, default: 0], 5_000, "\(label) partial photo: \(hits)")
        return mark
    }

    private func assertVectorOnly(_ page: CGPDFPage, label: String) throws {
        var node: CGPDFDictionaryRef? = page.dictionary
        for _ in 0..<16 {
            let dict = try XCTUnwrap(node, label)
            var resources: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(dict, "Resources", &resources) {
                var objects: CGPDFDictionaryRef?
                if CGPDFDictionaryGetDictionary(try XCTUnwrap(resources), "XObject", &objects) {
                    XCTAssertEqual(CGPDFDictionaryGetCount(try XCTUnwrap(objects)), 0, label)
                }
                return
            }
            var parent: CGPDFDictionaryRef?
            _ = CGPDFDictionaryGetDictionary(dict, "Parent", &parent)
            node = parent
        }
        XCTFail("\(label) could not resolve inherited PDF resources")
    }

    private struct Slot: Equatable {
        let front: String
        let back: String
        let photo: Mark?
        static let blank = Slot(front: "", back: "", photo: nil)
    }

    private func body(_ page: PDFPage, in box: CGRect) -> String {
        let area = CGRect(x: box.minX, y: box.minY, width: box.width, height: box.height - 24)
        return (page.selection(for: area)?.string ?? "").filter { !$0.isWhitespace }
    }

    private func readExport(_ cards: [Card], photos: Bool) throws -> [Slot] {
        try readBytes(PaperCards.pdf(cards: cards, includePhotos: photos), photos: photos, sheets: 2)
    }

    private func readBytes(_ data: Data, photos: Bool, sheets: Int) throws -> [Slot] {
        let document = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(document.pageCount, 2 * sheets)
        var result: [Slot] = []
        for sheet in 0..<sheets {
            let front = try XCTUnwrap(document.page(at: 2 * sheet))
            let back = try XCTUnwrap(document.page(at: 2 * sheet + 1))
            for page in [front, back] {
                let media = page.bounds(for: .mediaBox)
                XCTAssertEqual(media.width, 595.276, accuracy: 0.5)
                XCTAssertEqual(media.height, 841.890, accuracy: 0.5)
                XCTAssertEqual(page.rotation, 0)
            }
            let frontRef = try XCTUnwrap(front.pageRef)
            let backRef = try XCTUnwrap(back.pageRef)
            if !photos {
                try assertVectorOnly(frontRef, label: "text PDF page \(2 * sheet + 1)")
                try assertVectorOnly(backRef, label: "text PDF page \(2 * sheet + 2)")
            }
            let grid = front.bounds(for: .mediaBox).insetBy(dx: 26, dy: 32)
            let w = grid.width / 2, h = grid.height / 4
            for index in 0..<8 {
                let label = "photos=\(photos), sheet \(sheet + 1), card \(index + 1)"
                let x = grid.minX + CGFloat(index % 2) * w
                let y = grid.minY + CGFloat(3 - index / 2) * h
                let face = CGRect(x: x, y: y, width: w, height: h)
                let reverse = face.offsetBy(dx: index.isMultiple(of: 2) ? w : -w, dy: 0)
                let mark = try fingerprint(frontRef, in: face, label: label)
                if !photos { XCTAssertNil(mark, label) }
                XCTAssertNil(try fingerprint(backRef, in: reverse, label: label), "\(label) back")
                result.append(Slot(front: body(front, in: face), back: body(back, in: reverse), photo: mark))
            }
        }
        return result
    }

    func testRestoredFileRendersNineteenCardsAndFiveBlankPairsFromExportBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), file = root.appendingPathComponent(id.uuidString + ".photo")
        var cards = (1...19).map { Card(front: "Q\($0)", back: "A\($0)") }
        cards[8].photoID = id
        let batch = PaperBatch(deckID: UUID(), name: "Long edge", range: .all, cards: cards)
        let approved = PaperChoice(batch: batch, hasCandidates: true, includePhotos: true)
        var reads: [UUID] = []
        func render() -> PaperResult {
            let output = PaperCards.render(cards: cards, includePhotos: true) { card in
                reads.append(card.id)
                guard card.photoID == id else { return nil }
                return try? Data(contentsOf: file)
            }
            return PaperResult(choice: approved, output: output)
        }
        let missing = render()
        XCTAssertEqual(missing.missingPhoto, 9)
        XCTAssertNil(missing.exportData(for: missing.id, current: approved))
        try Data([0x01]).write(to: file, options: .atomic)
        let corrupt = render()
        XCTAssertEqual(corrupt.missingPhoto, 9)
        XCTAssertNil(corrupt.preview)
        try fixture(.cyan).write(to: file, options: .atomic)
        let recovered = render()
        XCTAssertEqual(reads, Array(repeating: cards[8].id, count: 3))
        XCTAssertEqual(recovered.preview?.sheets, 3)
        XCTAssertNil(recovered.exportData(for: corrupt.id, current: approved))
        let bytes = try XCTUnwrap(recovered.exportData(for: recovered.id, current: approved))
        let slots = try readBytes(bytes, photos: true, sheets: 3)
        let expected = (1...19).map { n in Slot(front: "Q\(n)", back: "A\(n)", photo: n == 9 ? .cyan : nil) }
        XCTAssertEqual(slots, expected + Array(repeating: Slot.blank, count: 5))
    }

    func testUnreadableNinthPhotoDiscardsAlreadyFlushedSheet() throws {
        var cards = (1...9).map { Card(front: "Q\($0)", back: "A\($0)") }
        cards[7].image = fixture(.magenta)
        cards[8].image = Data([0, 1, 2])
        let batch = PaperBatch(deckID: UUID(), name: "Nine", range: .all, cards: cards)
        let choice = PaperChoice(batch: batch, hasCandidates: true, includePhotos: true)
        let result = PaperResult(choice: choice, output: PaperCards.render(cards: cards, includePhotos: true))
        XCTAssertEqual(result.missingPhoto, 9)
        XCTAssertNil(result.preview)
        XCTAssertNil(result.exportData(for: result.id, current: choice))
        XCTAssertTrue(PaperCards.pdf(cards: cards, includePhotos: true).isEmpty)
        let text = try readExport(cards, photos: false)
        XCTAssertEqual(text[8], Slot(front: "Q9", back: "A9", photo: nil))
    }

    func testMissingFileIsNotAnOrdinaryTextCard() throws {
        var lost = Card(front: "Lost", back: "A")
        lost.photoID = UUID()
        let cards = [Card(front: "Plain", back: "B"), lost]
        guard case .unreadablePhoto(2) = PaperCards.render(cards: cards, includePhotos: true) else {
            return XCTFail("Expected a missing-photo error for the second selected card")
        }
        XCTAssertNotNil(PaperDocument(data: PaperCards.pdf(cards: cards)))
        XCTAssertNotNil(PaperDocument(data: PaperCards.pdf(cards: [cards[0]], includePhotos: true)))
    }

    func testPhotoRetryRequiresTheSameAuthorizedFailureAndANewTaskID() {
        var lost = Card(front: "寒露", back: "Cold Dew")
        lost.photoID = UUID()
        let batch = PaperBatch(deckID: UUID(), name: "节气", range: .all,
                               cards: [Card(front: "白露", back: "White Dew"), lost])
        let choice = PaperChoice(batch: batch, hasCandidates: true, includePhotos: true)
        let request = PaperRenderRequest(choice: choice, attempt: UUID())
        let failure = PaperResult(choice: choice, output: .unreadablePhoto(2))
        XCTAssertTrue(request.canRetry(failure, visibleID: failure.id, printing: false))
        XCTAssertFalse(request.canRetry(failure, visibleID: nil, printing: false))
        XCTAssertFalse(request.canRetry(failure, visibleID: UUID(), printing: false))
        XCTAssertFalse(request.canRetry(failure, visibleID: failure.id, printing: true))
        let retry = PaperRenderRequest(choice: choice, attempt: UUID())
        XCTAssertNotEqual(request, retry)
        XCTAssertEqual(request.choice, retry.choice)
        let text = PaperChoice(batch: batch, hasCandidates: true, includePhotos: false)
        let revoked = PaperRenderRequest(choice: text, attempt: request.attempt)
        XCTAssertFalse(revoked.canRetry(failure, visibleID: failure.id, printing: false))
        let cancelled = PaperResult(choice: choice, output: .cancelled)
        XCTAssertFalse(request.canRetry(cancelled, visibleID: cancelled.id, printing: false))
        XCTAssertNil(failure.exportData(for: failure.id, current: choice))
    }

    func testRetryReadsRestoredPhotoWithSameIDAndRejectsLateResults() throws {
        var lost = Card(front: "寒露", back: "Cold Dew")
        let imageID = UUID()
        lost.photoID = imageID
        let cards = [Card(front: "白露", back: "White Dew"), lost]
        let batch = PaperBatch(deckID: UUID(), name: "节气", range: .all, cards: cards)
        let approved = PaperChoice(batch: batch, hasCandidates: true, includePhotos: true)
        let original = PaperRenderRequest(choice: approved, attempt: UUID())
        var contents: Data?
        var reads = 0
        func read(_ card: Card) -> Data? {
            guard card.photoID == imageID else { return nil }
            reads += 1
            return contents
        }
        let failed = PaperResult(choice: approved, output: PaperCards.render(cards: cards, includePhotos: true, readPhoto: read))
        XCTAssertEqual(failed.missingPhoto, 2)
        XCTAssertEqual(reads, 1)
        contents = fixture(.cyan)
        XCTAssertTrue(original.canRetry(failed, visibleID: failed.id, printing: false))
        let retry = PaperRenderRequest(choice: approved, attempt: UUID())
        let restored = PaperResult(choice: approved, output: PaperCards.render(cards: cards, includePhotos: true, readPhoto: read))
        XCTAssertEqual(reads, 2)
        XCTAssertNotNil(restored.preview)
        XCTAssertFalse(original.isCurrent(approved, attempt: retry.attempt))
        XCTAssertTrue(retry.isCurrent(approved, attempt: retry.attempt))
        XCTAssertNil(restored.exportData(for: failed.id, current: approved))
        XCTAssertNotNil(restored.exportData(for: restored.id, current: approved))
        let revoked = PaperChoice(batch: batch, hasCandidates: true, includePhotos: false)
        XCTAssertFalse(retry.isCurrent(revoked, attempt: retry.attempt))
        XCTAssertNil(restored.exportData(for: restored.id, current: revoked))
        _ = PaperCards.render(cards: cards, includePhotos: false, readPhoto: read)
        XCTAssertEqual(reads, 2)
    }

    func testEmptyAttachmentOnLiveCardFailsOnlyWithPhotos() throws {
        let empty = Card(front: "Empty", back: "Still readable", image: Data())
        guard case .unreadablePhoto(1) = PaperCards.render(cards: [empty], includePhotos: true) else {
            return XCTFail("An empty attachment is not a text-only card")
        }
        XCTAssertNotNil(PaperDocument(data: PaperCards.pdf(cards: [empty], includePhotos: false)))
    }

    func testCancelledRenderCannotExportAFile() async {
        let job = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return PaperCards.render(cards: [Card(front: "Cancelled", back: "A")], includePhotos: true)
        }
        let output = await job.value
        guard case .cancelled = output else { return XCTFail("Cancelled work must not return PDF data") }
        let batch = PaperBatch(deckID: UUID(), name: "Cancelled", range: .all, cards: [Card(front: "Cancelled", back: "A")])
        let choice = PaperChoice(batch: batch, hasCandidates: true, includePhotos: false)
        let result = PaperResult(choice: choice, output: output)
        XCTAssertNil(result.preview)
        XCTAssertNil(result.exportData(for: result.id, current: choice))
    }

    func testOnlySelectedLiveCardsCanBlockPhotoOutput() throws {
        var deleted = Card(front: "Deleted", back: "D", image: Data())
        deleted.deletedAt = Date()
        let good = Card(front: "Good", back: "G", image: fixture(.cyan))
        let bad = Card(front: "Bad", back: "B", image: Data([1]))
        let deck = Deck(name: "Selected", emoji: "A", color: 1, cards: [deleted, bad, good])
        let book = Book(decks: [deck])
        var selection = PaperSelection(deckID: deck.id)
        let now = Date()
        selection.pickedIDs = [good.id]
        selection.photoApproval = selection.choice(in: book, at: now)?.batch
        let choice = try XCTUnwrap(selection.choice(in: book, at: now))
        XCTAssertTrue(choice.includePhotos)
        let old = PaperResult(choice: choice, output: PaperCards.render(cards: choice.batch.cards, includePhotos: true))
        XCTAssertNotNil(old.exportData(for: old.id, current: choice))
        selection.pickedIDs = [bad.id, good.id]
        selection.photoApproval = selection.choice(in: book, at: now)?.batch
        let failed = try XCTUnwrap(selection.choice(in: book, at: now))
        let result = PaperResult(choice: failed, output: PaperCards.render(cards: failed.batch.cards, includePhotos: true))
        XCTAssertEqual(result.missingPhoto, 1)
        XCTAssertNil(old.exportData(for: old.id, current: failed))
        XCTAssertNil(result.exportData(for: old.id, current: failed))
        XCTAssertNotNil(PaperDocument(data: PaperCards.pdf(cards: [deleted, good], includePhotos: true)))
    }

    func testOffOnOffAtEighthAndNinthCards() throws {
        var cards = (1...9).map { Card(front: "Q\($0)", back: "A\($0)") }
        cards[7].image = fixture(.magenta)
        cards[8].image = fixture(.cyan)
        var removed = Card(front: "HIDDEN", back: "REMOVED", image: fixture(.blue))
        removed.deletedAt = Date()
        cards.insert(removed, at: 7)

        let first = try readExport(cards, photos: false)
        let included = try readExport(cards, photos: true)
        let last = try readExport(cards, photos: false)
        let marks: [Int: Mark] = [8: .magenta, 9: .cyan]
        for n in 1...16 {
            let plain = n <= 9 ? Slot(front: "Q\(n)", back: "A\(n)", photo: nil) : .blank
            XCTAssertEqual(first[n - 1], plain, "initial card \(n)")
            XCTAssertEqual(included[n - 1], Slot(front: plain.front, back: plain.back, photo: marks[n]),
                           "with photos, card \(n)")
            XCTAssertEqual(last[n - 1], plain, "after disabling photos, card \(n)")
        }
    }

    func testLongPhotoCardContinuesAcrossSheetsAndReflowsWhenDisabled() throws {
        let lines = (101...127).map { "Line\($0)End" }
        var cards = (1...7).map { Card(front: "Q\($0)", back: "A\($0)") }
        cards.append(Card(front: lines.joined(separator: "\n"), back: "Echo", image: fixture(.cyan)))

        func check(_ slots: [Slot], photos: Bool) -> Int {
            for n in 1...7 {
                XCTAssertEqual(slots[n - 1], Slot(front: "Q\(n)", back: "A\(n)", photo: nil))
            }
            let parts = slots.dropFirst(7).prefix { !$0.front.isEmpty }
            XCTAssertGreaterThan(parts.count, 1)
            XCTAssertEqual(parts.map(\.front).joined(), lines.joined())
            for (offset, part) in parts.enumerated() {
                XCTAssertEqual(part.back, "Echo", "continuation \(offset + 1)")
                XCTAssertEqual(part.photo, photos ? .cyan : nil, "continuation \(offset + 1)")
            }
            XCTAssertTrue(slots.dropFirst(7 + parts.count).allSatisfy { $0 == .blank })
            return parts.count
        }
        let first = try readExport(cards, photos: false)
        let plainCount = check(first, photos: false)
        let included = try readExport(cards, photos: true)
        let photoCount = check(included, photos: true)
        XCTAssertGreaterThan(photoCount, plainCount)
        let last = try readExport(cards, photos: false)
        XCTAssertEqual(last, first)
    }

    func testSameNameDeckFilesStayIndependentAcrossChoices() throws {
        func makeDeck(_ key: String, mark: Mark) -> Deck {
            var card = Card(front: "Same", back: key, image: fixture(mark))
            card.schedule.repetitions = 17
            var deleted = Card(front: "Discard", back: key, image: fixture(.blue))
            deleted.deletedAt = Date()
            var deck = Deck(name: "Twin", emoji: "A", color: 1, cards: [card, deleted])
            deck.speakingRetryIDs = [card.id]
            return deck
        }
        let a = makeDeck("Alpha", mark: .magenta), b = makeDeck("Beta", mark: .cyan)
        XCTAssertNotEqual(a.cards[0].payload, b.cards[0].payload)
        let jobs = [(a, true), (b, false), (b, true), (a, false)]
        let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        var urls: [URL] = []
        defer {
            for url in urls {
                let folder = url.deletingLastPathComponent()
                try? FileManager.default.removeItem(at: url)
                if (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
                    try? FileManager.default.removeItem(at: folder)
                }
            }
        }
        for (deck, photos) in jobs {
            let url = try Transfer.write(photos ? .deck(deck) : .textDeck(deck))
            let folder = url.deletingLastPathComponent()
            guard folder.deletingLastPathComponent().resolvingSymlinksInPath().path == temp.path,
                  UUID(uuidString: folder.lastPathComponent) != nil,
                  url.lastPathComponent == "SnapCards.snapdeck" else {
                return XCTFail("Unexpected share file location")
            }
            urls.append(url)
        }
        XCTAssertEqual(Set(urls).count, jobs.count)
        for ((source, photos), url) in zip(jobs, urls) {
            let original = try XCTUnwrap(source.cards[0].payload)
            let bytes = try Data(contentsOf: url)
            let package = try JSONDecoder().decode(Transfer.Package.self, from: bytes)
            guard case .deck(let imported) = try Transfer.read(url) else {
                return XCTFail("Expected a shareable deck")
            }
            for deck in [package.deck, imported] {
                XCTAssertEqual(deck.name, source.name)
                XCTAssertFalse([a.id, b.id].contains(deck.id))
                XCTAssertNil(deck.speakingRetryIDs)
                XCTAssertEqual(deck.cards.count, 1)
                let card = try XCTUnwrap(deck.cards.first)
                XCTAssertFalse((a.cards + b.cards).contains { $0.id == card.id })
                XCTAssertEqual(card.front, "Same")
                XCTAssertEqual(card.back, source.cards[0].back)
                XCTAssertEqual(card.schedule, Schedule())
                XCTAssertNil(card.photoID)
                XCTAssertEqual(card.payload, photos ? original : nil)
            }
        }
    }
}
