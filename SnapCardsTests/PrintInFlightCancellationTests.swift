import XCTest
import UIKit
import PDFKit
@testable import SnapCards

final class PrintInFlightCancellationTests: XCTestCase {
    @MainActor
    private func checkNinthRead(missing: Bool, cancel: Bool) async throws {
        let ninth = UUID(), tenth = UUID()
        var cards = (1...10).map { Card(front: "Q\($0)", back: "A\($0)") }
        cards[8].photoID = ninth
        cards[9].photoID = tenth
        let batch = PaperBatch(deckID: UUID(), name: "Print", range: .all, cards: cards)
        let choice = PaperChoice(batch: batch, hasCandidates: true, includePhotos: true)
        let request = PaperRenderRequest(choice: choice, attempt: UUID())
        let image = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).pngData { ctx in
            ctx.cgContext.setFillColor(UIColor.blue.cgColor)
            ctx.cgContext.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }

        let job = Task.detached { () -> (PaperCards.Output, [UUID?]) in
            var reads: [UUID?] = []
            let output = PaperCards.render(cards: batch.cards, includePhotos: true) { card in
                reads.append(card.photoID)
                if card.photoID == ninth {
                    if cancel { withUnsafeCurrentTask { $0?.cancel() } }
                    if missing { return nil }
                }
                return image
            }
            return (output, reads)
        }
        let (output, reads) = await job.value
        XCTAssertEqual(job.isCancelled, cancel)
        XCTAssertEqual(reads, cancel || missing ? [ninth] : [ninth, tenth])
        let result = PaperResult(choice: choice, output: output)
        let exported = result.exportData(for: result.id, current: choice)
        let retry = request.canRetry(result, visibleID: result.id, printing: false)

        if cancel {
            guard case .cancelled = output else { return XCTFail("Cancellation must take precedence") }
            XCTAssertNil(result.preview)
            XCTAssertNil(result.missingPhoto)
            XCTAssertNil(exported)
            XCTAssertFalse(retry)
        } else if missing {
            guard case .unreadablePhoto(9) = output else { return XCTFail("Expected missing card 9") }
            XCTAssertEqual(result.missingPhoto, 9)
            XCTAssertNil(exported)
            XCTAssertTrue(retry)
        } else {
            let pdf = try XCTUnwrap(exported)
            XCTAssertEqual(PDFDocument(data: pdf)?.pageCount, 4)
            XCTAssertFalse(retry)
        }
    }

    @MainActor
    func testCancellationDuringSuccessfulNinthReadStopsBeforeTenth() async throws {
        try await checkNinthRead(missing: false, cancel: true)
        try await checkNinthRead(missing: false, cancel: false)
    }

    @MainActor
    func testCancellationDuringFailedNinthReadIsNotARetryableError() async throws {
        try await checkNinthRead(missing: true, cancel: true)
        try await checkNinthRead(missing: true, cancel: false)
    }
}
