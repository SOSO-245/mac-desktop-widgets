// Link with libDeskCore.a and libToolboxKit.a from build.py --module Core.
import DeskCore
import Foundation

@main enum WaterMotionTests {
    static func main() {
        let water = DeskSchedule.water(paused: false)
        precondition(water.drawingInterval(economy: true) == 1/30.0)
        precondition(water.drawingInterval(economy: false) == 1/30.0)
        for economy in [true, false] {
            precondition(DeskSchedule.water(paused: true).drawingInterval(economy: economy) == nil)
        }
        let other = DeskSchedule.animation(minimumInterval: 1/30)
        precondition(other.drawingInterval(economy: true) == nil)
        precondition(other.drawingInterval(economy: false) == 1/15.0)

        for width in [134.0, 314.0] {
            for anchor in [0.0, 0.16, 0.50, 0.84, 1.0] {
                for reversed in [true, false] {
                    let center = min(width - 20, max(20, anchor * width))
                    var low = width, high = 0.0
                    var previous: Double?
                    var directions = Set<Double>()
                    for frame in 0...103 {
                        let t = 800_000_000 + Double(frame)/8
                        let duck = DeskWaterMotion.swim(anchor: anchor, previousAnchor: anchor,
                                                       width: width, time: t, reversed: reversed)
                        let x = duck.position * width
                        precondition(x >= 20 - 1e-8 && x <= width - 20 + 1e-8)
                        precondition(abs(x - center) <= 10 + 1e-8)
                        if let previous {
                            let delta = x - previous
                            precondition(abs(delta) < 1.3)
                            if abs(delta) > 0.08 { precondition(duck.facing * delta > 0) }
                        }
                        low = min(low, x)
                        high = max(high, x)
                        directions.insert(duck.facing)
                        previous = x
                    }
                    precondition(directions == [-1, 1] && high - low > 7)
                    if anchor == 0.5 { precondition(low < center - 7 && high > center + 7) }
                }
            }
        }
        let narrow = DeskWaterMotion.swim(anchor: 1, previousAnchor: 0, width: 24, time: 1, reversed: false)
        precondition(narrow.position == 0.5)
        for previous in [0.4, 0.6] {
            let changed = DeskWaterMotion.swim(anchor: 0.5, previousAnchor: previous,
                                              width: 314, time: 1, reversed: true)
            precondition(changed.facing == (previous < 0.5 ? 1 : -1))
        }
        let wave = DeskWaterMotion.ripple(distance: 4, time: 1)
        precondition(abs(wave - DeskWaterMotion.ripple(distance: 4, time: 2)) > 0.1)
        precondition(wave == DeskWaterMotion.ripple(distance: -4, time: 1))
        precondition(DeskWaterMotion.ripple(distance: 4, time: 0) == 0)
        precondition(DeskWaterMotion.ripple(distance: 28, time: 1) == 0)
        precondition(DeskWaterMotion.ripple(distance: -80, time: 1) == 0)
        print("Water motion passed: constant values, edges, facing, wake, interval and pause policies")
    }
}
