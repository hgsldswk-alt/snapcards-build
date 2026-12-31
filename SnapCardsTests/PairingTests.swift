import Foundation
import XCTest
@testable import SnapCards

final class PairingTests: XCTestCase {
    private func block(_ value: String, _ x: CGFloat = 0.1, _ y: CGFloat = 0.8) -> TextBlock {
        TextBlock(text: value, box: CGRect(x: x, y: y, width: 0.12, height: 0.04))
    }

    func testColumnsAreSortedByPositionInsteadOfObservationOrder() {
        let result = Pairing.pairs([
            block("猫", 0.7, 0.51), block("dog"), block("cat", 0.11, 0.5), block("犬", 0.66, 0.79)
        ])
        XCTAssertEqual(result, [TextPair(front: "dog", back: "犬"), TextPair(front: "cat", back: "猫")])
    }

    func testDelimitersAndWhitespace() {
        for mark in [" - ", "\t", "：", ":", "  ", " — "] {
            let text = "  check-in" + mark + "登记：入住  "
            XCTAssertEqual(Pairing.pairs([block(text)]), [TextPair(front: "check-in", back: "登记：入住")])
        }
    }

    func testKeepSingleLinesForEditing() {
        XCTAssertEqual(Pairing.pairs([block(" \t ")]), [])
        let result = Pairing.pairs([block("ice-cream")])
        XCTAssertEqual(result, [TextPair(front: "ice-cream", back: "")])
        XCTAssertEqual(result.first?.complete, false)
        XCTAssertFalse(TextPair(front: "\t", back: "abc").complete)
    }

    func testSpacingNearSeparatorAndLiteralPunctuation() {
        for mark in ["  -  ", "  ：  ", "  ", "\t— "] {
            XCTAssertEqual(Pairing.pairs([block("cat" + mark + "猫：动物")]),
                           [TextPair(front: "cat", back: "猫：动物")])
        }
        XCTAssertEqual(Pairing.pairs([block("temperature  -5")]), [TextPair(front: "temperature", back: "-5")])
    }

    func testMissingCellDoesNotShiftLowerRows() {
        let result = Pairing.pairs([
            block("A", 0.1, 0.9), block("一", 0.65, 0.89),
            block("B", 0.1, 0.8),
            block("C", 0.1, 0.75), block("三", 0.65, 0.77),
            block("四", 0.65, 0.62)
        ])
        XCTAssertEqual(result, [
            TextPair(front: "A", back: "一"), TextPair(front: "B", back: ""),
            TextPair(front: "C", back: "三"), TextPair(front: "四", back: "")
        ])
    }

    func testFragmentedWordsAndSigns() {
        let result = Pairing.pairs([
            block("New"), block("York", 0.24), block("纽约", 0.65),
            block("work", 0.1, 0.5), block("-", 0.36, 0.5), block("工作", 0.67, 0.5)
        ])
        XCTAssertEqual(result, [TextPair(front: "New York", back: "纽约"), TextPair(front: "work", back: "工作")])
    }

    func testMergeTwoLoneLinesOrTwoRowsPreservesContent() {
        let single = TextPair(front: "ask", back: "")
        XCTAssertEqual(single.merged(with: TextPair(front: "问", back: "")), TextPair(front: "ask", back: "问"))
        let first = TextPair(front: "get", back: "得到")
        let next = TextPair(front: "give", back: "给予")
        XCTAssertEqual(first.merged(with: next), TextPair(front: "get\ngive", back: "得到\n给予"))
    }
}
