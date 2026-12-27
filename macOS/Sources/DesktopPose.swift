import Foundation
import simd

extension InkFrame {
    // x is the paw contact blend. y is left ear deflection, zw are spinner opacity and phase.
    static func accents(_ motion: CatMotion, _ action: Act, _ age: Double, _ time: Double) -> Row {
        let u = age/action.duration
        let contact = action.isTap ? ease((u-0.25)/0.15)*(1-ease((u-0.5)/0.46)) : 0
        let phase = time.truncatingRemainder(dividingBy:4)
        var ear = 0.0
        if [.idle,.sit,.lie,.sleep].contains(action) {
            let flick = ease((phase-2.08)/0.10) - 1.2*ease((phase-2.18)/0.12) + 0.2*ease((phase-2.30)/0.11)
            ear = flick * (action == .sleep ? 0.55 : 1)
        }
        let elapsed = motion.loadAge ?? (action == .load ? age : 0)
        let alpha = ease(elapsed/0.12)*ease((PointerState.loadDuration-elapsed)/0.16)
        return Row(Float(contact),Float(ear),Float(alpha),Float(elapsed/0.8))
    }

    // A bound has two short supports separated by flight. Each pair
    // covers one stride in floor coordinates, with a small lead between paws.
    static func bound(_ r: inout [Row], motion m: CatMotion) {
        let phase = (m.phase+0.5).truncatingRemainder(dividingBy:1)
        let beat = phase*2*Double.pi
        let reach = (1-cos(beat+0.42))*0.5
        let flight = cos(2*beat+1.68)
        let run = Float(m.runBlend)
        let side = sin(m.heading), forward = cos(m.heading)
        func place(_ i:Int, _ along:Double, _ height:Double, _ across:Double = 0) {
            let depth = along*forward-across*side
            let q = Row(Float(along*side+across*forward),Float(depth*CatMotion.depthScale-height),
                        Float(depth+height*CatMotion.depthScale),r[i].w)
            r[i] += (q-r[i])*run
        }
        let hip = -11-11*reach
        let chest = 15+4*reach
        let rise = 2.1*flight
        place(0,hip,28-6.2*sin(beat-0.32)+rise)
        place(1,chest,29+2*sin(beat)+rise)
        place(2,28+2*reach,47+2*sin(beat)+rise)
        for i in [6,9,12,15] {
            let fore = i==9 || i==15
            let sign = i<12 ? -1.0 : 1.0
            let contact = (fore ? 0.54 : 0.98)+0.025*sign
            let local = (phase+1-contact).truncatingRemainder(dividingBy:1)
            let stance = fore ? 0.30 : 0.22
            let u = max(0,(local-stance)/(1-stance))
            let step = u*u*(3-2*u)-local
            let lift = pow(sin(.pi*u),2)
            let toe = (fore ? 36.0 : 0.0)+step*CatMotion.boundLength
            let height = 6.4+lift*(fore ? 10 : 16+7*cos(.pi*u))
            let base = fore ? chest : hip
            let root = fore ? 29+2*sin(beat)+rise : 28-6.2*sin(beat-0.32)+rise
            place(i,base,root,sign*8)
            place(i+1,(base+toe)*0.5+(fore ? -4 : 3)*lift,(root+height)*0.5,sign*8)
            place(i+2,toe,height,sign*7.5)
        }
    }

    // In a rear view the lifted tail lies in front of the spine. Its
    // horizontal projection changes continuously as yaw crosses ±pi.
    static func rearTail(_ r: inout [Row], _ m: CatMotion, _ pose: CatPose,
                         _ sit: Float, _ low: Float, _ age: Double, _ wind: Float) -> Float {
        let rear=ease((-cos(pose.yaw)-0.25)/0.41)*(1-m.dragPull)*(1-Double(low))
        guard rear>0 else { return 0 }
        let side = -sin(pose.yaw)
        let sign=m.rearTailSide ?? (m.tailSide<0 ? -1.0 : 1.0)
        let hipX=Double(r[0].x), hipY=Double(r[0].y)
        let beat=m.phase*2*Double.pi
        let clock=pose.time*Double.pi/2
        let seat=m.seatTime ?? age
        let run=m.runBlend
        // Carry the lag of the hip as well as the free end through a turn.
        let lag=max(-0.25,min(0.25,sin(m.heading)-sin(m.tailHeading)))
        let swing=1-0.77*abs(side+lag)
        for i in 18...41 {
            let u=Double(i-18)/23
            let wave=13.5*cos(clock+0.6+1.45*(1-u))*(1-m.stride)
                + 13*sin(beat+0.5+1.6*(1-u))*m.stride
            let bend=sin(Double.pi*u)
            let x=side*(6+27*u+12*bend)+(wave*swing+Double(wind)*m.pawSide*5)*u*u
            let y=hipY+3-(50+2*cos(beat-1.3*u))*u+3*bend
            // In a bound the tail extends behind the cat, almost into
            // the camera when viewed straight on.
            let rx=side*(6+62*u)+7*sin(beat+0.5)*u*swing
            let ry=hipY+4-(6+16*sin(beat-0.3*u))*u
            let fall=Double(sit)*ease((seat-0.03-0.10*u)/0.37)
            let floorX=sign*(5+(45-4*cos(clock-1.1*u))*u)
            let floorY=hipY+3+(5-hipY)*u+5*sin(Double.pi*u)
            let follow=lag*(50+29*run)*u*u
            let tx=hipX+(x+(rx-x)*run+follow)*(1-fall)+floorX*fall
            let ty=(y+(ry-y)*run)*(1-fall)+floorY*fall
            r[i].x+=Float(rear)*(Float(tx)-r[i].x)
            r[i].y+=Float(rear)*(Float(ty)-r[i].y)
        }
        let tipFall=Double(sit)*ease((seat-0.13)/0.37)
        return Float(rear*(1-tipFall))
    }

    // Integrate local tangents from the hip, delaying the bend towards the tip.
    // Y is down, and side motion is foreshortened when viewed end-on.
    static func desktopTail(_ r: inout [Row], _ m: CatMotion, _ pose: CatPose,
                            _ action: Act, _ u: Double, _ sit: Float, _ low: Float) {
        let side = sin(pose.yaw), forward = cos(pose.yaw)
        let lag = atan2(sin(m.tailHeading-m.heading),cos(m.tailHeading-m.heading))
        let rest = Double(min(1,sit+low))
        let run = m.runBlend
        let beat = m.phase * 2 * Double.pi
        let sway = pose.time * Double.pi/2
        let gait = m.stride
        let crouch = max(m.yarnPull,action == .stretch ? sin(u * .pi) : 0)
        let untuck = ease((u-0.315)/0.06)
        let tuck = action == .both ? ease((u-0.135)/0.065) * (1-untuck) : 0
        let centerTail = action == .both ? ease(u/0.20)*(1-ease((u-0.68)/0.23)) : 0
        let sign = m.tailSide
        let sweep=pose.sideWalk*(1-run)*(1-crouch)
        let restSide=pow(side,6)*(1-gait)*(1-rest)*(action.isTap ? 1-pose.pawVisibility : 1)
        // Project the tail through depth once per stride, with two smaller
        // bends following weight transfer from paw to paw.
        let projectedLength = 64 - 4.6*sin(beat+0.54) + 0.9*cos(2*beat+1.2)
        let tailLength = (64-7*gait-4*run)*(1-sweep)+projectedLength*sweep
        // Keep the base inside the rump. A small lift follows the pelvis
        // twice per cycle, before the flexion reaches the free end.
        let rootBeat = cos(2*beat-0.62)
        var x = Double(r[0].x)-side*(8+(7.0+0.8*rootBeat)*sweep+3.25*restSide)
        var y = Double(r[0].y)-3-forward*4+(2.55+0.65*rootBeat)*sweep+1.6*restSide
        let seatTime=m.seatTime ?? (action == .sit || action == .load ? pose.time : 0.56)
        // The tail stays on the floor while the shoulders drop, then wraps
        // around the paws. Waking reverses the order before the hips lift.
        let curlIn:Double
        switch action {
        case .lie: curlIn=ease((31*u-14)/12)
        case .wake: curlIn=1-ease((41*u-9)/5)
        case .roll,.spin: curlIn=0
        default: curlIn=ease((Double(low)-0.15)/0.80)
        }
        let hipX=Double(r[0].x), hipY=Double(r[0].y)
        var groundX=hipX+sign*(5+7*curlIn)
        var groundY=hipY-1-2*curlIn
        let depthScale=1.22+0.49*curlIn-0.50*sin(.pi*curlIn)
        for i in 18...41 {
            let f = Double(i-18)/23
            if i > 18 {
                let a = f-0.5/23
                let angle = pose.yaw+lag*a*a
                let swing = sin(sway-1.65*a) + 0.23*sin(2*sway-3.4*a)
                let stride = sin(beat-3.65*a+0.6)
                let curl = sin(2*sway-3*a+0.7)
                let walkPitch = 0.48 + 1.48*a + gait*(0.12+0.23*a)*stride
                let sprintPitch = 0.25 + 0.23*a - (0.22+0.10*a)*sin(beat-0.46*a)
                var pitch = walkPitch + run*(sprintPitch-walkPitch)
                pitch += a*(0.30*curl*(1-run)+0.28*crouch+0.36*m.settle)
                pitch += 0.31*forward*forward*(1-a)
                let stridePitch = 0.66+1.44*a-0.03*sin(2*beat)
                    + 0.26*a*cos(2*beat+0.05)-0.078*a*sin(beat)+0.036*a*curl
                pitch += sweep*(stridePitch-pitch)
                pitch -= tuck*(0.62+0.55*a)
                let lateral = 0.39*swing + 0.24*gait*stride + 0.19*curl*a
                let dx = -sin(angle)*cos(pitch) + cos(angle)*lateral*a
                let length = tailLength/23
                x += length*(dx*(1-tuck)+side*0.74*tuck)*(1-centerTail)
                y -= length*sin(pitch)*(1-0.25*tuck+0.16*centerTail*untuck)
                // Follow the floor around the haunch and tuck toward the chin.
                let hook=1.13-2.16*a+0.55*a*a+0.40*a*swing
                let wrap=0.58+3.12*a+0.08*a*curl
                let angleOnFloor=hook+(wrap-hook)*curlIn
                groundX += sign*(2.28+0.85*a*curlIn)*cos(angleOnFloor)
                groundY += depthScale*sin(angleOnFloor)
            }
            // A wave of flexion runs out from the root, followed by the tip.
            let drop=ease((seatTime-0.025-0.12*f)/(0.31+0.075*f))
            let land=min(rest,drop+Double(low))
            let flare=sin(.pi*land)*f
            r[i].x=Float(x+(groundX-x)*land+sign*13*flare)
            r[i].y=Float(y+(groundY-y)*land-6*flare)
            // Tail z stores how far this link has rolled in front of the belly.
            r[i].z=Float(curlIn*land*ease((f-0.09)/0.30))
            r[i].w=Float(1.8+2.9*(1-f)*(1-f)+0.80*curlIn*land+1.2*sweep*sin(.pi*f))
        }
    }
}

// Keep the body tucked across revolutions. The wheel controls pitch, while
// the cat's heading continues to define its local forward axis.
struct RollMotion {
    var turns = 0.0
    var tuck = 0.0
    private var direction = 1.0
    private var velocity = 0.0
    private var speed = 0.0
    private var quiet = 0.0
    private var landing: Double?

    static func preview(_ fraction: Double) -> RollMotion {
        var clip=RollMotion()
        // The 24-frame loop is already curled. Live wheel input eases in separately.
        clip.tuck=1
        clip.turns=fraction
        clip.velocity=1/Act.roll.duration
        return clip
    }

    mutating func update(dt: Double, scrolling: Bool, delta: Double) -> Bool {
        let filter=1-exp(-dt/0.065)
        speed += (min(6000,abs(delta)/dt)-speed)*filter
        if scrolling {
            quiet=0
            landing=nil
            if delta != 0 { direction=delta>0 ? 1 : -1 }
        } else { quiet += dt }
        if quiet>=0.16 && landing==nil {
            landing = direction>0 ? ceil(turns) : floor(turns)
        }
        if let target=landing, turns==target {
            velocity=0
            tuck=max(0,tuck-dt/0.24)
            return tuck>0
        }
        tuck=min(1,tuck+dt/0.16)
        let rate=1.15+1.85*ease((speed-250)/4250)
        let goal=direction*(landing == nil ? rate : 3.3)
        velocity += (goal-velocity)*filter
        turns += velocity*dt*ease(tuck)
        if let target=landing, (turns-target)*direction>=0 { turns=target }
        return true
    }
}

extension InkFrame {
    // Rotate each joint about the lateral axis through the belly, before
    // projecting to the screen. The head passes behind the back mid-roll.
    static func tumble(_ r: inout [Row], motion: CatMotion, roll: RollMotion) {
        let amount=ease(roll.tuck)
        guard amount>0 else { return }
        let pitch=roll.turns*2*Double.pi
        let c=cos(pitch), s=sin(pitch)
        let side=sin(motion.heading), front=cos(motion.heading)
        let floor=25.5+4.2*s*s
        func move(_ i: Int,_ x: Double,_ forward: Double,_ up: Double,_ radius: Double, blend: Double?=nil) {
            let along=c*forward+s*up
            let height=floor+c*up-s*forward
            let depth=along*front-x*side
            let point=Row(Float(x*front+along*side),Float(depth*CatMotion.depthScale-height),
                          Float(depth+height*CatMotion.depthScale),Float(radius))
            r[i] += (point-r[i])*Float(blend ?? amount)
        }
        move(0,0,-13,-3,22)
        move(1,0,1,3,20)
        move(2,0,14,1,21)
        for root in [6,9,12,15] {
            let fore=root==9 || root==15
            let sign: Double=root<12 ? -1 : 1
            let flex=1.3*sin(pitch+(fore ? 0 : .pi/2))
            move(root,sign*7,fore ? 4 : -9,0,fore ? 8 : 9)
            move(root+1,sign*9,fore ? 10 : -13,-11+flex,0)
            move(root+2,sign*7.5,fore ? 6 : -3,-17+flex,6.7)
        }
        // The tail curves under the hind feet. Its tip trails the haunch.
        for i in 18...41 {
            let f=Double(i-18)/23
            let a=0.07+2.63*f+0.10*f*sin(pitch-1.9*f)
            let blend=ease(min(1,roll.tuck*(1.32-0.32*f)))
            move(i,4*sin(.pi*f),-24*cos(a),-21*sin(a),2+2.5*(1-f),blend:blend)
            r[i].z=Float(0.55*blend*ease((f-0.15)/0.45)*ease((Double(r[i].z-r[0].z)-2)/12))
        }
        let tilt=atan2(Double(r[3].z),Double(r[3].w))*(1-amount)
        let face=atan2(Double(r[3].x),Double(r[3].y))
        let yaw=face+amount*atan2(sin(motion.heading-face),cos(motion.heading-face))
        r[3]=Row(Float(sin(yaw)),Float(cos(yaw)),Float(sin(tilt)),Float(cos(tilt)))
        r[5].z *= Float(1-amount)
        // Negative gait.w selects the pitch projection in the desktop shader.
        r[5].w = -Float(amount)
        r[43].z=Float(c)
        r[43].w=Float(s)
    }
}
