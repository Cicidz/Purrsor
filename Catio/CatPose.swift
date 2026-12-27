import Foundation
import simd

// Local axes are lateral, forward, up. Solve the joints before projecting.
struct CatPose {
    typealias Joint = SIMD3<Double>
    static let reach = 44.0
    let motion: CatMotion
    let time: Double
    // Body yaw used for drawing. For a tap on the body the cat twists toward
    // the viewer before the paw comes up and back into its stance after the tap.
    var yaw: Double {
        guard let aim = motion.swatFacing else { return motion.heading }
        let twist = ease(0, 0.10) - ease(0.40, 0.56)
        return motion.heading + atan2(sin(aim - motion.heading), cos(aim - motion.heading)) * twist
    }

    private var beat: Double { motion.phase * 2 * .pi }
    private var walk: Double { motion.stride }
    var sideWalk: Double { motion.profile * walk }
    var breathing: Double { sin(2.55 * time) * (1 - walk) }
    private var clock: Double { motion.swatTime ?? -1 }

    private func ease(_ start: Double, _ end: Double) -> Double {
        let t = min(1, max(0, (clock - start) / (end - start)))
        return t * t * (3 - 2 * t)
    }

    // Shift weight onto the supporting paw before lifting the other one.
    var lean: Double { ease(0, 0.135) - ease(0.21, 0.315) }
    var raised: Double { ease(0.03, 0.155) - ease(0.22, 0.30) }
    private var extended: Double { ease(0.22, 0.30) - ease(0.36, 0.54) }
    // Keep the striking paw in front through contact and the return.
    var pawVisibility: Double { ease(0.015, 0.115) - ease(0.425, 0.555) }
    var compression: Double { ease(0.235, 0.315) - ease(0.335, 0.515) }
    var impact: Double? { (0.30..<0.485).contains(clock) ? (clock - 0.30) / 0.185 : nil }

    // Settle the belly over the planted legs without pulling the lifted shoulder down.
    var frontLean: Double { lean * min(1, max(0, cos(yaw)) / 0.9) }
    var supportLoad: Double { motion.swatFacing == nil ? 0 : frontLean }
    var belly: Joint {
        (shoulders + rump) * 0.5 + Joint(0, 0, -12 * frontLean)
    }

    var rump: Joint {
        Joint(-1.7 * sin(beat) * walk, -17 - 1.6 * sideWalk - lean * 2 + compression * 3,
              31 - 1.6 * cos(2 * beat - 0.36) * walk + 0.45 * breathing - 5 * compression - 3 * lean)
    }
    var shoulders: Joint {
        Joint(1.75 * sin(beat - 0.3) * walk - motion.pawSide * 5 * lean,
              16 + 2.4 * sideWalk - 5 * lean + 9 * extended,
              34 - 1.9 * cos(2 * beat - 2.85) * walk + breathing + 7 * lean - 8 * compression)
    }
    var head: Joint {
        // The head travels ahead of the chest and bobs less in profile.
        let bob = (1.55 * walk - 0.55 * sideWalk) * cos(2 * beat - 3.5)
        return Joint(4 * motion.headTurn * (1 - lean) + shoulders.x,
              shoulders.y + 9 + 1.85 * sideWalk + (1.6 * walk - sideWalk) * sin(2 * beat),
              56 - 1.55 * sideWalk - bob + breathing + 6 * min(0, cos(yaw))
                + (9 + 11 * min(0, cos(yaw))) * lean - (10 - 5 * max(0, cos(yaw))) * compression)
    }
    var faceAngle: Double {
        yaw + motion.headTurn * (1 - lean) + motion.pawSide * (0.065 * lean + 0.17 * frontLean)
    }
    var tilt: Double {
        0.048 * sin(beat - 0.45) * (walk - sideWalk)
            + 0.055 * sin(yaw) * cos(2 * beat - 0.55) * sideWalk + 0.026 * breathing
            + sin(yaw) * 0.18 * compression + motion.pawSide * (0.215 * lean - 0.04 * frontLean)
    }

    func depth(_ p: Joint) -> Double {
        p.y * cos(yaw) - p.x * sin(yaw)
    }

    func project(_ p: Joint) -> CGPoint {
        CGPoint(x: p.x * cos(yaw) + p.y * sin(yaw),
                y: depth(p) * CatMotion.depthScale - p.z)
    }

    struct Leg {
        let root, bend, ankle, toe: Joint
        let front, striking: Bool
    }

    func leg(side: Double, front: Bool) -> Leg {
        // In profile a forepaw follows the hind paw by a quarter cycle.
        // Ten of the sixteen beats are in contact with the ground.
        let profile = motion.profile
        let phase = (motion.phase + (side > 0 ? 0.5 : 0) + (front ? 0.79 - 0.04 * profile : 0))
            .truncatingRemainder(dividingBy: 1)
        let stance = 0.5 + 0.125 * profile
        let swing = max(0, (phase - stance) / (1 - stance))
        let arc = pow(sin(.pi * swing), 2)
        let lift = arc * walk
        let step = 0.5 * stance - phase + swing * swing * (3 - 2 * swing)
        let travel = step * motion.strideLength * walk
        let wristCurl = front ? 1.2 * arc * sideWalk : 0
        // Lift promptly after push-off and float under the belly. The squared
        // sine keeps vertical speed zero at both ends of the swing.
        let hindArch = 0.25 + 7.2 * (1 - arc) + 1.5 * (0.5 - swing)
        let clearance = front ? 10 - 2 * profile : 8 + profile * hindArch
        let base = front ? 19 + 3 * sideWalk : -17 + 0.4 * sideWalk
        var root = (front ? shoulders : rump) + Joint(side * 9, (0.22 - 0.18 * profile) * travel, 0)
        var toe = Joint(side * (11.5 - 4 * sideWalk + 1.4 * lift),
                        base + travel - wristCurl, 5.8 + clearance * lift)
        if front {
            toe.y += side * 3 * sin(2 * motion.heading) * (1 - walk)
        }
        // Tuck the far hind foot beneath the belly as the body leans.
        if !front && side != motion.pawSide { toe.z += 6 * lean }
        let striking = front && side == motion.pawSide && motion.swatTime != nil
        if !striking && motion.swatFacing != nil {
            // Planted paws stay on the floor while the body twists above them.
            let d = min(0.65, max(-0.65, atan2(sin(motion.heading - yaw), cos(motion.heading - yaw))))
            toe = Joint(toe.x * cos(d) + toe.y * sin(d), toe.y * cos(d) - toe.x * sin(d), toe.z)
        }
        if front && !striking && supportLoad > 0 {
            // Bring the loaded shoulder above the toes without sliding the planted foot.
            let shift = (project(toe).x - project(root).x) * 0.58 * supportLoad
            root += Joint(cos(yaw), sin(yaw), 0) * shift
        }
        if striking {
            let profile = abs(sin(yaw))
            // Lift out to the side, then sweep forward into the tap.
            let forward = pow(profile, 4)
            // A straight-on swat must pass below the eyes as the paw comes forward.
            let faceOn = max(0, 1 - profile / 0.43) * max(0, cos(yaw))
            root.x += side * 6 * raised
            root.z += (3 - 6 * faceOn) * raised
            let up = Joint(side * (39 - 23 * forward), 5 + 34 * forward,
                           61.5 - 18.5 * forward - 12 * faceOn)
            let hit = Joint(side * 4, Self.reach, 5.8)
            toe += (up - toe) * raised + (hit - toe) * extended
            // Arc outside the rib cage even when the up and hit weights sum to one.
            toe.x += side * (10 - 6 * forward) * sin(.pi * raised)
            toe.z += 4 * (ease(0.36, 0.425) - ease(0.425, 0.54))
        }

        // Keep the wrist loose as the toes clear the ground, then unfold to land.
        let ankle = toe + Joint(0, -4 + 5 * lift, 2.2 + 4 * lift)
        let axis = ankle - root
        let direction = simd_normalize(axis)
        let curl = striking ? raised : 0
        let pole = Joint(0.2 * side, front ? -1 + curl : 1, -curl)
        let normal = simd_normalize(pole - simd_dot(pole, direction) * direction)
        // Equal-length two-link IK. The line from root to wrist bisects the bend.
        let radius = sqrt(max(0, 19.5 * 19.5 - simd_length_squared(axis) * 0.25))
        let bend = (ankle + root) * 0.5 + normal * radius
        return Leg(root: root, bend: bend, ankle: ankle, toe: toe, front: front, striking: striking)
    }

    // Each projected tail link starts at the previous link's tip. The turn and
    // the stride travel down the chain with different delays.
    var tail: [CGPoint] {
        var root = project(rump + Joint(0, -10, 1))
        let front = pow(max(0, cos(yaw)), 4)
        // When seen end-on the tail rises along the spine. A small delayed
        // sideways sway keeps it visible over the back as the hips turn.
        let endOn = pow(cos(yaw), 6)
        let back = pow(max(0, -cos(yaw)), 2)
        let side = motion.tailSide * front * (1 - front)
        root.x += 7 * side
        root.y += 4 * front - 5 * back
        var joints = [root]
        let lag = atan2(sin(motion.tailHeading - motion.heading), cos(motion.tailHeading - motion.heading))
        // During the lift the tail sweeps behind the back.
        let turn = motion.swatFacing == nil ? 0 : max(0, cos(yaw))
        let tuck = (ease(0.045, 0.15) - ease(0.30, 0.44)) * turn
        // Lower the tip before it passes behind the ears. Keep it low through impact.
        let dip = (ease(0.018, 0.105) - ease(0.36, 0.49)) * turn
        // In profile the tail swings through depth once per stride. Its
        // projected length also dips a little on each weight transfer.
        let strideSwing = sin(yaw) * sin(beat + 0.55)
        let length = 6.1 - 0.55 * front - 0.85 * back
            - sideWalk * (0.91 - 0.49 * strideSwing + 0.12 * sin(2 * beat))
        for index in 0..<12 {
            let u = (Double(index) + 0.5) / 12
            let angle = yaw + lag * u * u
            let direction = -sin(angle) + side + 0.38 * endOn * sin(time * 2.3 + 0.8 - u)
            let curl = sin(time * 3.35 - 2.9 * u) + 0.38 * sin(time * 5.1 - 3.4 * u)
            let swing = 0.23 * walk * sin(beat - 3.2 * u)
            let flick = 0.43 * (extended - 0.70 * raised) * u
            let arc = 0.55 + 1.66 * u - (0.50 * endOn + 0.18 * front) * (1 - u)
            let freePitch = arc + (swing + 0.27 * curl * u + flick) * (1 - 0.46 * endOn)
            // Keep the base steady and let the tip trail the hips.
            let wave = (0.04 + 0.19 * u) * cos(2 * beat + 0.95 - 1.25 * u)
            let stepPitch = 0.65 + 1.37 * u + 0.035 * sin(yaw) * sin(beat + 0.35) + wave
            let pitch = freePitch + sideWalk * (stepPitch - freePitch)
            root.x += length * cos(pitch) * direction
            root.y -= length * sin(pitch)
            joints.append(CGPoint(x: root.x * (1 - tuck), y: root.y + 54 * dip * u))
        }
        return joints
    }
}
