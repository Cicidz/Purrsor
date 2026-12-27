import Foundation
import simd

enum CatioStyle: String, CaseIterable {
    case black, doubao, tiaotiao, xiongxiong
}

// Desktop inputs drive the shared Catio skeleton. Y grows down in pose space.
struct CatMotion {
    var roll: RollMotion?
    var runBlend=0.0, settle=0.0
    var turn: RestTurn?
    var seatTime: Double?
    var resting: SIMD2<Double>?
    var loadAge: Double?
    var yarnPull=0.0, yarnTravel=0.0, release=0.0
    var dragPull=0.0, dragTime=0.0
    static let dragStrideLength=44.0
    var dragTravel=SIMD2<Double>.zero
    var dragStride=0.0, dragPause=0.0
    static let depthScale = 0.54
    var heading = -0.84, headTurn = 0.0, tailHeading = -0.84, tailSide = 1.0
    // Retain the side of entry across the ±π seam, including a stop or tap.
    var rearTailSide: Double?
    var phase = 0.0, stride = 0.0, pawSide = 1.0
    var swatFacing: Double?, swatTime: Double?
    // A real press starts partway into the lift. Menu previews use the full clip.
    var liveTap=false
    var impactAge:Double?
    var tapOrigin: InkFrame?
    static let liftPhase=0.155
    static let dragRiseDuration=0.08
    var profile: Double { pow(sin(heading), 4) }
    var strideLength: Double { 86 - 37.2 * profile }
    static let boundLength = 126.0
    var tapHandoff: (point: CGPoint, elapsed: Double)?
    var groundAnchor: CGPoint {
        let ground=CGPoint(x:sin(heading)*(44+6*dragPull),y:cos(heading)*25+7-12*dragPull)
        guard let from=tapHandoff else { return ground }
        let t=ease(from.elapsed/0.15)
        return CGPoint(x:from.point.x+(ground.x-from.point.x)*t,
                       y:from.point.y+(ground.y-from.point.y)*t)
    }
}

enum Act: String, CaseIterable {
    case idle = "站立", walk = "散步", run = "快跑", sit = "坐下", load = "加载"
    case lie = "趴下", sleep = "睡觉", wake = "醒来"
    case left = "左键拍爪", right = "右键拍爪", both = "双爪"
    case spin = "转圈跌倒", purr = "呼噜转身", stretch = "伸懒腰", meow = "喵", roll = "打滚"
    case yarn = "拖毛线球"
    var duration: Double {
        switch self {
        case .walk: return 0.72
        case .run: return 0.44
        case .left,.right: return 0.42
        case .both: return 0.52
        case .spin,.sleep: return 3.6
        case .purr: return 2.6
        case .stretch,.wake: return 2.8
        case .lie: return 2.1
        case .meow: return 1.1
        case .roll: return 0.64
        case .load: return 3.2
        default: return 4
        }
    }
    var isTap: Bool { self == .left || self == .right || self == .both }

    // Normalized body descent, shared by live input and offline previews.
    func recline(at age: Double) -> Double {
        let u=age/duration
        switch self {
        case .lie: return min(1,max(0,(31*u-11)/10))
        case .wake: return min(1,max(0,(16-41*u)/7))
        case .sleep: return 1
        default: return 0
        }
    }
}

func ease(_ x: Double) -> Double {
    let u = min(1,max(0,x))
    return u*u*(3-2*u)
}

// The hotspot projects onto an ellipse. Sample its arc length once per
// stop so equal times cover equal distances, including through a turn.
struct RestTurn {
    let from: Double
    let arc: Double
    var elapsed = 0.0
    private let distances: [Double]
    let duration: Double
    var active: Bool { elapsed < duration }

    init?(from angle: Double, room: CGRect) {
        func distance(_ a: Double) -> Double { atan2(sin(a-angle),cos(a-angle)) }
        func spill(_ a: Double) -> Double {
            let x = -44*sin(a), y = 25*cos(a)+7
            return hypot(max(0,room.minX-x,x-room.maxX), max(0,room.minY-y,y-room.maxY))
        }
        if (-1.35 ... -0.5).contains(angle) && spill(angle)<1 { return nil }
        var best=Double.infinity, target=angle
        // Prefer the near end of the comfortable range. Near a screen
        // edge, consider a mirrored stance so the body can stay in view.
        for sign in [-1.0,1.0] {
            for i in 0...10 {
                let a=sign*(0.76+0.036*Double(i))
                let score=abs(distance(a))+0.18*spill(a)+(sign>0 ? 3.2 : 0)
                if score<best { best=score; target=a }
            }
        }
        let d=distance(target)
        guard abs(d)>0.25 else { return nil }
        from=angle
        arc=d
        var lengths=[0.0]
        var length=0.0
        let increment=d/96
        for k in 0..<96 {
            let a=angle+(Double(k)+0.5)*increment
            length += hypot(44*cos(a),25*sin(a))*abs(increment)
            lengths.append(length)
        }
        distances=lengths
        duration=max(0.32,length/72)
    }

    func angle(at time: Double) -> Double {
        if time<=0 { return from }
        if time>=duration { return from+arc }
        let last=distances.count-1
        let target=distances[last]*time/duration
        var lo=0, hi=last
        while hi-lo>1 {
            let mid=(lo+hi)/2
            if distances[mid]<target { lo=mid } else { hi=mid }
        }
        let fraction=(target-distances[lo])/(distances[hi]-distances[lo])
        return from+arc*(Double(lo)+fraction)/Double(last)
    }

    // Move alternating diagonal pairs between footprints in screen space.
    // Each planted paw stays at its old footprint while the body passes it.
    func step(_ rows: inout [InkFrame.Row]) {
        let n=max(3,Int((duration/0.128).rounded()))
        let phase=min(1,elapsed/duration)*Double(n)
        let current=angle(at:elapsed)
        var weight=0.0
        for i in [6,9,12,15] {
            let fore=i==9 || i==15
            let side:Double=i<12 ? -1 : 1
            let pair=((i==6 || i==15) == (arc>0)) ? 0 : 1
            let index=2*floor((phase-Double(pair))/2)+Double(pair)
            let progress=min(1,max(0,phase-index))
            let a=index<=1 ? from : angle(at:(index-0.5)*duration/Double(n))
            let b=index<0 ? from : (index>=Double(n-2) ? from+arc : angle(at:(index+1.5)*duration/Double(n)))
            func footprint(_ yaw: Double) -> SIMD2<Double> {
                let along=(fore ? 19+side*3*sin(2*yaw) : -17)
                let depth=along*cos(yaw)-side*11.5*sin(yaw)
                return SIMD2(side*11.5*cos(yaw)+(along-44)*sin(yaw),
                             depth*CatMotion.depthScale-25*cos(yaw))
            }
            let travel = footprint(b)-footprint(a)
            let delta = footprint(a)+travel*ease(progress)-footprint(current)
            let arcHeight = pow(sin(.pi*progress),2)
            let lift = arcHeight*min(8,simd_length(travel)*0.36)
            weight = max(weight,lift)
            let dx=Float(delta.x), dy=Float(delta.y-lift)
            rows[i+2].x += dx
            rows[i+2].y += dy
            rows[i+2].z += Float(delta.y/CatMotion.depthScale+lift*CatMotion.depthScale)
            rows[i+1].x += dx*0.48
            rows[i+1].y += dy*0.50
        }
        rows[0].y -= Float(weight*0.15)
        rows[1].y -= Float(weight*0.19)
        rows[2].y -= Float(weight*0.12)
    }
}

struct PointerState {
    var cat = CatMotion()
    var act = Act.idle
    var age = 0.0
    private var quiet = 0.0, speed = 0.0, lastTurn = 0.0
    private var reversals = 0
    private var horizontal = 0.0, shakeDistance = 0.0
    private var demo = false
    private var previousButtons=0
    private var pressTravel = CGPoint.zero
    private(set) var isDragging = false
    private var headingVector = CGPoint.zero
    private var headingSlack = CGPoint.zero
    private var hasMoved=false
    private var turnDirection=0.0
    private var recentMotion = CGPoint.zero
    private var shakeCooldown = 0.0
    private var seat=0.0, recline=0.0
    var restRoom = CGRect.infinite
    private var consideredTurn=false
    private var lieAfter=2.2
    private var queuedTap: Act?
    private var pounceHeading = -0.84
    static let loadDuration = 4.0
    var loading: Bool { cat.loadAge != nil }

    var followsGround: Bool { !demo && (act == .walk || act == .run) }

    // A resumed input session must earn a new six-point drag, even if the
    // button is still down. Discard any motion carried by the old grip.
    mutating func cancelDrag() {
        previousButtons=0
        pressTravel = .zero
        cat.dragTime=0
        cat.dragTravel = .zero
        cat.dragPause=0
        cat.dragStride=0
        headingVector = .zero
        headingSlack = .zero
        hasMoved=false
        turnDirection=0
        recentMotion = .zero
        speed=0
        guard isDragging || cat.dragPull>0 else { return }
        start(.idle)
        cat.dragPull=0
        cat.tapHandoff=nil
        cat.stride=0
        cat.settle=0
        cat.runBlend=0
    }

    // Measure the travel of the rendered body, after cursor lag and edge
    // clamping. The window's y axis is up, the projected floor's is down.
    mutating func advanceFeet(from old: CGPoint, to new: CGPoint, scale: Double, dt: Double) {
        guard followsGround, dt > 0, dt < 0.15 else { return }
        let dx = (new.x-old.x)/scale
        let dy = (old.y-new.y)/(scale*CatMotion.depthScale)
        // Measure signed travel along the body's forward axis. Backtracking
        // unwinds the stride, and a sideways wobble cannot advance it.
        var distance = dx*sin(cat.heading)+dy*cos(cat.heading)
        // A shorter rear step keeps the hocks under the stretched torso.
        // Accumulate signed travel so opposed single-pixel ticks cancel.
        if isDragging {
            let across=dx*cos(cat.heading)-dy*sin(cat.heading)
            // During a pivot the haunches move around the fixed front paws.
            if abs(cat.headTurn)>0.06 && abs(across)>abs(distance) { distance=abs(across) }
            cat.dragTravel += SIMD2(new.x-old.x,old.y-new.y)
            let travel=simd_length(cat.dragTravel)
            if travel>8 { cat.dragTravel *= 8/travel }
            if dx != 0 || dy != 0 { cat.dragPause=0 }
        }
        let length = isDragging ? CatMotion.dragStrideLength
                                : cat.strideLength + (CatMotion.boundLength-cat.strideLength)*cat.runBlend
        // Limit aliasing on a pointer warp or a very fast flick.
        let limit=min(0.23,dt*8.0)
        let next=cat.phase+min(limit,max(-limit,distance/length))
        cat.phase=next-floor(next)
    }

    mutating func toggleLoad() {
        if loading {
            if act == .load { quiet=1 }
            cat.loadAge=nil
        } else {
            cat.loadAge=0
            quiet=0
            demo=false
            if !act.isTap { act = .idle; age=0 }
        }
    }

    mutating func start(_ next: Act, preview: Bool = false) {
        isDragging=false
        if next == .load {
            cat.loadAge=nil
            toggleLoad()
            return
        }
        queuedTap=nil
        cat.liveTap = next.isTap && !preview
        cat.impactAge=nil
        cat.tapOrigin=nil
        if next == .both {
            pressTravel = .zero
            pounceHeading=cat.heading
        }
        if preview {
            cat.loadAge=nil
            if next == .wake || next == .sleep { seat=1; recline=1; cat.seatTime=0.56 }
            if next == .lie { seat=0; recline=0; cat.seatTime=0 }
        }
        cat.roll = next == .roll ? (preview ? .preview(0) : RollMotion()) : nil
        act = next
        age = 0
        quiet = 0
        cat.turn=nil
        consideredTurn=false
        demo = preview && !next.isTap
    }

    mutating func update(delta: CGPoint, dt: Double, buttons: Int, clicks: Int, scroll: Bool, volume: Bool, wheelDelta: Double = 0, scale: Double = 1) {
        let previousAge=age
        // Show contact for at least one sample before a second strike can start.
        // At 60 Hz a live tap lands on the tick after the lift, a pounce
        // one tick later. Keep the impact and preview clocks independent.
        let awaitingContact=act.isTap && cat.liveTap && previousAge<act.duration*0.4
        if awaitingContact {
            let downstroke=act == .both ? 0.031 : 0.015
            let phase=max(age/act.duration,CatMotion.liftPhase)
            let advance=(0.41-CatMotion.liftPhase)*dt/downstroke
            age=act.duration*min(0.41,phase+advance)
        } else { age += act.isTap && cat.liveTap ? dt*(act == .both ? 1.35 : 1.2) : dt }
        let dx = Double(delta.x), dy = Double(delta.y)
        let distance = hypot(dx,dy)
        let presses = clicks
        let buttonDown=buttons & ~previousButtons
        previousButtons=buttons
        let wasDragging=isDragging
        // Movement sampled with the press can precede it. Count only held travel.
        if buttons != 1 || presses != 0 {
            pressTravel = .zero
            isDragging=false
        } else {
            pressTravel.x += dx
            pressTravel.y += dy
        }
        // Once the paws grip, crossing the press point again is still a drag.
        let pointerDrag = isDragging || hypot(pressTravel.x,pressTravel.y)>6
        shakeCooldown -= dt
        if let t=cat.loadAge {
            cat.loadAge = t+dt < Self.loadDuration ? t+dt : nil
            if !loading && act == .load { quiet=1 }
        }
        let prior=act
        cat.release=max(0,cat.release-dt/0.34)
        // Slow input arrives as isolated horizontal and vertical ticks. Keep
        // direction over several points of travel instead of decaying on gaps.
        // Keep an immediate first step when tracking starts in motion.
        let briskStart = !hasMoved && distance>=24*dt && quiet<=dt
        if distance>0 { hasMoved=true }
        let memory=quiet+dt>0.22 || presses != 0 ? 0 : exp(-dt/0.2)
        recentMotion.x=recentMotion.x*memory+dx
        recentMotion.y=recentMotion.y*memory+dy
        if quiet>0.25 || presses != 0 {
            headingVector = .zero
            headingSlack = .zero
        }
        // Only steer from motion outside a two-point band on each axis.
        // Opposite ticks cancel inside it, while sustained travel passes through.
        let x=headingSlack.x+dx, y=headingSlack.y+dy
        headingSlack=CGPoint(x:min(2,max(-2,x)),y:min(2,max(-2,y)))
        let sx=x-headingSlack.x, sy=y-headingSlack.y
        let step=hypot(sx,sy)
        if step>0 {
            let reversing=headingVector.x*sx+headingVector.y*sy < -0.5*step*hypot(headingVector.x,headingVector.y)
            let weight=reversing ? 1 : 1-exp(-min(dt*28,step/7))
            headingVector.x += (sx/step-headingVector.x)*weight
            headingVector.y += (sy/step-headingVector.y)*weight
        }
        quiet = distance>0 || buttons != 0 || act.isTap ? 0 : quiet+dt
        if quiet==0 || demo || loading {
            cat.turn=nil
            consideredTurn=false
            lieAfter=2.2
        }
        speed += (distance / max(0.001,dt) - speed) * (1-exp(-19*dt))
        lastTurn += dt
        if lastTurn > 0.27 { reversals = 0; horizontal = 0; shakeDistance = 0 }
        if abs(dx) > 1 && abs(dx) > abs(dy) {
            if dx * horizontal < 0 && abs(horizontal) > 7 {
                reversals += 1
                shakeDistance += abs(horizontal)
                horizontal = 0
            }
            horizontal += dx
            lastTurn = 0
        }
        // A held button can arrive before the down counter.
        if act == .yarn && buttons != 0 { start(.idle) }
        if act == .roll && scroll { demo=false }
        let rolling: Bool
        if demo && act == .roll && age<1.6 {
            cat.roll = .preview(age/Act.roll.duration)
            rolling = true
        } else {
            rolling = act == .roll && cat.roll?.update(dt:dt,scrolling:scroll,delta:wheelDelta)==true
        }
        // A second button or a drag can replace the lift before the cat
        // has unfolded. Carry the visible pose across start(), not the bed.
        let interruptedLift=cat.tapOrigin != nil && awaitingContact && (pointerDrag || presses != 0)
            ? InkFrame(desktop:cat,action:prior,age:previousAge,time:previousAge) : nil
        if presses != 0 {
            let next: Act = presses & 4 != 0 || (buttons | presses) & 3 == 3 ? .both : (presses & 2 != 0 ? .right : .left)
            // A chord upgrades a single paw immediately. Repeating a
            // middle click must still show the first landing.
            if awaitingContact && (next != .both || act == .both) {
                queuedTap=next
            } else {
                start(next)
                // Leave the folded pose once, without passing through a seated
                // turn or applying a sleeping face on top of a moving wrist.
                if next != .both && (cat.resting?.y ?? 0)>0 {
                    cat.tapOrigin=InkFrame(desktop:cat,action:prior,age:previousAge,time:previousAge)
                    seat=0
                    recline=0
                    cat.seatTime=0
                }
            }
        } else if pointerDrag {
            if !isDragging {
                start(.walk)
                isDragging=true
                cat.dragTime=0
            }
        } else if buttonDown != 0 && !scroll && !volume && (cat.resting?.y ?? 0)>0 &&
                    (act == .sleep || act == .lie || act == .wake) {
            // The mask may lead the counter by one sample. Keep the folded
            // frame until the counter arrives, without starting a tap twice.
            age=previousAge
        } else if let next=queuedTap, !awaitingContact {
            start(next)
        } else if rolling && !volume {
            reversals=0
        } else if demo && act != .roll && age < (act == .walk || act == .run ? 1.6 : act.duration)
                    && (![Act.wake,.sleep,.lie,.idle].contains(act) || (distance==0 && !scroll && buttons==0)) {
            // Let a menu demonstration finish, but a click always takes priority.
        } else if act.isTap && (age < act.duration || buttons != 0) {
            if buttons != 0 && queuedTap == nil { age = min(age,act.duration*0.44) }
        } else if volume {
            start(.meow)
        } else if scroll {
            start(.roll)
            _ = cat.roll?.update(dt:dt,scrolling:true,delta:wheelDelta)
        } else if act == .wake && age < act.duration && distance == 0 && buttons == 0 {
            reversals = 0
        } else if [.meow,.spin,.purr,.stretch].contains(act) && age < act.duration && (distance < 1 || act == .spin || act == .purr) {
            reversals = 0
        } else if reversals >= 4 && shakeCooldown <= 0 && buttons == 0 {
            shakeCooldown = 2.4
            start(shakeDistance > 210 ? .spin : .purr)
            reversals = 0; shakeDistance = 0
        } else if distance > 0 && distance < 5 && (act == .sleep || (act == .lie && recline>=1)) && !demo {
            start(.wake)
        } else {
            // Change to a bound before a small cat would have to shuffle.
            let projected = hypot(sin(cat.heading),CatMotion.depthScale*cos(cat.heading))
            let step = cat.strideLength*projected*scale
            let limit = act == .run ? min(260,3.2*step) : min(420,4.95*step)
            let move: Act = speed > limit ? .run : .walk
            if !demo && !loading && quiet>=0.5 && !consideredTurn && act == .idle {
                consideredTurn=true
                cat.turn=RestTurn(from:cat.heading,room:restRoom)
                if let turn=cat.turn { lieAfter=max(2.2,quiet+turn.duration+0.60) }
            }
            if let turn=cat.turn, !turn.active { cat.turn=nil }
            if demo {
                // Preview time must not consume part of the automatic descent.
                // Only a completed lie or sleep can hand off already reclined.
                let asleep = (act == .lie || act == .sleep) && age>=act.duration && distance==0 && buttons==0
                quiet = asleep ? lieAfter+Act.lie.duration : min(quiet,1)
            }
            let rest: Act
            if cat.turn != nil { rest = .idle }
            else if loading { rest = quiet >= 0.22 ? .load : .idle }
            else if quiet >= lieAfter + Act.lie.duration { rest = .sleep }
            else if quiet >= lieAfter { rest = .lie }
            else if quiet >= 1 { rest = .sit }
            else { rest = .idle }
            let travel=hypot(recentMotion.x,recentMotion.y)
            // Require sustained net travel to start. Once moving, allow gaps
            // between diagonal one-point ticks without slowing a normal stop.
            // Net travel can cancel on a reversal. Only a pause ends the step.
            let stopDelay=travel<1.65 ? 0.22 : 0.15
            let continuing=followsGround && !wasDragging && quiet < stopDelay
            let starting=briskStart || distance>=2.5 || (distance>0 && travel>=2.5)
            let next = starting || continuing ? move : rest
            if followsGround && next==rest { recentMotion = .zero }
            if next != act || demo { age = 0 }
            act = next
            demo = false
        }

        // Restart from the last rendered strike, not the heading before the click.
        // Only the ground anchor eases back. A new landing still pins the pad exactly.
        if prior.isTap && age==0 && (act.isTap || pointerDrag) {
            let last=interruptedLift ?? InkFrame(desktop:cat,action:prior,age:previousAge,time:0)
            cat.tapOrigin=interruptedLift
            if last.rows[42].x>0 {
                cat.tapHandoff=(last.tapAnchor,0)
                cat.heading=atan2(Double(last.rows[5].x),Double(last.rows[5].y))
                if act == .both { pounceHeading=cat.heading }
            }
        } else if let from=cat.tapHandoff {
            cat.tapHandoff = from.elapsed+dt < 0.15 ? (from.point,from.elapsed+dt) : nil
        }
        // A held paw freezes at contact. Its floor marks still fade once.
        if act.isTap && cat.liveTap && age>=act.duration*0.4 {
            cat.tapOrigin=nil
            cat.impactAge=cat.impactAge.map { $0+dt } ?? 0
        } else { cat.impactAge=nil }
        if act != .roll { cat.roll=nil }
        if buttons != 0 || presses != 0 {
            cat.release=0
            cat.yarnPull=0
        } else if prior == .yarn && act != .yarn { cat.release=1 }
        if [.roll,.meow,.spin,.purr,.stretch,.wake].contains(act) { quiet=0 }
        let yarnPreview = act == .yarn
        let moving = isDragging ? distance>0 : act == .walk || act == .run || yarnPreview
        if yarnPreview { cat.yarnTravel += dt*55 }
        if yarnPreview || pointerDrag { reversals=0 }
        // A ground grab blends into the 24-frame stretch, including while still.
        cat.dragPull += ((isDragging ? 1.0 : 0)-cat.dragPull)*(1-exp(-dt/0.075))
        if cat.dragPull<0.01 || (act != .walk && act != .run && act != .idle) || demo { cat.dragPull=0 }
        if cat.dragPull>0.99 { cat.dragPull=1 }
        if cat.dragPull>0 { cat.dragTime += dt }
        if isDragging {
            cat.dragPause += dt
            // Bridge gaps between slow pointer samples, then lower the feet.
            let drive=cat.dragPause>0.09 ? 0 : ease((simd_length(cat.dragTravel)-1.5)/3)
            cat.dragStride += (drive-cat.dragStride)*(1-exp(-dt*25))
            cat.dragTravel *= exp(-dt/0.16)
        } else {
            cat.dragTravel = .zero
            cat.dragPause=0
            cat.dragStride *= max(0,1-dt*16)
        }
        if cat.dragStride<0.001 || cat.dragPull==0 { cat.dragStride=0 }
        if !act.isTap && (!isDragging || cat.dragTime>=CatMotion.dragRiseDuration) { cat.tapOrigin=nil }
        cat.yarnPull += ((yarnPreview ? 1.0 : 0)-cat.yarnPull)*(1-exp(-dt*18))
        cat.runBlend += ((act == .run ? 1.0 : 0)-cat.runBlend)*(1-exp(-dt*13))
        if act != .idle { cat.turn=nil }
        cat.turn?.elapsed += dt
        let aim: Double
        if moving && !demo && (distance>0 || quiet<0.10) && headingVector != .zero {
            aim = atan2(headingVector.x, headingVector.y / CatMotion.depthScale)
        }
        else if moving { aim = demo ? -.pi/2 : cat.heading }
        else if act == .both {
            // The two-paw pounce faces front, then settles into its resting diagonal.
            // Leave one 30 Hz sample in the settled heading before the
            // faster live recovery exits. Previews retain the full turn.
            let progress=ease((age/act.duration-0.49)/(cat.liveTap ? 0.42 : 0.51))
            aim=pounceHeading+atan2(sin(-0.84-pounceHeading),cos(-0.84-pounceHeading))*progress
        } else if act.isTap { aim=cat.heading }
        else if let turn=cat.turn { aim=turn.angle(at:turn.elapsed) }
        else { aim = loading && quiet>=0.2 ? -0.84 : cat.heading }
        var error = atan2(sin(aim-cat.heading),cos(aim-cat.heading))
        // Pick the front-facing arc once. Re-evaluating its midpoint every
        // frame can alternate clockwise and counterclockwise near a U-turn.
        if abs(error)>2.45 {
            if turnDirection==0 {
                turnDirection=error>0 ? 1 : -1
                if cos(cat.heading+error*0.5)<0 { turnDirection = -turnDirection }
            }
            if error*turnDirection<0 { error += turnDirection*2 * .pi }
        } else { turnDirection=0 }
        let limit = dt * 14.0
        let rotation = (act.isTap || cat.turn != nil) ? error : min(limit,max(-limit,error*(1-exp(-dt*16))))
        cat.heading += rotation
        cat.heading = atan2(sin(cat.heading),cos(cat.heading))
        // Keep the face aligned with the body when standing. The eyes lead a turn.
        var glance = moving ? min(0.44,max(-0.44,error))*0.76 : 0
        if let turn=cat.turn {
            let lead=turn.angle(at:turn.elapsed+0.13)-turn.angle(at:turn.elapsed)
            glance += lead
        }
        cat.headTurn += (glance-cat.headTurn)*(1-exp(-dt*17))
        let strideGoal = moving ? 1.0 : 0.0
        if !moving && !act.isTap && (prior == .walk || prior == .run) { cat.settle=cat.stride }
        else { cat.settle = moving || act.isTap ? 0 : max(0,cat.settle-dt/0.24) }
        cat.stride += (strideGoal-cat.stride)*(1-exp(-dt*(moving ? 20 : 14)))
        // Reverse a partially completed sit/lie smoothly on new input.
        let seated = [.sit,.load,.lie,.sleep].contains(act)
        if act.isTap {
            let remaining=max(0,1-age/0.15)
            seat=min(seat,remaining)
            recline=min(recline,remaining)
        }
        seat = min(1,max(0,seat+dt*(seated ? 3.0 : -6.5)))
        if act == .lie || act == .wake || act == .sleep {
            recline = act.recline(at:age)
        } else { recline = max(0,recline-dt*5.2) }
        let low=ease(recline)
        // The tail and folded hind paws finish after the hips settle.
        let oldTime=cat.seatTime ?? 0
        cat.seatTime=seated ? min(0.56,oldTime+dt) : max(0,oldTime-dt*3.5)
        if act == .lie && demo {
            let elapsed=max(0,age-0.10)
            seat=min(1,elapsed/0.33)
            cat.seatTime=min(0.56,elapsed)
        }
        cat.resting = SIMD2(ease(seat)*(1-low),low)
        let lag = cat.heading-cat.tailHeading
        cat.tailHeading += atan2(sin(lag),cos(lag))*(1-exp(-dt*8))
        if cos(cat.heading) >= -0.36 {
            cat.rearTailSide=nil
        } else if cat.rearTailSide == nil {
            cat.rearTailSide=abs(sin(cat.heading))>0.12 ? (sin(cat.heading)>0 ? -1 : 1) : (cat.tailSide<0 ? -1 : 1)
        }
        if abs(sin(cat.heading)) > 0.06 {
            cat.tailSide += ((sin(cat.heading) > 0 ? -1.0 : 1.0)-cat.tailSide)*(1-exp(-dt*9))
        }
        if followsGround { return }
        let period = act == .run ? 0.44 : 0.72
        let tempo = demo ? 1.0 : min(1.65,max(0.55,speed/((act == .run ? 620 : 145))))
        cat.phase = (cat.phase + dt/period * cat.stride * tempo).truncatingRemainder(dividingBy:1)
    }
}

extension InkFrame {
    private init(styleRows: [Row]) { self.rows = styleRows }

    func styled(_ style: CatioStyle) -> InkFrame {
        let flag: Float
        switch style {
        case .black: flag = 0
        case .doubao: flag = 1
        case .tiaotiao: flag = 2
        case .xiongxiong: flag = 3
        }
        if rows[44].x == flag { return self }
        var data = rows
        data[44].x = flag
        return InkFrame(styleRows: data)
    }

    var tapAnchor: CGPoint {
        let ground=rows[43], contact=Double(rows[42].x)
        return CGPoint(x:Double(ground.x)*(1-contact)+Double(ground.z)*contact,
                       y:Double(ground.y)*(1-contact)+Double(ground.w)*contact)
    }

    // Reference frame numbers here are zero-based. Keep the head, eyelids,
    // and delayed tip of the tail on separate clocks from the pelvis.
    private static func restDetails(_ r: inout [Row], _ accents: inout Row,
                                    _ m: CatMotion, _ action: Act, _ age: Double,
                                    _ sit: Float, _ low: Float) {
        let phase=age/action.duration
        let f:Double
        switch action {
        case .lie: f=31*min(1,phase)
        case .wake: f=41*min(1,phase)
        default: f=32*(phase-floor(phase))
        }
        let side=Float(sin(m.heading)), sign=Float(m.tailSide)
        func ramp(_ a:Double,_ b:Double) -> Float { Float(ease((f-a)/(b-a))) }
        func blink(_ center:Double,_ width:Double) -> Float {
            Float(ease(1-abs(f-center)/width))
        }
        func tilt(_ a:Float) {
            let angle=atan2(r[3].z,r[3].w)+a
            r[3].z=sin(angle); r[3].w=cos(angle)
        }
        if action == .idle {
            r[4].x=1-0.69*blink(10,1.5)
            // Let the tip follow the slower return swing after the ear flick.
            let sway=Float(sin(2*Double.pi*(phase-floor(phase))))*(1-sit-low)
                * Float(1-ease((-cos(m.heading)-0.25)/0.41))
            for i in 18...41 {
                let a=Float(i-18)/23
                r[i].x += 5*sign*a*a*sway
            }
            return
        }
        if action == .load {
            let sway=(ramp(3,7)-ramp(9,13))-(ramp(17,21)-ramp(23,27))
            tilt(0.236*side*sway*sit)
            r[2].x += 2.1*side*sway*sit
            r[4].x=1-blink(17,1.2)
            if m.loadAge == nil { accents.z=1 }
            return
        }
        // The spine bends to the cat's right. Seen from the other side the
        // rump is foreshortened and the tail passes behind the cheek.
        let near=Float(ease(Double(0.5-0.75*side)))
        r[4].z = -low  // negative paw lift encodes the tucked silhouette
        r[0].x += (1+near)*low
        r[0].y -= (8.5-1.5*near)*low
        r[2].x += (2.9*side+1.7)*low
        r[2].y -= (1.6+0.35*near)*low
        let coil=r[41].z
        for i in 18...41 {
            let a=Float(i-18)/23
            let arc = -0.46 + 3.16*a
            let inset=4*near*pow(1-a,4)
            let x=r[0].x+sign*(11+9*near)*cos(arc)+4.3*near-inset
            let y=r[0].y+17.5*sin(arc)
            r[i].x += (x-r[i].x)*coil
            r[i].y += (y-r[i].y)*coil
            r[i].w += (1.8-2.8*(1-a)*(1-a))*coil
        }
        let asleep: Float
        let closed: Float
        switch action {
        case .lie:
            let nod=ramp(15,20)-ramp(24,28)
            r[2].y -= 9*nod
            tilt(-0.29*side*nod)
            // Slide the front paws ahead of the chest, then fold them under.
            let slide=ramp(12,17)-ramp(19,24)
            for i in [9,15] {
                r[i+1].x += 5*side*slide
                r[i+2].x += 10*side*slide
                r[i+2].y += (i==9 ? 1 : 5)*slide
            }
            // Open the arc as the tail descends, keeping it clear of the hip.
            let fan=ramp(2,6)*Float(1-ease(((m.seatTime ?? 0.56)-0.30)/0.26))
            for i in 18...41 {
                let a=Float(i-18)/23
                r[i].x += 16*sign*fan*a
            }
            closed=max(0.78*blink(10,1.4),ramp(19,27))
            asleep=ramp(28,31)
        case .wake:
            let lift=ramp(1,5)-ramp(9,15)
            r[2].y -= 8*lift
            tilt(-0.30*side*lift)
            let reach=ramp(12,20)-ramp(25,30)
            let release=ramp(16,20)-ramp(25,31)
            r[0].y -= 4*reach
            r[1].x += side*7*reach
            r[1].y += 14*reach
            r[2].x += side*reach
            r[2].y += 21*reach
            for i in [9,15] {
                let s:Float=i==9 ? -1 : 1
                let dx=(side*56+s*Float(cos(m.heading))*10-r[i+2].x)*reach
                let dy=(Float(cos(m.heading))*14-4-s*side*5-r[i+2].y)*reach
                r[i].x += side*7*reach
                r[i].y += 13*reach
                r[i+1].x += dx*0.64
                r[i+1].y += dy*0.56+reach*9
                r[i+2].x += dx
                r[i+2].y += dy
                r[i+1].w=reach
            }
            // First swing the tip out past the haunch, then arch it over the back.
            let sweep=ramp(10,14)-ramp(15,18)
            let curve=ramp(12,16)-ramp(36,41)
            let high=ramp(14,17)-ramp(18,20)
            let tipX=sign*(28+23*sweep-35*release+7*high)
            let tipY:Float = -99+23*sweep-8*high+4*release
            let deltaX=tipX-r[41].x, deltaY=tipY-r[41].y
            for i in 18...41 {
                let a=Float(i-18)/23
                r[i].x += (deltaX*curve + sign*7*sweep)*a*a
                r[i].y += (deltaY*curve + sweep*16*(1-curve))*a
            }
            let shake=Float(cos(.pi*(f-33)))*(ramp(31,33)-ramp(35,37))
            tilt(0.31*sign*shake)
            r[2].x += 2*sign*shake
            closed=max(1-ramp(1,3.5),blink(7,1.1),ramp(16,19)-ramp(25,29),ramp(30,33)-ramp(35,38))
            asleep=1-ramp(0,3)
        default:
            closed=1
            asleep=1
        }
        r[4].x=1-0.96*closed
        r[5].w=closed
        // Negative opacity selects the two drifting Zs instead of a spinner.
        if asleep>0 && m.loadAge == nil {
            accents.z = -asleep
            accents.w = action == .sleep ? Float(phase-floor(phase))*3 : 0
        }
    }

    init(desktop motion: CatMotion, action: Act, age: Double, time: Double) {
        var m = motion
        let once = action.isTap || action == .lie || action == .wake
        let t = once ? min(age,action.duration) : age.truncatingRemainder(dividingBy: action.duration)
        let u = action.isTap && m.liveTap ? max(CatMotion.liftPhase,t/action.duration) : t/action.duration
        if action.isTap {
            // A fading run or yarn pull must stop moving the pad before contact.
            let carry=1-ease(u/0.4)
            m.stride *= carry
            m.runBlend *= carry
            m.yarnPull *= carry
            m.pawSide = action == .right ? -1 : 1
            // A single tap selects a forepaw in the current body frame.
            // Only the two-paw pounce faces the viewer.
            m.swatFacing = action == .both ? 0 : m.heading
            // The shared rig contacts at 0.30 s. Desktop clips hit at 40%.
            m.swatTime = u < 0.4 ? u*0.75 : 0.30+(u-0.4)*0.26/0.6
            if action == .both && u < 0.4 {
                // Crouch before jumping. The paws fall together in the last two frames.
                m.swatTime = u*(0.5+0.625*u)-0.012*ease((u-0.32)/0.04)*ease((0.4-u)/0.04)
            }
        }
        if m.resting == nil {
            m.runBlend = action == .run ? 1 : 0
            m.yarnPull = action == .yarn ? 1 : 0
        }
        let grip=m.dragPull
        m.runBlend *= 1-grip
        m.stride *= 1-grip
        m.settle *= 1-grip
        if action == .purr || action == .spin { Self.pivot(&m,action,u) }
        let pose = CatPose(motion:m,time:time)
        var r = InkFrame(pose).rows
        if action.isTap && m.liveTap, let elapsed=m.impactAge {
            r[4].w=elapsed<0.18 ? Float(elapsed/0.18) : -1
        }
        func shift(_ i:Int, _ x:Float, _ y:Float) { r[i].x += x; r[i].y += y }
        let side = Float(sin(m.heading))
        let profile = Float(pose.sideWalk)
        var tapWind:Float=0
        if action == .left || action == .right {
            // Keep the paw-specific weight transfer in the limbs. Project the
            // chest from the same midline for either hand, before gait blending.
            var centered=m
            centered.pawSide=0
            let shoulder=CatPose(motion:centered,time:time).shoulders
            let point=pose.project(shoulder)
            r[1].x=Float(point.x)
            r[1].y=Float(point.y)
            r[1].y += (-31-r[1].y)*0.62*profile
            r[1].z=Float(pose.depth(shoulder)+shoulder.z*CatMotion.depthScale)
        }
        // Tuck the wrist into the foreleg, with a small bend on the return stroke.
        for i in [9,15] {
            let lift = max(0,min(1,(-r[i+2].y-3)/12))
            r[i+2].w -= 0.65*profile + 0.42*Float(pose.raised)
            r[i+1].x -= (2.1+lift*2.4)*side*profile
            r[i+1].y += 1.8*profile*lift
        }
        // The rear foot lands behind the hip. Let the hock fold forward
        // on the way up without sliding the planted pad during stance.
        let walk = profile*Float((1-m.runBlend)*(1-m.yarnPull))
        if walk>0 {
            let beat = Float(m.phase * 2 * .pi)
            // Let the pelvis rise over the supporting hind leg, with the
            // shoulders countering the lift rather than arching the spine.
            let pelvis = 0.18 + 0.53*sin(2*beat+0.48) + 0.32*cos(beat+0.52)
            let shoulder = 0.55*cos(beat+0.32) - 0.8*sin(2*beat)
            shift(0,-side*0.65*walk,walk*pelvis)
            shift(1,-side*0.9*walk,walk*shoulder)
            for i in [6,12] {
                let b=r[i+2]
                let height=(b.z*0.54-b.y)/(1+0.54*0.54)
                let fold=min(1,max(0,(height-5.8)/8))
                shift(i,-side*2.5*walk,0)
                shift(i+1,-side*walk*(3.4-2.2*fold),-1.3*walk*fold)
                shift(i+2,-side*walk*(4.25-0.6*fold),-walk*(0.65+0.55*fold))
            }
        }
        var accents = Self.accents(m,action,age,time)
        if action == .both {
            let blend=Float(ease(u/0.105)*(1-ease((u-0.70)/0.30)))
            for i in 0..<3 {
                var v = r[15+i]
                v.x = -v.x
                r[9+i] += (v-r[9+i])*blend
            }
            // Both forepaws lift together. Bring the haunches under the chest.
            for i in [6,12] {
                let foot:Float = i==6 ? -11 : 11
                r[i+2].x += (foot-r[i+2].x)*blend
                r[i+2].y += (2-r[i+2].y)*blend
                r[i+1].x += (foot-r[i+1].x)*blend
                r[i+1].y += (-9-r[i+1].y)*blend
            }
            shift(0,0,8*blend)
            r[2].x *= 1-blend; r[1].x *= 1-blend
            let face=Float(pose.faceAngle)*(1-blend), tilt=Float(pose.tilt)*(1-blend)
            r[3] = Row(sin(face),cos(face),sin(tilt),cos(tilt))
        }
        if m.runBlend > 0.001 {
            Self.bound(&r, motion:m)
        }
        // Diagonal paws finish one short step as the body brakes or pivots.
        let brake = Float(sin(m.settle * .pi))
        for i in [6,9,12,15] {
            let diagonal: Float = (i==6 || i==15) ? 1 : -1
            let plant = max(0,sin(Float(m.settle*2 * .pi))*diagonal)
            let lift = plant*2.8
            shift(i+1,0,-0.55*lift)
            shift(i+2,0,-lift)
        }
        m.turn?.step(&r)
        shift(1,side*brake*1.4,brake*1.4)
        shift(2,side*brake*2.3,brake*2.7)
        var sit:Float=0, low:Float=0
        if let rest=m.resting { sit=Float(rest.x); low=Float(rest.y) }
        else {
            switch action {
            case .sit: sit=Float(ease(age/0.34))
            case .load: sit=1; m.seatTime=0.56
            case .lie:
                let elapsed=max(0,age-0.10)
                m.seatTime=min(0.56,elapsed)
                low=Float(ease(action.recline(at:age)))
                sit=Float(ease(elapsed/0.33))*(1-low)
            case .sleep,.wake: low=Float(ease(action.recline(at:age)))
            default: break
            }
        }
        // Preserve the sleep blend while waking.
        let reclined = low
        r[5].w = reclined // Desktop paw visibility is already stored on the forelegs.
        let pull=Float(m.yarnPull)
        let reach=action == .stretch ? Float(1-ease(u*24-23)) : max(pull,Float(grip))
        if reach>0.001 {
            let face=Float(cos(m.heading))
            let knead=sin(Float(time)*4.2)*pull
            shift(0,-side*3*reach,-5*reach)
            shift(1,side*7*reach,(11+2*knead)*reach)
            shift(2,side*6*reach,(16+2*knead)*reach)
            for i in [9,15] {
                let direction:Float=i==9 ? -1 : 1
                let x=(grip>0 ? Float(motion.groundAnchor.x) : side*44) + direction*face*7
                let y=(grip>0 ? Float(motion.groundAnchor.y)-2 : face*25+4)-direction*side*3
                shift(i,side*6*reach,10*reach)
                let dx=(x-r[i+2].x)*reach, dy=(y-r[i+2].y)*reach
                shift(i+1,dx*0.57,dy*0.58+reach*4)
                shift(i+2,dx,dy)
                r[i+1].w=reach
            }
        }
        if sit+low > 0 {
            let weight = min(1,sit+low)
            // Fold the rear paws forward into the seated silhouette.
            let hipDX = side*(10*sit+3*low)
            let clock=m.seatTime ?? age
            let settle=Float(ease((clock-0.05)/0.32))*sit
            let sink=Float(sin(.pi*min(clock/0.33,1)))*sit
            let hipDY = (-11-r[0].y)*weight + low*4
            shift(0,hipDX,hipDY)
            shift(1,-side*7*settle,(-9-r[1].y)*low-2*settle+sink)
            shift(2,-side*(10*settle+4*low),(-10-r[2].y)*low-7*settle+1.8*sink)
            for i in [6,9,12,15] {
                let rear = i == 6 || i == 12
                let dx = rear ? hipDX : -side*7*settle
                let dy = rear ? hipDY : (-9-r[i].y)*low-2*settle+sink
                shift(i,dx,dy)
                shift(i+1,dx,dy*0.62)
                // Stagger the two rear feet and keep the forepaws planted.
                let fold=Float(ease((clock-(i==6 ? 0.09 : 0.18))/0.32))
                let tuck = rear ? low+sit*fold : low
                r[i+2].x += (r[i].x+side*3-r[i+2].x)*tuck
                r[i+2].y += (0-r[i+2].y)*tuck
                if rear { shift(i+2,0,-2.8*sin(.pi*fold)*sit) }
                else {
                    let step=Float(ease((clock-(i==9 ? 0.20 : 0.29))/0.20))
                    shift(i+2,-side*6*step*sit,-2.6*sin(.pi*step)*sit)
                }
            }
            r[4].x *= 1-0.97*low
        }
        // Head attachment relative to the shoulders, in projected screen units.
        let upright = 1-low
        let lean = Float(pose.lean)
        let standing = (1-min(1,low+sit))*Float(1-m.stride)*(1-reach)*(1-Float(pose.pawVisibility))
        let profileRest = Float(m.profile)*standing
        let lift = (5.25 - 3.0*profile)*upright + 5.3*sit - 6.0*profileRest
        shift(2,-side*1.15*profile-side*1.6*sit,-lift)
        // Ease out of the step without changing the side silhouette on the last frame.
        let standSide = profileRest*Float(m.profile)
        r[5].z += standSide
        for i in [6,9,12,15] {
            shift(i+2,0,-1.65*standing)
            if i==9 || i==15 { shift(i+1,side*1.3*standSide,0) }
        }
        if action == .both {
            // As both paws rise, fold the haunches under the lifted chest.
            let crouch=Float(ease(u/0.07)*(1-ease((u-0.10)/0.10)))
            let apex=Float(ease((u-0.18)/0.085)*(1-ease((u-0.265)/0.09)))
            let land=Float(pose.compression)
            let raised=Float(pose.raised)
            let folding=4*raised*(1-raised)
            shift(2,0,10*crouch-5.7*lean-6*apex+14*land+4*folding)
            r[4].x += (1-r[4].x)*land
            shift(1,0,-4*lean)
            r[1].w += 4*lean
            r[0].w += 6.0*lean
            for i in [6,12] {
                shift(i+2,i==6 ? -2*lean : 2*lean,-15*lean)
                shift(i+1,0,-6*lean)
                r[i+2].w += 3.4*lean
            }
            for i in [9,15] {
                // Open the arms at the apex and leave a gap around the hotspot.
                let sign: Float = i==9 ? -1 : 1
                let x=sign*(4*apex+5.5*land-8*folding)
                let y = -6*raised-9*apex-4*folding
                shift(i+2,x,y)
                shift(i+1,0.5*x,0.5*y)
            }
        } else if action.isTap {
            let compression=Float(pose.compression)
            let direction=Float(m.pawSide)
            let far=Float(ease(Double(direction*side)/0.65))
            let raised=Float(pose.raised)
            // The chest draws in over the hips as the paw rises, then
            // unfolds on contact. Keep the planted feet and heading fixed.
            let front=Float(cos(m.heading))
            let wind=Float(ease(u/0.24)*(1-ease((u-0.284)/0.116)))
            tapWind=wind
            let reach=Float(ease((u-0.28)/0.12)*(1-ease((u-0.55)/0.21)))
            let near=Float(max(ease((0.6-Double(direction*side))/1.2),ease((0.1-Double(front))/0.7)))
            shift(0,side*(8*wind+2*reach),5.3*lean+2.7*wind)
            r[0].w-=0.95*compression
            shift(1,-side*(7*wind+7*reach),3.0*lean+4*reach)
            // The cheek leads the visible paw. A far-side lift leaves
            // the face in profile and opens space under the chin.
            let cheek=(-side*(16-9*far)-direction*9*front)*wind
            shift(2,cheek-direction*0.9*lean-side*9*compression,4.4*lean+13*compression+(7-1.5*far)*wind)
            r[4].z *= 1-0.88*abs(side)
            for i in [6,12] {
                shift(i,0,4.2*lean)
                shift(i+1,0,2.8*lean)
                r[i+2].w+=1.2*lean
            }
            let face=Float(m.heading+m.headTurn*(1-pose.lean))+direction*((0.07+0.375*near)*wind+0.105*reach)
            let tilt=Float(pose.tilt)*(1-max(wind,compression))+direction*(0.26*wind-0.09*compression)
            r[3]=Row(sin(face),cos(face),sin(tilt),cos(tilt))
            r[4].x += (1-r[4].x)*compression
            // Sweep the shoulder back and unfold the wrist across the chest.
            // Keep the planted pad at the projected click point.
            let striking = m.pawSide>0 ? 15 : 9
            shift(striking,-side*10.75*compression,3*compression)
            shift(striking+1,-side*4.7*compression,0.5*compression)
            let outward=15+abs(side)*(20-34*far)
            let spread=(front*direction*outward+side*14*Float(m.profile))*raised
            shift(striking+1,spread*0.55,(far*10-2)*raised)
            shift(striking+2,spread,(far*19-7)*raised)
            let support = m.pawSide>0 ? 9 : 15
            shift(support,-side*6.7*lean,0)
            shift(support+1,-side*4.0*lean,0)
        }
        if sit>0 || reclined>0 {
            let frontLook=max(0,1-1.6*abs(side))*sit
            let profileLook=pow(abs(side),8)*sit
            let sleepAngle=Float(m.heading) + .pi/4
            let sleepTilt = -0.23*cos(sleepAngle)+0.09*sin(sleepAngle)
            let angle=Float(pose.faceAngle)*(1-reclined)+sleepAngle*reclined-0.67*side*sit+0.45*frontLook+0.023*side*profileLook
            let tilt=Float(pose.tilt)+0.19*side*sit+sleepTilt*reclined-0.16*frontLook-0.070*side*profileLook
            shift(2,-1.5*frontLook,3.6*profileLook)
            r[3]=Row(sin(angle),cos(angle),sin(tilt),cos(tilt))
        }
        Self.desktopTail(&r,m,pose,action,u,sit,low)
        if tapWind>0 {
            // In a front diagonal view the near wrist pulls the tail behind
            // the cheek. The far wrist opens a gap past the opposite ear.
            let diagonal=Float(ease((abs(sin(m.heading))-0.25)/0.4)*ease((cos(m.heading)-0.12)/0.42))
            let far=Float(ease(Double(side)*m.pawSide/0.65))
            let toward:Float=side<0 ? 1 : -1
            let dx=r[2].x+toward*(14+23*far)-r[41].x
            let dy=r[2].y-27-6*far-r[41].y
            for i in 19...41 {
                let t=Float(i-18)/23
                let follow=t*t*(3-2*t)*diagonal*tapWind
                let bend=toward*(1-far)*36*(1-t)
                shift(i,(dx-bend)*follow,dy*follow)
            }
        }
        if sit>0 {
            // The seated cat blinks once in four seconds. Let the tail land
            // before blending its ground projection into the resting arc.
            let phase=time.truncatingRemainder(dividingBy:4)
            if action == .sit {
                let blink=Float(ease(abs(phase-1.625)/0.12))
                r[4].x += (0.18+0.82*blink-r[4].x)*sit
            }
            let weight=sit*Float(ease(((m.seatTime ?? age)-0.24)/0.32))*(1-Float(ease(Double(low)*2)))
            let a=abs(side), lateral=side*side*side*side
            let length=46+61*a*(1-a)+12*a-13*lateral
            for i in 18...41 {
                let f=Float(i-18)/23
                let wave=sin(Float(phase)*(.pi/2)-1.4*f)
                let x=Float(m.tailSide)*(length-2.5*wave*f)*f
                let tip = -20+15*a+19*lateral+3*wave
                let y = -11+(tip+11)*f + (14+9*lateral)*f*(1-f)
                r[i].x += (x-r[i].x)*weight
                r[i].y += (y-r[i].y)*weight
            }
        }
        var raisedTail:Float=0
        if [.idle,.walk,.run,.sit,.load,.lie,.wake,.left,.right,.both].contains(action) {
            raisedTail=Self.rearTail(&r,m,pose,sit,low,age,tapWind)
        }
        if [.idle,.load,.lie,.sleep,.wake].contains(action) {
            Self.restDetails(&r,&accents,m,action,age,sit,low)
        }
        if grip>0 {
            let cycle=(m.dragTime/Act.stretch.duration).truncatingRemainder(dividingBy:1)
            Self.expression(&r,m,.stretch,cycle,startingHeading:motion.heading)
        } else if action == .spin || action == .purr || action == .meow || action == .stretch {
            Self.expression(&r,m,action,u,startingHeading:motion.heading)
        }
        r.append(accents)
        // Track the ground and the final contact point, never the airborne toe.
        let yaw=m.swatFacing ?? pose.yaw
        let ground=motion.groundAnchor
        let toeX=action == .both ? 0 : m.pawSide*4*cos(yaw)+CatPose.reach*sin(yaw)
        let toeY=(CatPose.reach*cos(yaw)-m.pawSide*4*sin(yaw))*CatMotion.depthScale+1
        r.append(Row(Float(ground.x),Float(ground.y),Float(toeX),Float(toeY)))
        // The desktop shader computes head width from yaw and uses w for the seated silhouette.
        if action == .roll {
            let spin=m.roll ?? .preview(u)
            Self.tumble(&r,motion:m,roll:spin)
            r[2].w=sit*Float(1-ease(spin.tuck))
        } else { r[2].w=sit }
        // Unfold into the ordinary lift before contact. Keep hit timing,
        // cursor anchors and effect flags on the live clock.
        if let origin=m.tapOrigin, action.isTap ? u<0.35 : grip>0 {
            let rise=Float(action.isTap ? u/0.35 : m.dragTime/CatMotion.dragRiseDuration)
            raisedTail=origin.rows[44].y+(raisedTail-origin.rows[44].y)*rise
            let impact=r[4].w
            for i in 0..<42 { r[i]=origin.rows[i]+(r[i]-origin.rows[i])*rise }
            let face=simd_normalize(SIMD2(r[3].x,r[3].y))
            let tilt=simd_normalize(SIMD2(r[3].z,r[3].w))
            r[3]=Row(face.x,face.y,tilt.x,tilt.y)
            r[4].w=impact
        }
        // Row 44 stores the coat selector and rear tail visibility.
        r.append(Row(0,raisedTail,0,0))
        self.rows = r
    }
}


private extension InkFrame {
    // Unwrapped angles keep the three fast revolutions continuous across ±π.
    static func pivot(_ m: inout CatMotion, _ action: Act, _ u: Double) {
        let spin = action == .spin
        let f = u * (spin ? 47 : 39)
        let degrees: [Double] = spin
            ? [0,-14,-32,-22,51,153,277,392,501,580,680,755,838,880,944,995,1022,1055,1079,1080]
            : [0,0,0,0,2,6,14,24,34,45,56,69,82,97,111,126,141,156,171,186,201,216,231,246,261,276,291,306,320,332,342,350,356,359,360]
        let i = min(Int(f), degrees.count-2)
        let t = min(1,f-Double(i))
        let a = degrees[i], b = degrees[i+1]
        let v0 = (b-degrees[max(0,i-1)])*0.5
        let v1 = (degrees[min(degrees.count-1,i+2)]-a)*0.5
        let angle = a+(b-a)*ease(t)+t*(1-t)*((1-t)*v0-t*v1)
        let weight = spin ? ease(f/3)*ease((20-f)/3) : ease((f-4)/3)*ease((35-f)/3)
        m.heading += angle * .pi/180
        m.tailHeading += angle * .pi/180 - weight*(spin ? 1.05 : 0.32)
        m.stride = weight*(spin ? 0.56 : 0.49)
        m.phase = spin ? f/4.1 : (f-4)/6.4+1
        m.runBlend=0
        m.settle=0
    }

    static func expression(_ r: inout [Row], _ m: CatMotion, _ action: Act, _ u: Double, startingHeading: Double) {
        let side=Float(sin(m.heading)), front=Float(cos(m.heading))
        func face(_ tilt: Float) {
            r[3].z=sin(tilt)
            r[3].w=cos(tilt)
        }
        // Only these clips use the inactive strike channels for frame and
        // expression ID. A positive impact value remains exclusive to taps.
        switch action {
        case .meow:
            let f=u*27
            // The head rises before the jaw fully opens. On release the
            // eyes open first, with two more frames of a narrowing mouth.
            let call=Float(ease((f-0.6)/4.2)*ease((25.7-f)/6.5))
            let steady=Float(ease(f/2)*ease((27-f)/2))
            r[4]=Row(1-Float(ease(f-2)*ease(23-f)),0,Float(f),-2)
            r[2].x += 4.1*side*call
            r[2].y -= 6.5*call
            r[1].y -= 1.5*call
            face(-side*0.36*call)
            // Keep the weight over the stationary feet while calling.
            for i in [9,15] {
                let lateral:Float=i==9 ? -1 : 1
                let dx=side*steady*(3.3-3.6*lateral*side)
                r[i+1].x+=0.5*dx-2.8*front*lateral*steady
                r[i+1].y+=3*steady
                r[i+2].x+=dx
                r[i+2].w+=1.2*steady
            }
            for i in 18...41 {
                let t=Float(i-18)/23
                let x=r[0].x-side*(13+31*t-25*t*t)
                r[i].x+=(x-r[i].x)*steady
                r[i].y+=(r[0].y-5-61*t-r[i].y)*steady
                r[i].w+=steady*(1.2-1.0*t)
            }
        case .purr:
            let f=u*39
            let joy=Float(ease(f-4)*ease((37-f)/1.2))
            let rumble=joy*sin(Float(f)*2.86)
            r[4]=Row(1-joy,0,Float(f),-3)
            r[2].x += rumble*1.1
            r[2].y -= joy*4.5
            r[1].y -= joy*2
            pivotSteps(&r,m,f,joy)
            face(0.045*rumble)
            // A high tail curves through depth as the haunches turn away.
            let sway=Float(ease((f-2)/5)*ease((37-f)/3))
            for i in 18...41 {
                let t=Float(i-18)/23
                let x=r[0].x-side*(12+12*t-8*t*t)-front*t*(14*t+2)
                let y=r[0].y-4-(55+7*front-7*side)*t
                r[i].x += sway*(x-r[i].x)
                r[i].y += sway*(y-r[i].y)
                r[i].z=sway*max(0,-front)*min(1,t*2.4)
            }
        case .stretch:
            let f=u*24
            let dragging=m.dragPull>0
            let hold=dragging ? Float(m.dragPull) : Float(ease(24-f))
            let blink=Float(ease(f-11)*ease(13-f))*hold
            r[4].x += ((1-blink)-r[4].x)*hold
            r[5].w=max(r[5].w,blink)
            r[2].y+=6*hold
            r[2].x-=side*7*hold
            r[1].y+=5*hold
            for i in [9,15] {
                let sign:Float=i==9 ? -1 : 1
                if !dragging {
                    r[i+2].x += side*6*hold
                    r[i+2].y -= 13*hold
                }
                r[i+1].x += 4*side*hold
                // The lower target of the regular stretch is lifted after
                // posing the elbow. Keep the same bend for a ground grab.
                r[i+1].y += (dragging ? 16 : 9)*hold
                r[i+1].w=0
                r[i+2].w-=0.5*hold
                r[i].x+=sign*front*hold
            }
            if dragging {
                // Only the hind pair steps. During stance the pad travels back
                // exactly as far as the body moves. Fold the hock on the return.
                for i in [6,12] {
                    let phase=(m.phase+(i==6 ? 0 : 0.5)).truncatingRemainder(dividingBy:1)
                    let swing=max(0,2*phase-1)
                    let arc=sin(.pi*swing)
                    let lift=Float(9*arc*arc*m.dragStride)*hold
                    let step=Float((0.25-phase+ease(swing))*CatMotion.dragStrideLength*m.dragStride)
                    let along=(step-5)*hold
                    let depth=front*along
                    r[i+2].x += side*along
                    r[i+2].y += depth*0.54-lift
                    r[i+2].z += depth+0.54*lift
                    r[i+1].x += side*(0.5*along-0.52*lift)
                    r[i+1].y += 0.27*depth-0.58*lift
                }
            }
            face(atan2(r[3].z,r[3].w)*(1-hold)-side*0.14*hold)
            for i in 18...41 {
                let t=Float(i-18)/23
                let swing=sin(Float(u*2 * .pi)-0.75*t)
                let x=r[0].x-side*(13+17*t-13*t*t)+front*15*t*t*swing
                let y=r[0].y-4-61*t+5*t*swing
                r[i].x += hold*(x-r[i].x)
                r[i].y += hold*(y-r[i].y)
            }
        case .spin:
            let f=u*47
            let blink=Float(ease(f-42)*ease(46-f))
            r[4]=Row(1-blink,0,Float(f),-4)
            r[5].w=max(r[5].w,blink)
            let wobble=Float(ease((f-16)/3)*ease((27-f)/3))
            let tip=Float(sin((f-18)*0.71))*wobble
            let dip=Float(cos((f-20.5)*0.78))*wobble
            let lunge=Float(ease((f-17)/3)*ease((24-f)/2))
            r[2].x += 9*side*lunge
            r[2].y += 12*dip+5*lunge
            r[1].y += 7*dip
            face(-0.56*side*tip)
            let whirl=Float(ease(f/4)*ease((20-f)/4))
            let leap=Float(ease((f-21)/2)*ease((26-f)/2))
            for i in [0,1,2,6,7,8,9,10,11,12,13,14,15,16,17] {
                r[i].y -= 9*leap
            }
            let crouch=Float(ease(f/2)*ease((5-f)/2))
            r[2].y += 10*whirl+7*crouch
            r[1].y += 4*whirl
            r[0].y += 4*whirl
            // Drop the centre of gravity on entry. On the third turn the
            // leading legs splay, then only the far paw reaches to break the fall.
            let spread=Float(ease((f-9)/2)*ease((15-f)/3))
            for i in [6,9,12,15] {
                let fore=i==9 || i==15
                let sign:Float=i<12 ? -1 : 1
                let diagonal=fore ? sign : -sign
                let lift=whirl*max(0,diagonal*sin(Float(f-5)*1.79))*10
                let far=sign == (sin(startingHeading)>0 ? 1 : -1)
                let step=fore ? (far ? 27 : -2)*lunge : 0
                let dx=side*step+(fore ? 1 : 0.2)*sign*front*spread*13
                let dy = -lift-(fore && far ? lunge*8 : 0)
                r[i+2].x += dx
                r[i+2].y += dy
                r[i+1].x += 0.55*dx
                r[i+1].y += 0.4*dy
                r[i+2].z -= 0.54*dy
                if fore {
                    let brace=whirl*pow(max(0,front),6)
                    let x=side*21+sign*(10+15*spread)
                    let y:Float=3-5*spread
                    r[i+2].x += brace*(x-r[i+2].x)
                    r[i+2].y += brace*(y-r[i+2].y)
                }
                if f<5 {
                    let x=side*(fore ? 18 : -18)+front*sign*8
                    r[i+2].x += (x-r[i+2].x)*crouch
                }
            }
            if f>23 && f<44 { fall(&r,f,side>0 ? -1 : 1) }
            if f<28 { spinTail(&r,f,side,front) }
        default: break
        }
    }

    // A pivot swings the paws around the body. Alternate planted diagonal
    // pairs and draw the airborne toe inwards as it clears the opposite leg.
    static func pivotSteps(_ r: inout [Row], _ m: CatMotion, _ f: Double, _ joy: Float) {
        let strength=joy*Float(ease((f-4)/2)*ease((35-f)/3))
        let rate=ease((f-4)/6)*ease((35-f)/7) * Double.pi/12
        for i in [6,9,12,15] {
            let fore=i==9 || i==15
            let sign:Double=i<12 ? -1 : 1
            let phase=(f-7.9)/5.7 + ((i==9 || i==12) ? 0 : 0.5)
            let phaseInStep=phase-floor(phase)
            let swing=max(0,2*phaseInStep-1)
            let lift=pow(sin(.pi*swing),2)
            let angle=m.heading+rate*5.7*(0.25-phaseInStep+ease(swing))
            let along=(fore ? 20.0 : -18.0)*(1-0.22*lift)
            let across=sign*(11.8+2*lift)
            let x=Float(across*cos(angle)+along*sin(angle))
            let depth=Float(along*cos(angle)-across*sin(angle))
            let height=Float(6.5+11*lift)
            let dx=(x-r[i+2].x)*strength
            let dy=(depth*0.54-height-r[i+2].y)*strength
            r[i+2].x+=dx
            r[i+2].y+=dy
            r[i+2].z+=(depth+height*0.54-r[i+2].z)*strength
            r[i+1].x+=dx*0.5
            r[i+1].y+=dy*0.48
        }
    }

    // Local tail keys give backward reach, lateral sweep, rise and bow.
    // Integrate a smooth cubic path from the rump through the trailing tip.
    static func spinTail(_ r: inout [Row], _ f: Double, _ side: Float, _ front: Float) {
        let keys:[Row]=[
            Row(21,0,66,5),Row(28,1,62,6),Row(32,2,54,6),Row(34,0,48,7),
            Row(32,12,64,4),Row(35,-14,34,12),Row(48,-15,42,6),
            Row(33,-49,34,5),Row(35,-39,8,5),Row(33,-56,12,0),
            Row(31,-44,37,16),Row(34,-43,35,2),Row(32,-40,22,4),
            Row(42,-48,6,3),Row(40,-44,11,0),Row(41,-32,25,0),
            Row(29,-15,40,14),Row(16,-18,44,19),Row(20,-7,50,15),
            Row(40,12,54,5),Row(48,30,38,0),Row(45,20,27,0),
            Row(41,12,34,1),Row(28,2,49,7),Row(13,-30,53,14),
            Row(10,-45,52,13),Row(14,-44,35,16),Row(32,-3,12,16),Row(45,6,7,2)]
        let j=min(Int(f),keys.count-2), t=min(1,Float(f)-Float(j))
        let a=keys[j], b=keys[j+1]
        let v0=(b-keys[max(0,j-1)])*0.5, v1=(keys[min(j+2,keys.count-1)]-a)*0.5
        let key=a+(b-a)*(t*t*(3-2*t))+(v0*(1-t)-v1*t)*(t*(1-t))
        let weight=Float(ease(f)*ease(28-f))
        for i in 18...41 {
            let u=Float(i-18)/23
            let bow=4*u*(1-u)
            let x=r[0].x-side*(10+(key.x-10)*u+key.w*bow)+front*key.y*u
            let y=r[0].y-4-(key.z-4)*u+key.w*bow*0.5
            r[i].x += weight*(x-r[i].x)
            r[i].y += weight*(y-r[i].y)
            r[i].z=weight*max(0,-front)*min(1,2.5*u)
        }
    }

    // Brace on the forelegs, flop onto the back, kick, then roll up onto
    // the haunches. The tip reaches the floor after the rump.
    static func fall(_ r: inout [Row], _ f: Double, _ mirror: Float) {
        let load=Float(ease((f-23)/3)*ease((44-f)/2))
        let back=Float(ease((f-26)/2.8)*ease((41.6-f)/2.9))
        let up=Float(ease((f-39)/3))
        let kick=Float(sin((f-29)*1.53))*back
        func joint(_ i:Int,_ x:Float,_ y:Float,_ radius:Float) {
            r[i].x += load*(x*mirror-r[i].x)
            r[i].y += load*(y-r[i].y)
            r[i].w += load*(radius-r[i].w)
        }
        joint(0,19-7*back-11*up,-25-3*back+9*up,16-1.5*back)
        joint(1,-18,-19-4*back+9*up,16-2*back)
        joint(2,-32-11*back+9*up,-36+12*back+13*up,24)
        let start=atan2(r[3].x,r[3].y)
        let delta=mirror*(-0.86+1.48*back)-start
        let yaw=start+atan2(sin(delta),cos(delta))*load
        let roll=mirror*(-0.44-1.91*back)*load
        r[3]=Row(sin(yaw),cos(yaw),sin(roll),cos(roll))
        r[5].z*=1-load
        for i in [6,9,12,15] {
            let fore=i==9 || i==15
            let s:Float=i<12 ? -1 : 1
            let x:Float=fore ? -19-3*back : 20-13*back
            let direction:Float=fore ? -1 : 1
            let pad=x+s*(6-4*back)+direction*(9-4*back)-10*up
            let y:Float=(fore ? 7 : -2)-back*(fore ? 72 : 61)+kick*s*2
            // The near pair folds across the belly. Only the far pair
            // points skyward, with the wrist curled and the hock straight.
            let near=s*mirror>0
            let toeX:Float=near ? (fore ? -21 : 20) : (fore ? -31+kick*1.5 : 12)
            let toeY:Float=near ? (fore ? -17 : -26) : (fore ? -65 : -68)+kick*2.1
            let bendX:Float=near ? (fore ? -12 : 15) : (fore ? -20 : 3)
            let bendY:Float=near ? -18 : -48
            let reach=x+s*4+direction*10
            joint(i,x,-18-6*back,fore ? 9 : 10)
            joint(i+1,reach+(bendX-reach)*back,(y*0.6-7)*(1-back)+bendY*back,0)
            joint(i+2,pad+(toeX-pad)*back,y+(toeY-y)*back,7.1+(near ? 2.7 : 1.1)*back)
            let depth:Float=near ? 52 : -18
            for j in i...(i+2) { r[j].z += (depth-r[j].z)*back }
        }
        for i in 18...41 {
            let t=Float(i-18)/23
            let trail=Float(ease((f-26-0.6*Double(t))/1.9)*ease((42.5-f)/2.8))
            let x=26+t*(14+40*trail)-5*up
            let y = -24-39*t + trail*(36*t+3*sin(t*3.14)+3*t*kick)
            r[i].x += load*(x*mirror-r[i].x)
            r[i].y += load*(y-r[i].y)
        }
    }
}
