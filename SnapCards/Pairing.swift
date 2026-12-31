import Foundation

struct TextBlock: Equatable {
    let text: String
    let box: CGRect
}

struct TextPair: Equatable {
    var front: String
    var back: String

    var complete: Bool {
        !front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !back.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func merged(with next: TextPair) -> TextPair {
        if back.isEmpty, next.back.isEmpty {
            return TextPair(front: front, back: next.front)
        }
        func joined(_ first: String, _ second: String) -> String {
            [first, second].filter { !$0.isEmpty }.joined(separator: "\n")
        }
        return TextPair(front: joined(front, next.front), back: joined(back, next.back))
    }
}

enum Pairing {
    static func pairs(_ observations: [TextBlock]) -> [TextPair] {
        readingRows(observations).flatMap { split($0) }
    }

    static func readingRows(_ observations: [TextBlock]) -> [[TextBlock]] {
        let lines = observations.compactMap { block -> TextBlock? in
            let text = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : TextBlock(text: text, box: block.box)
        }.sorted {
            if $0.box.midY == $1.box.midY { return $0.box.minX < $1.box.minX }
            return $0.box.midY > $1.box.midY
        }

        var matches: [(a: Int, b: Int, distance: CGFloat)] = []
        for i in lines.indices {
            let a = lines[i].box
            for j in lines.indices.dropFirst(i + 1) {
                let b = lines[j].box
                let distance = a.midY - b.midY
                if distance > a.height { break }
                guard distance <= 0.85 * min(a.height, b.height) else { continue }
                let gap = max(a.minX, b.minX) - min(a.maxX, b.maxX)
                if gap >= -0.1 * min(a.width, b.width) {
                    matches.append((i, j, distance))
                }
            }
        }
        var rows = lines.indices.map { [$0] }
        var owner = Array(lines.indices)
        for match in matches.sorted(by: { $0.distance < $1.distance }) {
            let a = owner[match.a], b = owner[match.b]
            guard a != b else { continue }
            let combined = (rows[a] + rows[b]).sorted()
            let horizontal = combined.sorted { lines[$0].box.minX < lines[$1].box.minX }
            let overlaps = zip(horizontal, horizontal.dropFirst()).contains { first, second in
                let x = lines[first].box, y = lines[second].box
                return x.maxX - y.minX > 0.1 * min(x.width, y.width)
            }
            guard !overlaps, let first = combined.first, let last = combined.last,
                  let height = combined.map({ lines[$0].box.height }).min(),
                  lines[first].box.midY - lines[last].box.midY <= height else { continue }
            rows[a] = horizontal
            rows[b] = []
            for i in horizontal { owner[i] = a }
        }
        return rows.filter { !$0.isEmpty }.sorted {
            ($0.min() ?? 0) < ($1.min() ?? 0)
        }.map { row in
            row.map { lines[$0] }
        }
    }

    private static func split(_ row: [TextBlock]) -> [TextPair] {
        if let only = row.first, row.count == 1 {
            return [delimited(only.text) ?? TextPair(front: only.text, back: "")]
        }
        let texts = row.map(\.text)
        let separate = texts.compactMap(delimited)
        if separate.count == row.count { return separate }
        let joined = texts.joined(separator: " ")
        if let pair = delimited(joined), separate.isEmpty { return [pair] }
        let gaps = row.indices.dropFirst()
        guard let divider = gaps.max(by: { i, j in
            row[i].box.minX - row[i - 1].box.maxX < row[j].box.minX - row[j - 1].box.maxX
        }) else { return [] }
        var front = texts[..<divider].joined(separator: " ")
        var back = texts[divider...].joined(separator: " ")
        for mark in [":", "：", "-", "—", "–"] {
            if front.hasSuffix(mark), front.count > 1,
               mark == ":" || mark == "：" || front.hasSuffix(" " + mark) { front.removeLast() }
            if back.hasPrefix(mark + " ") { back.removeFirst(2) }
        }
        front = front.trimmingCharacters(in: .whitespacesAndNewlines)
        back = back.trimmingCharacters(in: .whitespacesAndNewlines)
        return [TextPair(front: front, back: back)]
    }

    private static func delimited(_ value: String) -> TextPair? {
        let separators = ["\t", " - ", " — ", " – ", "：", ":", "  "]
        let ranges = separators.compactMap { value.range(of: $0) }
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            var pair = TextPair(
                front: String(value[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines),
                back: String(value[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            )
            if value[range] == ":", pair.front.last?.isNumber == true,
               pair.back.first?.isNumber == true { continue }
            if value[range] == "  " || value[range] == "\t" {
                for marker in ["- ", "— ", "– ", ": ", "： "] where pair.back.hasPrefix(marker) {
                    pair.back = String(pair.back.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
                    break
                }
            }
            if pair.complete { return pair }
        }
        return nil
    }
}
