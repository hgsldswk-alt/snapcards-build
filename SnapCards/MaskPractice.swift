import CoreGraphics
import Foundation

struct MaskPractice {
    struct Item: Identifiable, Equatable {
        let number: Int
        let box: PhotoMask
        var id: UUID { box.id }

        func cropRect(in pixels: CGSize) -> CGRect? {
            guard pixels.width.isFinite, pixels.height.isFinite,
                  pixels.width >= 1, pixels.height >= 1 else { return nil }
            let rect = box.frame(in: pixels).integral.intersection(CGRect(origin: .zero, size: pixels))
            return rect.isEmpty ? nil : rect
        }
    }

    private(set) var queue: [Item]
    private(set) var index = 0
    private(set) var revealed = false
    private(set) var token = UUID()
    private var missed: [Item] = []

    init(_ regions: [PhotoMask]) {
        let items: [Item] = regions.enumerated().map { Item(number: $0.offset + 1, box: $0.element) }
        let sorted: [Item] = items.sorted { (a: Item, b: Item) -> Bool in
            if a.box.top == b.box.top { return a.number < b.number }
            return a.box.top < b.box.top
        }
        var result = [Item]()
        var start = 0
        while start < sorted.count {
            let first = sorted[start].box
            let tolerance = min(0.025, (first.bottom - first.top) * 0.4)
            var end = start + 1
            while end < sorted.count && sorted[end].box.top - first.top <= tolerance { end += 1 }
            let row: [Item] = sorted[start..<end].sorted { (a: Item, b: Item) -> Bool in
                if a.box.left == b.box.left { return a.number < b.number }
                return a.box.left < b.box.left
            }
            result += row
            start = end
        }
        queue = result
    }

    var current: Item? { queue.indices.contains(index) ? queue[index] : nil }
    var retryCount: Int { missed.count }
    var remembered: Int { index - missed.count }

    func canClose(_ turn: UUID) -> Bool { turn == token }

    func close(_ turn: UUID, session: UUID, presented: inout UUID?) {
        guard canClose(turn), session == presented else { return }
        presented = nil
    }

    mutating func reveal(_ turn: UUID) {
        guard turn == token, current != nil, !revealed else { return }
        revealed = true
    }

    mutating func rate(_ turn: UUID, again: Bool) {
        guard turn == token, revealed, let item = current else { return }
        if again { missed.append(item) }
        index += 1
        conceal()
    }

    mutating func retry(_ turn: UUID) {
        guard turn == token, current == nil, !missed.isEmpty else { return }
        queue = missed
        missed = []
        index = 0
        conceal()
    }

    mutating func conceal() {
        revealed = false
        token = UUID()
    }
}
