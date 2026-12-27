import Foundation
import simd

/// Screen units relative to the ground beneath the cat. Each link stores
/// xy, camera depth and radius. Shared by the iOS view and offscreen tests.
struct InkFrame {
    typealias Row = SIMD4<Float>
    let rows: [Row]

    init(_ p: CatPose) {
        func node(_ q: CatPose.Joint, _ radius: Double) -> Row {
            let v = p.project(q)
            return Row(Float(v.x), Float(v.y), Float(p.depth(q) + q.z * 0.54), Float(radius))
        }
        let angle = p.faceAngle
        let eyes = max(p.raised, min(1, abs(p.time.truncatingRemainder(dividingBy: 4.8) - 2.4) / 0.115))
        let lean = p.frontLean
        var data = [
            node(p.rump, 16.5 + 1.2 * p.compression),
            node(p.shoulders, 16.4),
            node(p.head, 24.8 + lean * 1.6),
            Row(Float(sin(angle)), Float(cos(angle)), Float(sin(p.tilt)), Float(cos(p.tilt))),
            Row(Float(eyes * (1 - 0.42 * p.compression)), Float(lean), Float(p.raised), Float(p.impact ?? -1)),
            Row(Float(sin(p.yaw)), Float(cos(p.yaw)), Float(p.sideWalk), Float(p.pawVisibility))
        ]
        // Keep the projected back almost level in profile. Shorten the
        // hindquarter without changing the stride or the timing of contact.
        let walk = Float(p.sideWalk)
        let forward = Float(sin(p.yaw))
        data[0].x += 4.0 * forward * walk
        data[0].y += (-30.0 - data[0].y) * 0.54 * walk
        data[1].y += (-31.0 - data[1].y) * 0.62 * walk
        data[2].y += 2.55 * walk
        // A quadratic centreline through each limb keeps the elbow inside
        // the silhouette, even when IK folds the wrist sharply under the body.
        for side in [-1.0, 1.0] {
            for front in [false, true] {
                let leg = p.leg(side: side, front: front)
                let swing = leg.striking ? p.raised : 0
                let load = front && !leg.striking ? p.supportLoad : 0
                let lift = min(1, max(0, (leg.toe.z - 5.8) / 8))
                let radius = 6.8 + 0.7 * p.sideWalk - 0.75 * lift + 0.6 * swing
                var a = node(leg.root, front ? 9.4 : 11.4)
                var b = node(leg.toe, radius)
                if !front {
                    a.x += 4.0 * forward * walk
                    b.x += 2.2 * forward * walk
                }
                if !front && side != p.motion.pawSide {
                    b.y -= Float(6 * p.supportLoad)
                }
                a.x -= Float(6 * side * swing * lean)
                a.y += Float(3 * swing * lean)
                a.x += (b.x - a.x) * Float(0.56 * load)
                let bend = node(leg.bend, 0)
                var control = (a + b) * 0.5
                control += (bend - control) * Float((front ? 0.22 : 0.32) * (1 - load))
                control.y += Float(6 * swing)
                control.x -= Float(2 * side * swing)
                control.w = Float(leg.striking ? p.pawVisibility : 0)
                data += [a, control, b]
            }
        }
        // Midpoint subdivision smooths the delayed tail without changing its endpoints.
        let chain = p.tail
        var tail = [chain[0]]
        for i in 1..<(chain.count - 1) {
            let a = chain[i - 1], b = chain[i], c = chain[i + 1]
            tail.append(CGPoint(x: (a.x+b.x)/2, y: (a.y+b.y)/2))
            tail.append(CGPoint(x: (a.x+6*b.x+c.x)/8, y: (a.y+6*b.y+c.y)/8))
        }
        tail.append(chain[chain.count - 1])
        for (i, v) in tail.enumerated() {
            let u = Float(i) / Float(tail.count - 1)
            data.append(Row(Float(v.x) + 4.0 * forward * walk, Float(v.y), data[0].z - 12 * data[5].y, 2.05 + 3.15 * (1-u) * (1-u)))
        }
        precondition(data.count == 42)
        rows = data
    }
}
