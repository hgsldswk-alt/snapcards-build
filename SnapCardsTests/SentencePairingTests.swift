import Foundation
import XCTest
@testable import SnapCards

final class SentencePairingTests: XCTestCase {
    private func block(_ text: String, _ row: Int, _ x: CGFloat = 0.08, _ width: CGFloat = 0.74) -> TextBlock {
        TextBlock(text: text, box: CGRect(x: x, y: 0.93 - CGFloat(row) * 0.07, width: width, height: 0.044))
    }

    private func scan(_ texts: [String], _ layout: ScanLayout = .japaneseAbove) -> [TextPair] {
        layout.pairs(texts.enumerated().map { block($1, $0) }.reversed())
    }

    func testBothPhysicalOrdersPutJapaneseOnFrontAndPreservePunctuation() {
        let jp = "１．駅で７：３０に会おう。", en = "1. Jo: Let's meet at 7:30."
        let expected = [TextPair(front: jp, back: en)]
        XCTAssertEqual(scan([jp, en]), expected)
        XCTAssertEqual(scan([en, jp], .englishAbove), expected)
        XCTAssertEqual(scan(["チェックインは何時？", "When is check-in?"]).first?.back, "When is check-in?")
    }

    func testNumberMismatchAndMissingTranslationDoNotShiftNextPair() {
        let rows = scan(["1. 歩きます。", "2. Let's run.", "2. 走ろう。", "2. Let's run."])
        XCTAssertEqual(rows.map(\.front), ["1. 歩きます。", "2. Let's run.", "2. 走ろう。"])
        XCTAssertEqual(rows.map(\.complete), [false, false, true])
        let reversed = scan(["I walk.", "I run.", "走ります。"], .englishAbove)
        XCTAssertEqual(reversed, [TextPair(front: "I walk.", back: ""), TextPair(front: "走ります。", back: "I run.")])
    }

    func testUnknownTitleChineseAndUnfinishedLinesRemainForReview() {
        for pair in [["ここです。", "Chapter 2"], ["東京。", "Tokyo."], ["明天见。", "See you tomorrow."],
                     ["出発です。", "The train departs"], ["こんにちは。", "日英."], ["ありがとう。", "7:30"]] {
            let rows = scan(pair)
            XCTAssertEqual(rows.map(\.front), pair)
            XCTAssertFalse(rows.contains(where: \.complete))
        }
        let separated = scan(["行こう。", "第3課", "Let's go."])
        XCTAssertEqual(separated.count, 3)
        XCTAssertFalse(separated.contains(where: \.complete))
    }

    func testGeometryRejectsNeighboringColumnAndSectionGap() {
        let jp = block("青空です。", 0, 0.08, 0.27)
        for en in [block("Blue skies.", 1, 0.62, 0.28), block("Blue skies.", 4)] {
            XCTAssertEqual(ScanLayout.japaneseAbove.pairs([jp, en]).map(\.complete), [false, false])
        }
    }

    func testWrongLayoutCannotPairAcrossTwoDifferentSentences() {
        let page = ["桜が咲きました。", "The cherry blossoms are out.", "空を見て。", "Look at the sky."]
        let opposite = scan(page, .englishAbove)
        XCTAssertEqual(opposite.map(\.front), page)
        XCTAssertTrue(opposite.allSatisfy { $0.back.isEmpty })
        let reverse = [page[1], page[0], page[3], page[2]]
        XCTAssertEqual(scan(reverse).map(\.front), reverse)
        XCTAssertEqual(scan(reverse, .englishAbove), scan(page))
    }

    func testTwoColumnsOnOneBaselineStaySeparateAndLiteralDashSurvives() {
        let page = [block("ここです。", 0, 0.06, 0.24), block("あそこです。", 0, 0.6, 0.30), block("Here.", 1)]
        let rows = ScanLayout.japaneseAbove.pairs(page)
        XCTAssertEqual(rows.map(\.front), ["ここです。", "あそこです。", "Here."])
        XCTAssertFalse(rows.contains(where: \.complete))
        let grade = [block("C-", 0, 0.08, 0.10), block("成績", 0, 0.6, 0.18)]
        XCTAssertEqual(ScanLayout.vocabulary.pairs(grade), [TextPair(front: "C-", back: "成績")])
    }

    func testBareNumberBoxesAndUnevenSpacingCannotStealAnAnswer() {
        let parts = [block("1", 0, 0.02, 0.03), block("歩きます。", 0, 0.12, 0.5),
                     block("2", 1, 0.02, 0.03), block("Run.", 1, 0.12, 0.5)]
        let result = ScanLayout.japaneseAbove.pairs(parts)
        XCTAssertEqual(result.map(\.front), ["1 歩きます。", "2 Run."])
        XCTAssertFalse(result.contains(where: \.complete))
        let text = ["桜が咲きました。", "The cherry blossoms are out.", "空を見て。", "Look at the sky."]
        let y: [CGFloat] = [0.88, 0.79, 0.72, 0.63]
        let blocks = zip(text, y).map { line, origin in
            TextBlock(text: line, box: CGRect(x: 0.1, y: origin, width: 0.65, height: 0.05))
        }
        XCTAssertEqual(ScanLayout.englishAbove.pairs(blocks).map(\.front), text)
        XCTAssertEqual(ScanLayout.japaneseAbove.pairs(blocks).map(\.back), [text[1], text[3]])
    }

    func testNumberAndTimeSplitAcrossBoxesAreKeptInReadingOrder() {
        let blocks = [block("3.", 0, 0.03, 0.05), block("駅で", 0, 0.12, 0.12),
                      block("会おう。", 0, 0.26, 0.2), block("Meet at 7", 1, 0.11, 0.26),
                      block(":", 1, 0.38, 0.02), block("30.", 1, 0.42, 0.10)]
        XCTAssertEqual(ScanLayout.japaneseAbove.pairs(blocks.reversed()), [TextPair(front: "3. 駅で会おう。", back: "Meet at 7:30.")])
    }

    func testMergeRespectsChosenOrderAndWordListRemainsUnchanged() {
        let a = TextPair(front: "Tokyo", back: ""), b = TextPair(front: "東京", back: "")
        XCTAssertEqual(ScanLayout.englishAbove.merge(a, b), TextPair(front: "東京", back: "Tokyo"))
        XCTAssertEqual(ScanLayout.vocabulary.merge(a, b), a.merged(with: b))
        let list = [block("desk - 机", 0), block("city", 1, 0.08, 0.18), block("街", 1, 0.59, 0.12)]
        XCTAssertEqual(ScanLayout.vocabulary.pairs(list), [TextPair(front: "desk", back: "机"), TextPair(front: "city", back: "街")])
    }

    @MainActor
    func testSavingTwoSentencesUsesOneScanAndDoesNotAttachThePage() async throws {
        let store = StudyStore(demo: .home)
        XCTAssertTrue(store.commit { $0 = Book() })
        let rows = scan(["桜が咲きました。", "The cherry blossoms are out.", "空を見て。", "Look at the sky."])
        XCTAssertEqual(rows.map(\.complete), [true, true])
        let cards = rows.map { Card(front: $0.front, back: $0.back) }
        XCTAssertTrue(store.canScan)
        XCTAssertTrue(store.save(cards: cards, to: nil, name: "Spring", emoji: "📸", color: 0, scanned: true))
        let deck = try XCTUnwrap(store.decks.first)
        XCTAssertEqual(deck.cards.map(\.front), rows.map(\.front))
        XCTAssertEqual(deck.cards.map(\.back), rows.map(\.back))
        XCTAssertTrue(deck.cards.allSatisfy { $0.photoID == nil && $0.payload == nil })
        XCTAssertFalse(store.canScan)
        XCTAssertFalse(store.save(cards: cards, to: nil, name: "Repeat", emoji: "📸", color: 0, scanned: true))
        XCTAssertEqual(store.decks.count, 1)
    }
}
