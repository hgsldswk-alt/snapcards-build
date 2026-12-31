import Foundation

struct StudyMotion {
    struct Pose: Equatable {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var tilt: Double = 0
        var scale: CGFloat = 1
    }

    struct Frame {
        let top: Pose
        let below: Pose
        var lift: CGFloat = 0
        var finished = false
    }

    let started: Date
    let release: CGFloat
    let grade: Grade?

    var duration: TimeInterval { grade == nil ? 0.26 : 0.38 }

    static func grade(for translation: CGSize) -> Grade? {
        guard abs(translation.width) > max(75, abs(translation.height) * 1.5) else { return nil }
        return translation.width < 0 ? .again : .good
    }

    static func shadowWidth(degrees: Double) -> CGFloat {
        0.10 + 0.84 * CGFloat(abs(cos(degrees * .pi / 180)))
    }

    private static func lean(_ distance: CGFloat) -> CGFloat {
        max(-1, min(1, distance / 120))
    }

    private static func underCard(turn: CGFloat, lift: CGFloat) -> Pose {
        let rest = 1 - lift
        return Pose(x: -5 * turn * rest, y: 12 * abs(turn) * rest,
                    tilt: -2.5 * Double(turn * rest), scale: 1 - 0.07 * rest)
    }

    static func dragging(_ distance: CGFloat) -> Frame {
        Frame(top: Pose(x: distance * 0.40, tilt: Double(distance / 28)),
              below: underCard(turn: lean(distance), lift: 0))
    }

    func frame(at date: Date, viewportWidth: CGFloat) -> Frame {
        let done = date >= started.addingTimeInterval(duration)
        let t: CGFloat = done ? 1 : CGFloat(max(0, date.timeIntervalSince(started) / duration))
        guard let grade else {
            let remaining = (1 - t) * (1 - t) * (1 - 2 * t)
            var frame = Self.dragging(release * remaining)
            frame.finished = done
            return frame
        }

        let start = Self.dragging(release)
        let direction: CGFloat = grade.recalled ? 1 : -1
        let travel = min(1, t / 0.80)
        let slide = travel * (0.58 + 0.42 * travel)
        let end = direction * max(viewportWidth + 80, abs(start.top.x) + 80)
        let top = Pose(x: start.top.x + (end - start.top.x) * slide,
                       y: travel * (64 * travel - 48),
                       tilt: start.top.tilt + (14 * Double(direction) - start.top.tilt) * Double(travel))

        let reveal = min(1, t / 0.30)
        let lean = Self.lean(release)
        let turn = lean + (direction - lean) * reveal
        let lift = Self.smoothStep((t - 0.18) / 0.82)
        let below = Self.underCard(turn: turn, lift: lift)
        return Frame(top: top, below: below, lift: lift, finished: done)
    }

    private static func smoothStep(_ value: CGFloat) -> CGFloat {
        let t = max(0, min(1, value))
        return t * t * (3 - 2 * t)
    }
}
