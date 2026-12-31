import XCTest
import PDFKit
import UIKit
@testable import SnapCards

final class Duplex0058Tests: XCTestCase {
    func testShuffledNATOExportWithSkippedCardAndFourPhotoMarkers() throws {
        let terms = ["Zulu", "Alfa", "Mike", "Delta", "Sierra", "Bravo", "Kilo", "Hotel", "Echo", "Quebec", "Tango"]
        let colors: [String: UIColor] = ["A": .magenta, "H": .cyan, "E": .blue, "T": .green]
        var cards = terms.map { name -> Card in
            let label = String(name.prefix(1))
            var card = Card(front: label, back: name)
            if let color = colors[label] {
                let rect = CGRect(x: 0, y: 0, width: 120, height: 80)
                card.image = UIGraphicsImageRenderer(bounds: rect).pngData { ctx in
                    color.setFill()
                    ctx.fill(rect)
                }
            }
            return card
        }
        var skipped = Card(front: "X", back: "X-ray", image: Data([0]))
        skipped.deletedAt = Date()
        cards.insert(skipped, at: 7)
        let data = PaperCards.pdf(cards: cards, includePhotos: true)
        let doc = try XCTUnwrap(PDFDocument(data: data))
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = "duplex0058.pdf"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(doc.pageCount, 4)
        let pages = [Array("ZAMDSBKH").map { String($0) },
                     ["Alfa", "Zulu", "Delta", "Mike", "Bravo", "Sierra", "Hotel", "Kilo"],
                     ["E", "Q", "T", "", "", "", "", ""],
                     ["Quebec", "Echo", "", "Tango", "", "", "", ""]]
        for (p, expected) in pages.enumerated() {
            let page = try XCTUnwrap(doc.page(at: p))
            let media = page.bounds(for: .mediaBox)
            XCTAssertEqual(media.width, 595.276, accuracy: 0.5)
            XCTAssertEqual(media.height, 841.890, accuracy: 0.5)
            XCTAssertEqual(page.rotation, 0)
            let w = (media.width - 52) / 2, h = (media.height - 64) / 4
            for (slot, term) in expected.enumerated() {
                let area = CGRect(x: 26 + CGFloat(slot % 2) * w, y: 32 + CGFloat(3 - slot / 2) * h,
                                  width: w, height: h - 24)
                let text = (page.selection(for: area)?.string ?? "").filter { !$0.isWhitespace }
                XCTAssertEqual(text, term, "page \(p + 1), slot \(slot + 1)")
            }
        }
    }
}
