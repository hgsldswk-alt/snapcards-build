import Foundation

enum ScanLayout: String, CaseIterable {
    case vocabulary, japaneseAbove, englishAbove

    func pairs(_ blocks: [TextBlock]) -> [TextPair] {
        if self == .vocabulary { return Pairing.pairs(blocks) }
        let rows = Pairing.readingRows(blocks).flatMap(SentenceLine.lines)
        var output: [TextPair] = []
        var index = 0
        var precedingOrphan: SentenceLine?
        while index < rows.count {
            let top = rows[index]
            if index + 1 < rows.count, top.matches(rows[index + 1], order: self),
               !top.ambiguous(after: precedingOrphan, before: rows[index + 1], order: self) {
                let bottom = rows[index + 1]
                let jp = self == .japaneseAbove ? top : bottom
                let en = self == .japaneseAbove ? bottom : top
                output.append(TextPair(front: jp.text, back: en.text))
                precedingOrphan = nil
                index += 2
            } else {
                output.append(TextPair(front: top.text, back: ""))
                precedingOrphan = top
                index += 1
            }
        }
        return output
    }

    func merge(_ first: TextPair, _ next: TextPair) -> TextPair {
        guard self != .vocabulary, let a = first.onlySide, let b = next.onlySide else {
            return first.merged(with: next)
        }
        let swap = self == .englishAbove
        return TextPair(front: swap ? b : a, back: swap ? a : b)
    }
}

private extension TextPair {
    var onlySide: String? {
        guard front.isEmpty != back.isEmpty else { return nil }
        return front.isEmpty ? back : front
    }
}

private struct SentenceLine {
    private enum Language { case japanese, english, unknown }
    let text: String
    private let box: CGRect
    private let language: Language
    private let number: Int?

    static func lines(_ row: [TextBlock]) -> [Self] {
        let separated = zip(row, row.dropFirst()).contains { lhs, rhs in
            let space = rhs.box.minX - lhs.box.maxX
            return space > 2.2 * max(lhs.box.height, rhs.box.height) && !isNumberOnly(lhs.text)
        }
        if separated { return row.compactMap { Self([$0], uncertain: true) } }
        return Self(row).map { [$0] } ?? []
    }

    private init?(_ fragments: [TextBlock], uncertain: Bool = false) {
        guard let first = fragments.first else { return nil }
        var bounds = first.box
        var value = first.text
        for item in fragments.dropFirst() {
            bounds = bounds.union(item.box)
            if Self.needsSpace(after: value, before: item.text) { value.append(" ") }
            value += item.text
        }
        box = bounds
        text = value
        language = uncertain ? .unknown : Self.classify(value)
        if fragments.count > 1, Self.isNumberOnly(first.text) {
            number = Self.numberValue(first.text.filter { $0.isNumber })
        } else {
            number = Self.leadingNumber(value)
        }
    }

    func matches(_ next: Self, order: ScanLayout) -> Bool {
        let japaneseFirst = order == .japaneseAbove
        guard language == (japaneseFirst ? .japanese : .english),
              next.language == (japaneseFirst ? .english : .japanese),
              next.number == nil || next.number == number else { return false }
        let height = min(box.height, next.box.height)
        let gap = box.minY - next.box.maxY
        let sharedWidth = min(box.maxX, next.box.maxX) - max(box.minX, next.box.minX)
        return height > 0 && max(box.height, next.box.height) <= height * 2.2 &&
            gap >= -height * 0.25 && gap <= height * 1.65 &&
            sharedWidth > 0.35 * min(box.width, next.box.width)
    }

    func ambiguous(after orphan: Self?, before next: Self, order: ScanLayout) -> Bool {
        guard let orphan, number == nil || number != next.number else { return false }
        return orphan.matches(self, order: order == .japaneseAbove ? .englishAbove : .japaneseAbove)
    }

    private static func isNumberOnly(_ value: String) -> Bool {
        let number = value.trimmingCharacters(in: CharacterSet(charactersIn: "（([【.．、)）]】 "))
        return numberValue(number) != nil
    }

    private static func numberValue(_ digits: String) -> Int? {
        guard (1...4).contains(digits.count) else { return nil }
        var result = 0
        for character in digits {
            guard let digit = character.wholeNumberValue, (0...9).contains(digit) else { return nil }
            result = result * 10 + digit
        }
        return result
    }

    private static func leadingNumber(_ value: String) -> Int? {
        let start = value.drop(while: { "（([【".contains($0) })
        let digits = start.prefix(while: { $0.isNumber && $0.wholeNumberValue != nil })
        guard (1...4).contains(digits.count), let mark = start.dropFirst(digits.count).first,
              mark.isWhitespace || ".．、)）]】".contains(mark) else { return nil }
        return numberValue(String(digits))
    }

    private static func classify(_ value: String) -> Language {
        var kana = false, han = false, latin = 0
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x3041...0x3096, 0x30A1...0x30FA, 0xFF66...0xFF9D: kana = true
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF: han = true
            case 65...90, 97...122, 0xFF21...0xFF3A, 0xFF41...0xFF5A: latin += 1
            default: break
            }
        }
        let end = value.reversed().first { !"」』”’\"'）)]】 ".contains($0) }
        guard let end, ".?!。？！…".contains(end) else { return .unknown }
        if kana { return .japanese }
        return !han && latin >= 2 ? .english : .unknown
    }

    private static func needsSpace(after previous: String, before next: String) -> Bool {
        guard let first = next.first, let last = previous.last else { return false }
        if "、。，,.?!？！:：;；」』”’）)]".contains(first) || "（([「『‘“'’-".contains(last) { return false }
        if first.isNumber && ":：".contains(last) && previous.dropLast().last?.isNumber == true { return false }
        if previous.count <= 6 && isNumberOnly(previous) { return true }
        return last.isASCII && first.isASCII
    }
}
