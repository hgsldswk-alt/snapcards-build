import Foundation

struct ScanMotion {
    struct PhotoPose {
        let frame: CGRect
        let imageSize: CGSize
        let radius: CGFloat
    }

    struct RowPose: Equatable {
        let angle: Double
        let offset: CGFloat
        let opacity: Double
    }

    static let travel: TimeInterval = 0.36
    private static let unfolding: TimeInterval = 0.22
    private static let stagger: TimeInterval = 0.024
    private static let lastStaggeredIndex = 15

    private let reviewing: Bool
    private let time: TimeInterval

    init(reviewing: Bool, elapsed: TimeInterval?, reduceMotion: Bool) {
        self.reviewing = reviewing
        time = reduceMotion ? .infinity : max(0, elapsed ?? .infinity)
    }

    var movingPhoto: Bool { time < Self.travel }

    var position: CGFloat {
        let fraction = min(time / Self.travel, 1)
        let eased = fraction * fraction * (3 - 2 * fraction)
        return CGFloat(reviewing ? eased : 1 - eased)
    }

    func photo(_ original: CGSize, finder: CGRect, thumbnail: CGRect) -> PhotoPose {
        let t = position
        let top = max(-thumbnail.height, thumbnail.minY)
        let frame = CGRect(x: finder.minX + (thumbnail.minX - finder.minX) * t,
                           y: finder.minY + (top - finder.minY) * t,
                           width: finder.width + (thumbnail.width - finder.width) * t,
                           height: finder.height + (thumbnail.height - finder.height) * t)

        let w = max(1, original.width), h = max(1, original.height)
        let fit = min(finder.width / w, finder.height / h)
        let fill = max(thumbnail.width / w, thumbnail.height / h)
        let scale = fit + (fill - fit) * t
        return PhotoPose(frame: frame, imageSize: CGSize(width: w * scale, height: h * scale), radius: 18 - 9 * t)
    }

    private func rowStart(_ index: Int) -> TimeInterval {
        Self.travel + Double(min(index, Self.lastStaggeredIndex)) * Self.stagger
    }

    func row(_ index: Int) -> RowPose {
        let t = reviewing ? min(1, max(0, (time - rowStart(index)) / Self.unfolding)) : 1
        let folded = (1 - t) * (1 - t) * (1 - t)
        return RowPose(angle: -78 * folded, offset: -12 * CGFloat(folded), opacity: min(1, 3 * (1 - folded)))
    }

    func finished(rowCount: Int) -> Bool {
        guard reviewing, rowCount > 0 else { return !movingPhoto }
        return time >= rowStart(rowCount - 1) + Self.unfolding
    }
}
