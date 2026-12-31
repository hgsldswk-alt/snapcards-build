import XCTest
import PDFKit
import UIKit
@testable import SnapCards

final class PaperPrivacyTests: XCTestCase {
    func testTextReflowKeepsAllContentWithoutAttachingPhotos() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 8)).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 8))
        }
        let source = Card(front: String(repeating: "Front 例文 ", count: 500), back: "Answer", image: image)
        for include in [false, true, false] {
            let parts = PaperCards.pieces(for: source, number: 9, includePhotos: include)
            XCTAssertGreaterThan(parts.count, 1)
            XCTAssertEqual(parts.map(\.front).joined(), source.front)
            XCTAssertTrue(parts.allSatisfy { $0.number == 9 && $0.back == source.back })
            XCTAssertTrue(parts.allSatisfy { $0.image == (include ? image : nil) })
        }
        XCTAssertEqual(source.payload, image)
    }

    func testTextPDFPreservesFrontBackPairsOnPartialSheet() throws {
        var cards = (1...9).map { Card(front: "Prompt\($0)", back: "Answer\($0)") }
        cards[0].photoID = UUID()
        var removed = Card(front: "DeletedPrompt", back: "DeletedAnswer")
        removed.deletedAt = Date()
        cards.insert(removed, at: 3)
        let bytes = PaperCards.pdf(cards: cards, includePhotos: false)
        let document = try XCTUnwrap(PDFDocument(data: bytes))
        XCTAssertEqual(document.pageCount, 4)
        for index in 0..<4 {
            let page = try XCTUnwrap(document.page(at: index))
            let text = try XCTUnwrap(page.string).filter { !$0.isWhitespace }
            XCTAssertFalse(text.contains("Deleted"))
            for n in 1...9 {
                let onSheet = (n - 1) / 8 == index / 2
                XCTAssertEqual(text.contains("Prompt\(n)"), onSheet && index % 2 == 0)
                XCTAssertEqual(text.contains("Answer\(n)"), onSheet && index % 2 == 1)
            }
        }
    }
}
