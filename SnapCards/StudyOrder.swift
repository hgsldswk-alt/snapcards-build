import Foundation

extension Presentation {
    static func spacedStudy(_ cards: [Card], _ title: String) -> Presentation {
        .study(StudyOrder.separate(cards), title)
    }
}

enum StudyOrder {
    private struct Cue {
        let front: String
        let back: String

        init(_ card: Card) {
            front = card.front.trimmingCharacters(in: .whitespacesAndNewlines)
            back = card.back.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func conflicts(with other: Cue) -> Bool {
            guard !front.isEmpty, !other.front.isEmpty else { return false }
            return front == other.front || (front == other.back && back == other.front)
        }
    }

    static func separate(_ cards: [Card]) -> [Card] {
        guard cards.count > 2 else { return cards }
        let cues = cards.map(Cue.init)
        var order = Array(cards.indices)
        let reach = 12

        func conflicts(_ i: Int, _ j: Int) -> Bool {
            cues[order[i]].conflicts(with: cues[order[j]])
        }

        func fits(_ source: Int, between left: Int, and right: Int) -> Bool {
            !conflicts(left, source) && !conflicts(source, right) &&
                (source + 1 == order.count || !conflicts(source - 1, source + 1))
        }

        for right in 1..<order.count where conflicts(right - 1, right) {
            let left = right - 1
            let end = min(order.count, right + 1 + reach)
            if let later = ((right + 1)..<end).first(where: { fits($0, between: left, and: right) }) {
                for index in stride(from: later, to: right, by: -1) { order.swapAt(index, index - 1) }
                continue
            }
            if left > 1 {
                let start = max(1, left - reach)
                if let earlier = (start..<left).reversed().first(where: { fits($0, between: left, and: right) }) {
                    for index in earlier..<left { order.swapAt(index, index + 1) }
                    continue
                }
            }

            guard right + 2 < end else { continue }
            for other in (right + 2)..<end {
                guard !conflicts(left, other), !conflicts(other, right + 1),
                      !conflicts(other - 1, right),
                      other + 1 == order.count || !conflicts(right, other + 1) else { continue }
                order.swapAt(right, other)
                break
            }
        }
        return order.map { cards[$0] }
    }
}
