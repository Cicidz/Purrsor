import AppKit
import ImageIO
import UniformTypeIdentifiers
import Metal
import simd

@main struct Verify {
    // Exercise WindowServer failure paths without changing the desktop cursor.
    static func verifyPointer() {
        final class Cursor: CursorBackend {
            var allowed=true, active=false, canHide=true, canShow=true
            var initiallyHidden=false, overridden=false, query=true, ignoreHide=false
            var hides=0, shows=0
            var visible:Bool? { query ? overridden || ignoreHide || (!initiallyHidden && hides==shows) : nil }
            func background(_ on:Bool) -> Bool { active=on && allowed; return active == on }
            func hide() -> Bool {
                precondition(active && hides==shows)
                guard canHide else { return false }
                hides+=1
                return true
            }
            func show() -> Bool {
                precondition(active && hides==shows+1)
                guard canShow else { return false }
                shows+=1
                overridden=false
                return true
            }
        }
        for hidden in [false,true] {
            let cursor=Cursor()
            cursor.initiallyHidden=hidden
            let pointer=SystemPointer(backend:cursor)
            for frame in 0..<120 { precondition(pointer.update(at:Double(frame)/60)) }
            precondition(cursor.hides==1)
            // Repeated app/arrow/I-beam/hand changes, even on consecutive frames.
            for frame in 0..<120 {
                cursor.overridden=true
                precondition(pointer.update(at:2+Double(frame)/60) && !pointer.blocked)
                precondition(cursor.hides==frame+2 && cursor.shows==frame+1)
            }
            cursor.canShow=false
            cursor.overridden=true
            precondition(!pointer.update(at:4) && pointer.acquired && cursor.hides==121)
            pointer.restore()
            precondition(pointer.acquired && cursor.active)
            cursor.canShow=true
            pointer.restore()
            pointer.restore()
            precondition(!pointer.acquired && !cursor.active && cursor.visible == !hidden)
            precondition(cursor.hides==cursor.shows)
        }
        do {
            let cursor=Cursor()
            let pointer=SystemPointer(backend:cursor)
            precondition(pointer.update(at:0))
            cursor.ignoreHide=true
            precondition(!pointer.update(at:1,activated:true) && pointer.acquired)
            cursor.ignoreHide=false
            cursor.overridden=true
            precondition(pointer.update(at:1+1.0/60) && cursor.hides==3 && !pointer.blocked)
            cursor.ignoreHide=true
            for frame in 0..<6 { precondition(!pointer.update(at:2+Double(frame)/60)) }
            precondition(!pointer.update(at:2.11) && pointer.blocked && !cursor.active)
            precondition(!pointer.update(at:2.15) && cursor.hides==9 && cursor.shows==9)
            cursor.ignoreHide=false
            // Foreground activation cancels the old application's cooldown.
            precondition(pointer.update(at:2.16,activated:true) && !pointer.blocked)
            precondition(pointer.update(at:2.17,activated:true) && cursor.hides==10)
            pointer.restore()
            precondition(cursor.hides==10 && cursor.shows==10)
        }
        do {
            let cursor=Cursor()
            let pointer=SystemPointer(backend:cursor)
            cursor.overridden=true
            for frame in 0..<6 { precondition(!pointer.update(at:Double(frame)/60)) }
            precondition(cursor.hides==1 && cursor.shows==0)
            cursor.overridden=false
            precondition(pointer.update(at:0.1) && !pointer.blocked)
            cursor.overridden=true
            precondition(pointer.update(at:0.11) && cursor.hides==2)
        }
        do {
            // An inactive window may receive an activation while cooling down.
            let cursor=Cursor()
            let pointer=SystemPointer(backend:cursor)
            cursor.allowed=false
            precondition(!pointer.update(at:0) && pointer.waiting(at:0.2))
            cursor.allowed=true
            cursor.ignoreHide=true
            pointer.foregroundChanged()
            precondition(!pointer.waiting(at:0.2) && !pointer.update(at:0.2))
            cursor.ignoreHide=false
            cursor.overridden=true
            precondition(pointer.update(at:0.22))
            cursor.ignoreHide=true
            precondition(!pointer.update(at:0.24) && pointer.blocked && !pointer.acquired)
            precondition(pointer.waiting(at:0.4) && cursor.shows==cursor.hides)
            cursor.ignoreHide=false
            precondition(pointer.update(at:0.5))
            cursor.ignoreHide=true
            precondition(!pointer.update(at:0.52) && pointer.waiting(at:0.99))
            pointer.foregroundChanged()
            precondition(!pointer.update(at:0.6) && !pointer.blocked && pointer.acquired)
            cursor.ignoreHide=false
            precondition(pointer.update(at:0.62))
            pointer.restore()
            precondition(cursor.hides==cursor.shows)
        }
        let cursor=Cursor()
        do {
            let pointer=SystemPointer(backend:cursor)
            cursor.query=false
            precondition(!pointer.update(at:0) && !cursor.active)
            cursor.query=true
            cursor.allowed=false
            precondition(!pointer.update(at:1) && !pointer.acquired)
            cursor.allowed=true
            cursor.canHide=false
            precondition(!pointer.update(at:2) && !cursor.active)
            cursor.canHide=true
            precondition(pointer.update(at:3) && cursor.hides==1)
            cursor.query=false
            precondition(!pointer.update(at:3.1) && !pointer.acquired && !cursor.active)
            cursor.query=true
            precondition(pointer.update(at:4.2) && cursor.hides==2)
        }
        precondition(!cursor.active && cursor.shows==2)
        print("Foreground activation, next-tick recovery, 120 consecutive overrides per initial visibility, persistent failure backoff, delayed hide, failed show and balanced teardown passed")
    }

    static func verifySuspension() {
        let pauses=[NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                    NSWorkspace.sessionDidResignActiveNotification]
        let resumes=[NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification]
        for i in 0..<3 {
            var state=WorkspaceSuspension()
            precondition(state.changed(by:pauses[i]) && state.suspended)
            precondition(!state.changed(by:pauses[i]))
            for j in 0..<3 where i != j { precondition(!state.changed(by:resumes[j]) && state.suspended) }
            precondition(state.changed(by:resumes[i]) && !state.suspended)
        }
        let orders=[[0,1,2],[0,2,1],[1,0,2],[1,2,0],[2,0,1],[2,1,0]]
        for start in orders {
            for end in orders {
                var state=WorkspaceSuspension()
                for (index,i) in start.enumerated() {
                    precondition(state.changed(by:pauses[i]) == (index==0) && state.suspended)
                }
                for (index,i) in end.enumerated() {
                    precondition(state.changed(by:resumes[i]) == (index==2))
                    precondition(!state.changed(by:resumes[i]) && state.suspended == (index<2))
                }
            }
        }
        let afterWake:[UInt32]=[15,7,2,20]
        var input=MouseInput(counts:afterWake)
        precondition(input.sample(counts:afterWake,buttons:0) == (0,0,false))
        precondition(input.sample(counts:[16,7,2,21],buttons:1) == (1,1,true))
        print("Three suspension pairs, duplicate notifications, 36 overlapping orders and wake counter reset passed")
    }

    static func verifySteering() {
        for hz in [30,60,120] {
            let dt=1/Double(hz)
            func move(_ pet:inout PointerState,_ x:Double,_ y:Double) {
                pet.update(delta:CGPoint(x:x,y:y),dt:dt,buttons:0,clicks:0,scroll:false,volume:false,scale:0.62)
            }
            var still=PointerState()
            for _ in 0..<hz/3 { move(&still,0,0) }
            for n in 0..<hz {
                move(&still,n%2==0 ? 1 : -1,0)
                precondition(still.act == .idle && still.cat.stride==0)
            }
            // Returning to the loading pose should turn through the front.
            var loading=PointerState()
            loading.toggleLoad()
            for _ in 0..<hz { move(&loading,90*dt,-90*dt) }
            precondition(loading.cat.heading>2.5)
            for _ in 0..<hz {
                move(&loading,0,0)
                precondition(loading.cat.heading > -1 && loading.cat.heading<2.8)
            }
            precondition(loading.act == .load && abs(loading.cat.heading+0.84)<0.001)
            for degrees in stride(from:0,to:360,by:15) {
                let a=Double(degrees) * .pi/180, x=cos(a), y=sin(a)
                let aim=atan2(x,y/CatMotion.depthScale)
                var moving=PointerState()
                for _ in 0..<hz { move(&moving,x*120*dt,y*120*dt) }
                for gap in [0, max(1,hz/12)] {
                    var pet=moving
                    let start=pet.cat.groundAnchor
                    if gap>0 {
                        for n in 0..<hz*2 {
                            let d:Double=n%gap==0 ? (n/gap%2==0 ? -2 : 2) : 0
                            move(&pet,d*x,d*y)
                            let p=pet.cat.groundAnchor
                            precondition(hypot(p.x-start.x,p.y-start.y)<0.1)
                        }
                    }
                    // A real U-turn must complete, including when aiming straight up.
                    for n in 1...hz {
                        move(&pet,-x*120*dt,-y*120*dt)
                        if Double(n)*dt>=0.35 { precondition(cos(pet.cat.heading-aim) < -0.96) }
                    }
                }
            }
            for vertical in [true,false] {
                var pet=PointerState()
                for _ in 0..<hz { move(&pet,vertical ? 0 : 120*dt,vertical ? 120*dt : 0) }
                let gap=max(1,Int((0.15*Double(hz)).rounded()))
                for n in 0..<hz*2 {
                    let d=(Double(n+1)*14*dt).rounded()-(Double(n)*14*dt).rounded()
                    let wobble:Double=n%gap==0 ? (n/gap%2==0 ? 1 : -1) : 0
                    move(&pet,vertical ? wobble : d,vertical ? d : wobble)
                    precondition(abs(pet.cat.heading-(vertical ? 0 : .pi/2))<0.005)
                }
            }
        }
        print("Small reversals, lateral jitter and 24 full turns at 30/60/120 Hz passed")
    }

    static func verifySlowMotionAndClicks() {
        for hz in [30,60,120] {
            let dt=1/Double(hz)
            // Replay rounded samples, including empty frames between one-point moves.
            for (vx,vy) in [(5.0,0.0),(6.0,6.0),(12.0,6.0)] {
                var pet=PointerState(), last=CGPoint.zero
                for n in 0...hz*5 {
                    let t=Double(n)*dt
                    let p=CGPoint(x:(vx*t).rounded(),y:(vy*t).rounded())
                    let heading=pet.cat.heading
                    pet.update(delta:CGPoint(x:p.x-last.x,y:p.y-last.y),dt:dt,
                               buttons:0,clicks:0,scroll:false,volume:false)
                    if n>hz*2 {
                        precondition(pet.act == (vx==5 ? .idle : .walk))
                        precondition(abs(pet.cat.heading-heading)<0.09 && pet.cat.turn==nil)
                    }
                    last=p
                }
            }
            for speed in [12.0,30.0,60.0] {
                var pet=PointerState(), last=0.0
                for n in 0...hz*3 {
                    let x=(speed*Double(min(n,4*hz-n))*dt).rounded()
                    pet.update(delta:CGPoint(x:x-last,y:0),dt:dt,buttons:0,clicks:0,scroll:false,volume:false)
                    if n>hz { precondition(pet.act == .walk) }
                    last=x
                }
                precondition(sin(pet.cat.heading) < -0.95)
            }
            // A fast pass must not lend momentum to the next isolated tick.
            for mode in 0...2 {
                var pet=PointerState()
                func move(_ dx:Double) {
                    pet.update(delta:CGPoint(x:dx,y:0),dt:dt,buttons:0,clicks:0,scroll:false,volume:false)
                }
                let speed=mode==0 ? 300.0 : mode==1 ? 100.0 : 12.0
                for n in 1...hz {
                    move((speed*Double(n)*dt).rounded()-(speed*Double(n-1)*dt).rounded())
                }
                if mode==0 {
                    for _ in 0..<(hz*2/5) { move(0) }
                    move(-1)
                    precondition(pet.act == .idle)
                } else if mode==1 {
                    var stopped=false
                    for n in 1...hz*2 {
                        move(n % Int((Double(hz)*0.19).rounded())==0 ? 1 : 0)
                        if pet.act == .idle { stopped=true }
                        if stopped { precondition(pet.act == .idle) }
                    }
                    precondition(stopped)
                } else {
                    for n in 0..<24 {
                        move(n%2==0 ? -1 : 1)
                        for _ in 1..<max(2,hz/12) { move(0) }
                        precondition(sin(pet.cat.heading)>0.99)
                    }
                }
            }
            for key in [1,2,4] {
                let latency=key==4 ? hz/30 : max(1,hz/60)
                for second in [-1,1,hz/10] {
                    var pet=PointerState(), impacts=[Int](), starts=[Int]()
                    let idle=InkFrame(desktop:pet.cat,action:.idle,age:0,time:0)
                    var contact=false, end=0
                    for n in 0..<hz {
                        let down=n==0 || n==second ? key : 0
                        pet.update(delta:.zero,dt:dt,buttons:down,clicks:down,scroll:false,volume:false)
                        if !pet.act.isTap { end=n; break }
                        let frame=InkFrame(desktop:pet.cat,action:pet.act,age:pet.age,time:Double(n)*dt)
                        if pet.age==0 {
                            starts.append(n)
                            let toe=key==2 ? 11 : 17
                            precondition(idle.rows[toe].y-frame.rows[toe].y>20 && frame.rows[42].x==0)
                        }
                        let hit=frame.rows[42].x==1
                        if hit && !contact {
                            impacts.append(n)
                            precondition(pet.cat.impactAge==0 && frame.rows[4].w==0)
                        }
                        contact=hit
                    }
                    // Show one landing before replaying an early second press.
                    let expected=second<0 ? [0] : [0,max(second,latency+1)]
                    precondition(starts==expected && impacts==expected.map { $0+latency })
                    let recovery=Double(end-starts.last!)*dt
                    let returnTime = key==4 ? 0.227 : 0.206
                    let expectedRecovery = (Double(latency) + ceil(returnTime/dt))*dt
                    precondition(abs(recovery-expectedRecovery) < 0.001)
                }
            }
        }
        print("Slow steps, first-frame lift, next-tick taps at 60 Hz, 33 ms pounces, queued and 100 ms pairs passed at 30/60/120 Hz")
    }

    static func verifySleepClick() {
        for hz in [30,60,120] {
            let dt=1/Double(hz)
            for heading in [-1.32,-0.84,-0.52,0.84] {
                var bed=PointerState()
                bed.cat.heading=heading
                bed.cat.tailHeading=heading
                if heading>0 { bed.restRoom=CGRect(x:-120,y:-120,width:120,height:240) }
                for _ in 0..<5*hz { bed.update(delta:.zero,dt:dt,buttons:0,clicks:0,scroll:false,volume:false) }
                precondition(bed.act == .sleep)
                for key in [1,2] {
                    var pet=bed, awake=PointerState()
                    awake.cat=bed.cat
                    awake.cat.resting = .zero
                    awake.cat.seatTime=0
                    var prev=InkFrame(desktop:bed.cat,action:bed.act,age:bed.age,time:5)
                    var hit=false
                    for n in 0...hz/10 {
                        let down=n==0 ? key : 0
                        let time=5+Double(n+1)*dt
                        pet.update(delta:.zero,dt:dt,buttons:down,clicks:down,scroll:false,volume:false)
                        awake.update(delta:.zero,dt:dt,buttons:down,clicks:down,scroll:false,volume:false)
                        let f=InkFrame(desktop:pet.cat,action:pet.act,age:pet.age,time:time)
                        let normal=InkFrame(desktop:awake.cat,action:awake.act,age:awake.age,time:time)
                        let a=prev.rows[3], b=f.rows[3]
                        let turn=atan2(b.x*a.y-a.x*b.y,b.x*a.x+b.y*a.y)
                        precondition(abs(turn)<(heading>0 ? 0.8 : 0.55))
                        if n==0 { precondition(f.rows[2].y<prev.rows[2].y && f.rows[42].z==0) }
                        precondition(f.rows[42].x==normal.rows[42].x && f.rows[4].w==normal.rows[4].w)
                        if f.rows[42].x==1 {
                            let toe=f.rows[key==1 ? 17 : 11], point=Overlay.anchor(f,action:pet.act)
                            precondition(hypot(point.x-Double(toe.x),point.y-Double(toe.y+toe.w))<0.01)
                            for i in 0...3 { precondition(simd_distance(f.rows[i],normal.rows[i])<0.001) }
                            precondition(f.rows[4].w>=0 && pet.cat.tapOrigin==nil)
                            hit=true
                            break
                        }
                        prev=f
                    }
                    precondition(hit)
                }
            }
        }
        print("Natural sleep to either paw, face continuity, matching awake contact and hotspot at 30/60/120 Hz passed")
    }

    static func verifyWakeHandoff() {
        for hz in [30,60,120] {
            let dt=1/Double(hz)
            var bed=PointerState()
            func step(_ state: inout PointerState,_ down:Int,_ clicks:Int,_ dx:Double=0) {
                state.update(delta:CGPoint(x:dx,y:0),dt:dt,buttons:down,clicks:clicks,scroll:false,volume:false)
            }
            func pose(_ s:PointerState,_ n:Int)->InkFrame {
                InkFrame(desktop:s.cat,action:s.act,age:s.age,time:5+Double(n)*dt)
            }
            for _ in 0..<5*hz { step(&bed,0,0) }
            for key in [1,2] {
                var early=bed, direct=bed
                step(&early,key,0)
                precondition(early.act == .sleep && pose(early,0).rows[4].w<0)
                for n in 1...hz/4 {
                    step(&early,key,n==1 ? key:0)
                    step(&direct,key,n==1 ? key:0)
                    let a=pose(early,n), b=pose(direct,n)
                    precondition(early.act==direct.act && early.age==direct.age)
                    for i in [0,1,2,3,4,11,17,42,43] { precondition(simd_distance(a.rows[i],b.rows[i])<0.001) }
                }
                precondition(pose(early,hz/4).rows[42].x==1)
                // Interrupt the very first lift with a drag or the opposite button.
                for drag in [false,true] where !drag || key==1 {
                    var pet=bed
                    step(&pet,key,key)
                    let before=pose(pet,1).rows[2]
                    for n in 1...hz/4 {
                        step(&pet,drag ? 1:3,!drag && n==1 ? 3-key:0,drag && n==1 ? 7:0)
                        let f=pose(pet,n+1)
                        if n==1 { precondition(abs(f.rows[2].y-before.y)<12) }
                        if drag { precondition(pet.isDragging && f.rows[4].w<0 && f.rows[42].x==0) }
                        else { precondition(pet.act == .both) }
                    }
                    precondition(pet.cat.tapOrigin==nil)
                    if !drag {
                        let f=pose(pet,hz/4+1), l=f.rows[17], r=f.rows[11]
                        let hit=f.tapAnchor
                        precondition(f.rows[42].x==1 && abs(hit.x-Double(l.x+r.x)/2)<0.01)
                        precondition(abs(hit.y-Double(l.y+l.w))<0.01 && abs(hit.y-Double(r.y+r.w))<0.01)
                    }
                }
            }
        }
        print("Early button mask, first-lift drag and two-paw handoff from sleep at 30/60/120 Hz passed")
    }

    static func verifyFloorMarks() {
        for hz in [30,60,120] {
            let dt=1/Double(hz)
            for button in [1,2,3,4] {
                var pet=PointerState(), flashes=0
                var prev=false
                for i in 0..<3*hz {
                    pet.update(delta:.zero,dt:dt,buttons:i<2*hz ? button:0,clicks:i==0 ? button:0,scroll:false,volume:false)
                    let pose=InkFrame(desktop:pet.cat,action:pet.act,age:pet.age,time:Double(i)*dt)
                    let lit=pose.rows[4].w>=0
                    if lit && !prev { flashes+=1 }
                    if i>=hz/2 { precondition(!lit) }
                    if i>=hz/2 && i<2*hz { precondition(pet.act.isTap && pose.rows[42].x==1) }
                    prev=lit
                }
                precondition(flashes==1)
            }
            var pet=PointerState()
            for i in 0..<hz {
                let dragging=i>=hz/10 && i<hz/2
                pet.update(delta:dragging ? CGPoint(x:9,y:0) : .zero,dt:dt,buttons:i<hz/2 ? 1:0,
                           clicks:i==0 ? 1:0,scroll:false,volume:false)
                if i>=hz/10 {
                    let frame=InkFrame(desktop:pet.cat,action:pet.act,age:pet.age,time:Double(i)*dt)
                    precondition(pet.isDragging==dragging && frame.rows[4].w<0 && pet.cat.impactAge==nil)
                }
            }
        }
        for action in [Act.left,.right,.both] {
            var pet=PointerState()
            pet.start(action,preview:true)
            for frame in 0...15 {
                let age=action.duration*Double(frame)/15
                let a=InkFrame(desktop:pet.cat,action:action,age:age,time:0)
                let b=InkFrame(desktop:CatMotion(),action:action,age:age,time:0)
                precondition(a.rows==b.rows)
            }
        }
        print("Two-second holds, release without replay, drag cancellation and explicit preview frames passed")
    }

    static func verifyTapHandoff() {
        for fps in [30,60,120] {
            var pet=PointerState()
            func step(_ dx:Double=0, buttons:Int=0, clicks:Int=0, wheel:Bool=false) {
                pet.update(delta:CGPoint(x:dx,y:0),dt:1/Double(fps),buttons:buttons,
                           clicks:clicks,scroll:wheel,volume:false)
            }
            func pose() -> InkFrame {
                InkFrame(desktop:pet.cat,action:pet.act,age:pet.age,time:0)
            }
            for drag in [false,true] {
                pet=PointerState()
                for _ in 0..<fps { step(4) }
                step(buttons:1,clicks:1)
                var previous=Overlay.anchor(pose(),action:pet.act)
                var switched=false, contacts=0
                for k in 1...fps {
                    let prior=pet.act
                    step(drag && k==fps/2 ? 7 : 0,buttons:drag ? 1 : 0,clicks:!drag && k==fps/6 ? 1 : 0)
                    let frame=pose(), point=Overlay.anchor(frame,action:pet.act)
                    if prior == .left && pet.age==0 && (drag ? pet.followsGround : pet.act == .left) {
                        precondition(hypot(point.x-previous.x,point.y-previous.y)<0.01)
                        switched=true
                    }
                    if pet.act == .left && frame.rows[42].x==1 {
                        let pad=frame.rows[17]
                        precondition(hypot(point.x-Double(pad.x),point.y-Double(pad.y+pad.w))<0.01)
                        contacts+=1
                    }
                    previous=point
                }
                precondition(switched && contacts>0 && pet.cat.tapHandoff==nil)
            }
            step(buttons:3,clicks:2)
            step(buttons:3)
            precondition(pet.act == .both)
            step(7,buttons:3)
            precondition(pet.act == .both && pet.cat.release==0)
            pet=PointerState()
            for _ in 0..<Int(1.6*Double(fps)) { step() }
            precondition(pet.act == .sit)
            step(wheel:true)
            precondition(pet.act == .roll && pose().rows[2].w>0.7)
        }
        print("Rightward double click, drag, chord reset, pad contact and seated roll at 30/60/120 Hz passed")
    }

    static func verifyYarnPreview() {
        for fps in [30,60,120] {
            var pet=PointerState()
            func step(_ dx:Double=0,_ dy:Double=0,buttons:Int=0,clicks:Int=0) {
                pet.update(delta:CGPoint(x:dx,y:dy),dt:1/Double(fps),buttons:buttons,
                           clicks:clicks,scroll:false,volume:false)
            }
            func noBall() {
                precondition(pet.act != .yarn && pet.cat.release==0 && pet.cat.yarnPull==0)
            }
            for lag in [-1,0,1] {
                pet=PointerState()
                pet.start(.yarn,preview:true)
                for _ in 0..<fps { step() }
                precondition(pet.act == .yarn && pet.cat.yarnTravel>54 && pet.cat.yarnPull>0.99)
                for k in 0..<fps {
                    step(0,k<1 ? 0 : 9,buttons:k>=1 ? 1 : 0,clicks:k==1+lag ? 1 : 0)
                    if k>=1 || lag == -1 { noBall() }
                    if k>=3 { precondition(pet.isDragging) }
                }
                for _ in 0..<fps { step(); noBall(); precondition(!pet.act.isTap) }
            }
            pet=PointerState()
            pet.start(.yarn,preview:true)
            for _ in 0...Int(Act.yarn.duration*Double(fps)) { step() }
            precondition(pet.act != .yarn && pet.cat.release>0)
            step(12,buttons:1,clicks:1)
            precondition(pet.act == .left)
            noBall()
            step(6,buttons:1)
            precondition(pet.act == .left)
            step(0.1,buttons:1)
            precondition(pet.isDragging)
            noBall()
        }
        print("Manual yarn preview, cancellation, drag threshold and release without a second tap at 30/60/120 Hz passed")
    }

    static func verifyPawChoice() {
        // Compare the projected torso, not only the yaw. A hand-specific
        // shoulder shift can reverse a diagonal lean without changing yaw.
        for k in 0..<16 {
            var cat=CatMotion()
            cat.heading=Double(k)*Double.pi/8
            cat.tailHeading=cat.heading
            cat.resting = .zero
            for gait in [Act.idle,.walk,.run] {
                cat.stride=gait == .idle ? 0 : 1
                cat.runBlend=gait == .run ? 1 : 0
                for i in 0..<16 {
                    let t=Act.left.duration*Double(i)/15
                    let left=InkFrame(desktop:cat,action:.left,age:t,time:t)
                    let right=InkFrame(desktop:cat,action:.right,age:t,time:t)
                    for j in [0,1] { precondition(simd_distance(left.rows[j],right.rows[j])<0.001) }
                    if i==6 {
                        for (pose,j) in [(left,17),(right,11)] {
                            let pad=pose.rows[j], hit=pose.tapAnchor
                            precondition(hypot(Double(pad.x)-hit.x,Double(pad.y+pad.w)-hit.y)<0.01)
                        }
                    }
                }
            }
        }
        // Reference diagonals at frames 4 (lift) and 6 (contact).
        for sign in [-1.0,1.0] {
            var cat=CatMotion()
            cat.heading=sign*Double.pi/4
            cat.tailHeading=cat.heading
            for action in [Act.left,.right] {
                let near=(action == .left) == (sign<0)
                let lift=InkFrame(desktop:cat,action:action,age:action.duration*4/15,time:0).rows
                let hit=InkFrame(desktop:cat,action:action,age:action.duration*6/15,time:0).rows
                let yaw=atan2(Double(lift[3].x),Double(lift[3].y))
                let turn=(yaw-cat.heading)*(-sign)
                precondition(near ? (0.36...0.50).contains(turn) : (-0.14...0.0).contains(turn))
                let tail=(lift[2].x-lift[41].x)*Float(sign)
                precondition(near ? tail>8 && tail<20 : tail>30)
                precondition(abs(lift[1].x-lift[0].x)<14 && lift[1].y<lift[0].y)
                precondition(abs(hit[1].x-hit[0].x)>18 && hit[1].y>hit[0].y+14)
            }
        }
        print("Matching left/right torso and pad contact for 16 headings, 16 frames, standing, walking and running passed")
        for fps in [30,60,120] {
            let dt=1/Double(fps)
            for k in 0..<8 {
                let yaw=Double(k)*Double.pi/4
                let delta=CGPoint(x:sin(yaw)*8,y:cos(yaw)*8*CatMotion.depthScale)
                var pet=PointerState()
                func step(_ d:CGPoint = .zero,_ buttons:Int=0,_ clicks:Int=0) {
                    pet.update(delta:d,dt:dt,buttons:buttons,clicks:clicks,scroll:false,volume:false)
                }
                func check(_ action:Act,_ p:InkFrame) {
                    precondition(abs(Double(p.rows[5].x)-sin(yaw))<0.001 && abs(Double(p.rows[5].y)-cos(yaw))<0.001)
                    if p.rows[42].x==1 {
                        let paw=p.rows[action == .right ? 11:17]
                        let point=Overlay.anchor(p,action:action)
                        precondition(hypot(point.x-Double(paw.x),point.y-Double(paw.y+paw.w))<0.01)
                    }
                }
                for moving in [false,true] {
                    pet=PointerState()
                    pet.cat.heading=yaw
                    if moving { for _ in 0..<fps { step(delta) } }
                    let original=pet
                    for key in [1,2] {
                        pet=original
                        var hits=[Act]()
                        var contact=false
                        for n in 0..<fps {
                            step(.zero,0,n==0 ? key : n==fps/6 ? 3-key : 0)
                            // Faster recovery can leave time for a separate idle turn.
                            if pet.cat.turn != nil {
                                precondition(pet.act == .idle && hits.count==2 && pet.age>=0.45)
                                break
                            }
                            precondition(abs(sin(pet.cat.heading-yaw))<0.001 && cos(pet.cat.heading-yaw)>0)
                            guard pet.act.isTap else { continue }
                            let p=InkFrame(desktop:pet.cat,action:pet.act,age:pet.age,time:Double(n)*dt)
                            check(pet.act,p)
                            if p.rows[42].x==1 && !contact { hits.append(pet.act) }
                            contact=p.rows[42].x==1
                        }
                        precondition(hits == (key==1 ? [.left,.right] : [.right,.left]))
                    }
                }
                pet=PointerState()
                pet.cat.heading=yaw
                if k==1 || k==7 {
                    // Both diagonal views need a visible forepaw beyond the cheek.
                    for action in [Act.left,.right] {
                        let raised=InkFrame(desktop:pet.cat,action:action,age:action.duration*4/15,time:0)
                        let paw=raised.rows[action == .right ? 11:17]
                        let sign:Float=action == .right ? -1:1
                        precondition(sign*(paw.x-raised.rows[2].x)>27)
                        precondition(raised.rows[41].y<raised.rows[0].y-28)
                    }
                }
                step(.zero,1,1)
                for _ in 0..<fps { step(delta,1) }
                precondition(pet.isDragging)
                step(.zero,2,2)
                for _ in 0..<fps/2 {
                    precondition(pet.act == .right && !pet.isDragging)
                    check(.right,InkFrame(desktop:pet.cat,action:pet.act,age:pet.age,time:pet.age))
                    step(.zero,2)
                }
                step()
                for _ in 0..<fps/3 { step() }
                precondition(pet.act == .idle && cos(pet.cat.heading-yaw)>0.999)
                // A two-paw pounce still turns front and settles diagonally.
                for chord in [3,4] {
                    pet=PointerState()
                    pet.cat.heading=yaw
                    step(.zero,0,chord)
                    var landed=false
                    while pet.act == .both {
                        let frame=InkFrame(desktop:pet.cat,action:.both,age:pet.age,time:pet.age)
                        if frame.rows[42].x==1 {
                            precondition(frame.rows[5].y>0.999)
                            landed=true
                        }
                        step()
                    }
                    precondition(landed && cos(pet.cat.heading+0.84)>0.998)
                }
            }
        }
        print("Eight headings, left/right chains, moving taps, drag interruption and pad contacts at 30/60/120 Hz passed")
    }

    static func verifyDragSteps() {
        var samples=0, maxDrift=0.0, maxGrip=0.0
        for hz in [30,60,120] {
            let dt=1/Double(hz)
            for direction in 0..<8 {
                let angle=Double(direction)*Double.pi/4
                let axis=CGPoint(x:sin(angle),y:cos(angle)*CatMotion.depthScale)
                var s=PointerState(), feet=FootContacts(), point=CGPoint.zero
                s.cat.heading=angle
                @discardableResult func step(_ d:Double,_ click:Int=0)->InkFrame {
                    let delta=CGPoint(x:axis.x*d,y:axis.y*d)
                    s.update(delta:delta,dt:dt,buttons:1,clicks:click,scroll:false,volume:false)
                    let old=point
                    point.x+=delta.x
                    point.y-=delta.y
                    s.advanceFeet(from:old,to:point,scale:1,dt:dt)
                    let raw=InkFrame(desktop:s.cat,action:s.act,age:s.age,time:s.age)
                    let f=feet.apply(raw,state:s,at:point,scale:1,dt:dt)
                    if s.cat.dragPull==1 {
                        for i in [11,17] { precondition(raw.rows[i]==f.rows[i]) }
                        let grip=(f.rows[11]+f.rows[17])*0.5
                        let hit=Overlay.anchor(f,action:s.act)
                        maxGrip=max(maxGrip,hypot(Double(grip.x)-hit.x,Double(grip.y)+2-hit.y))
                    }
                    return f
                }
                step(0,1)
                step(14)
                for sign in [1.0,-1.0] {
                    var last=[Int:CGPoint](), lifts=[Int]()
                    for n in 0..<2*hz {
                        let f=step(sign*88*dt)
                        guard sign<0 || n>=hz else { continue }
                        precondition(s.isDragging && s.cat.dragPull==1)
                        var support=0
                        for i in [8,14] {
                            let pad=f.rows[i]
                            let height=(pad.z*0.54-pad.y)/(1+0.54*0.54)
                            if n>=hz && height>12 && lifts.last != i { lifts.append(i) }
                            if height>5.8001 { last[i]=nil; continue }
                            support+=1
                            let now=CGPoint(x:point.x+Double(pad.x),y:point.y-Double(pad.y))
                            if let old=last[i] {
                                maxDrift=max(maxDrift,hypot(now.x-old.x,now.y-old.y))
                                samples+=1
                            }
                            last[i]=now
                        }
                        if n>=hz { precondition(support>0) }
                    }
                    precondition(lifts.count>=4)
                }
                let phase=s.cat.phase
                for _ in 0..<hz/2 { step(0) }
                let held=step(0)
                precondition(s.cat.phase==phase && s.cat.dragStride==0)
                for n in 0..<hz {
                    let f=step(n%2==0 ? 1 : -1)
                    for i in [8,14] { precondition(simd_distance(held.rows[i],f.rows[i])<0.01) }
                }
                precondition(abs(s.cat.phase-phase)<0.001)
            }
        }
        print("Drag steps and reversals at 30/60/120 Hz in eight directions:",samples,"support samples, max drift",maxDrift,"pt, grip error",maxGrip)
        precondition(samples>4000 && maxDrift<0.01 && maxGrip<0.01)
    }

    static func verifyDragPose() {
        for fps in [30,60,120] {
            let dt=1/Double(fps)
            for direction in 0..<8 {
                let angle=Double(direction)*Double.pi/4
                var pet=PointerState()
                pet.cat.heading=angle
                func step(_ d:Double=0, buttons:Int=1, clicks:Int=0) {
                    let delta=CGPoint(x:sin(angle)*d,y:cos(angle)*d*CatMotion.depthScale)
                    pet.update(delta:delta,dt:dt,buttons:buttons,clicks:clicks,scroll:false,volume:false)
                    pet.advanceFeet(from:.zero,to:CGPoint(x:delta.x,y:-delta.y),scale:1,dt:dt)
                }
                func checkGrip() -> InkFrame {
                    precondition(pet.isDragging && pet.act == .walk && pet.cat.dragPull==1)
                    precondition(pet.cat.yarnPull==0 && pet.cat.release==0)
                    let frame=InkFrame(desktop:pet.cat,action:pet.act,age:pet.age,time:pet.age)
                    for style in CatioStyle.allCases {
                        let pose=frame.styled(style)
                        let hit=Overlay.anchor(pose,action:pet.act)
                        let paws=(pose.rows[11]+pose.rows[17])*0.5
                        precondition(hypot(Double(paws.x)-hit.x,Double(paws.y)+2-hit.y)<0.01)
                    }
                    return frame
                }
                step(clicks:1)
                for _ in 0..<fps { step(16) }
                let moving=checkGrip()
                var neutral=pet.cat
                neutral.stride=0
                neutral.dragPull=0
                let stand=InkFrame(desktop:neutral,action:.idle,age:0,time:pet.age)
                // The standing profile already lowers the head by up to six units.
                let stretch=InkFrame(desktop:neutral,action:.stretch,age:pet.cat.dragTime,time:pet.age)
                for i in [1,2] {
                    precondition(moving.rows[i].y>stand.rows[i].y+15)
                    precondition(abs(moving.rows[i].y-stretch.rows[i].y)<0.01)
                }
                for _ in 0..<fps { step() }
                let still=checkGrip()
                precondition(pet.cat.stride<0.01)
                precondition(pet.cat.dragStride==0)
                step()
                let settled=checkGrip()
                for i in [8,14] { precondition(simd_distance(settled.rows[i],still.rows[i])<0.01) }
                // Dragging back to the press point must not release the grip.
                step(-16*Double(fps))
                _=checkGrip()
                step(buttons:0)
                precondition(!pet.isDragging && pet.cat.dragPull>0 && pet.cat.dragPull<1)
                for _ in 0..<fps/2 {
                    step(buttons:0)
                    precondition(!pet.act.isTap && pet.cat.release==0 && pet.cat.yarnPull==0)
                }
                precondition(pet.cat.dragPull==0 && pet.act == .idle)
            }
            var held=PointerState()
            func tick(_ dx:Double=0, buttons:Int=1, clicks:Int=0) {
                held.update(delta:CGPoint(x:dx,y:0),dt:dt,buttons:buttons,clicks:clicks,scroll:false,volume:false)
            }
            tick(clicks:1)
            let period=Int((Act.stretch.duration*Double(fps)).rounded())
            var tail:SIMD4<Float>?
            for n in 1...2*period {
                tick(n==1 ? 9 : 0)
                if n<period/2 { continue }
                let pose=InkFrame(desktop:held.cat,action:held.act,age:held.age,time:Double(n)*dt)
                precondition(held.isDragging && held.cat.dragPull==1 && held.cat.release==0)
                if n%period==period/2 { precondition(pose.rows[4].x<0.01) }
                if n%period==0 { precondition(pose.rows[4].x>0.99) }
                if let tail { precondition(hypot(tail.x-pose.rows[41].x,tail.y-pose.rows[41].y)<2) }
                tail=pose.rows[41]
            }
            let active=held
            tick(buttons:3,clicks:2)
            precondition(held.act == .both && !held.isDragging && held.cat.dragPull==0)
            tick(12,buttons:3)
            precondition(held.act == .both && held.cat.release==0)
            for buttons in [0,1] {
                held=active
                held.cancelDrag()
                tick(buttons:buttons)
                precondition(!held.isDragging && held.cat.dragPull==0 && held.cat.dragTime==0 && held.act == .idle)
                tick(6)
                precondition(!held.isDragging)
                tick(0.1)
                precondition(held.isDragging)
            }
        }
        print("Ground grip, settled legs, two cycles, chord, resume and release for three styles in eight directions at 30/60/120 Hz passed")
    }

    static func verifyRearTail() {
        for sign in [-1.0,1.0] {
            var cat=CatMotion()
            cat.tailSide=sign
            for yaw in [Double.pi,Double.pi-0.26,Double.pi+0.26] {
                cat.heading=yaw; cat.tailHeading=yaw
                for act in [Act.idle,.walk,.run,.sit,.load,.left,.right] {
                    cat.stride=(act == .walk || act == .run) ? 1 : 0
                    var minTip=Float.infinity, maxTip = -Float.infinity
                    for sample in 0..<32 {
                        cat.phase=Double(sample)/32
                        let age=cat.phase*act.duration
                        let r=InkFrame(desktop:cat,action:act,age:age,time:age).rows
                        let tip=Float(sign)*(r[41].x-r[0].x)
                        if act == .idle || act == .walk || act == .run {
                            let rise=r[0].y-r[41].y
                            precondition(abs(tip)<26)
                            if yaw == Double.pi { precondition(abs(tip)<15) }
                            if act == .run { precondition(abs(rise)<20) }
                            else { precondition((44...50).contains(rise)) }
                            precondition(r[44].y>0.99)
                        } else if act == .load || (act == .sit && age>0.56) {
                            precondition((45...55).contains(tip) && abs(r[41].y-8)<0.1)
                        } else if (act == .left || act == .right) && yaw == Double.pi {
                            precondition(abs(tip)<20)
                        }
                        precondition(abs(r[18].x-r[0].x)<7)
                        for i in 19...41 {
                            precondition(hypot(r[i].x-r[i-1].x,r[i].y-r[i-1].y)<5)
                        }
                        minTip=min(minTip,tip); maxTip=max(maxTip,tip)
                    }
                    if act == .walk || act == .run { precondition(maxTip-minTip>6) }
                    if yaw == Double.pi && (act == .idle || act == .walk) {
                        precondition(minTip < -10 && maxTip > 10)
                    }
                }
                cat.stride=0
                let sitting=InkFrame(desktop:cat,action:.sit,age:1,time:1)
                let loading=InkFrame(desktop:cat,action:.load,age:0,time:1)
                precondition(sitting.rows[18...41]==loading.rows[18...41])
            }
            cat.heading=sign*Double.pi
            cat.tailHeading=cat.heading
            var previous:SIMD4<Float>?
            for sample in 0...56 {
                let time=Double(sample)/100
                let frame=InkFrame(desktop:cat,action:.sit,age:time,time:time)
                let tip=frame.rows[41]
                if let prev=previous { precondition(hypot(tip.x-prev.x,tip.y-prev.y)<5) }
                if sample<=13 { precondition(frame.rows[44].y>0.99) }
                if sample>=50 { precondition(frame.rows[44].y<0.01) }
                for style in CatioStyle.allCases {
                    precondition(frame.styled(style).rows[44].y == frame.rows[44].y)
                }
                previous=tip
            }
            previous=nil
            for degree in 90...180 {
                cat.heading=sign*Double(degree)*Double.pi/180
                cat.tailHeading=cat.heading
                let tip=InkFrame(desktop:cat,action:.idle,age:0,time:0).rows[41]
                if let prev=previous { precondition(hypot(tip.x-prev.x,tip.y-prev.y)<5) }
                previous=tip
            }
            // Cross the angle wrap under live steering. A tiny change in
            // heading must not exchange the left and right tail arcs.
            var pet=PointerState()
            pet.cat.heading=sign*2.6
            pet.cat.tailHeading=pet.cat.heading
            var last:Float?
            for n in 0...120 {
                let yaw=sign*(2.6+Double(n)*0.009)
                let delta=CGPoint(x:sin(yaw),y:cos(yaw)*CatMotion.depthScale)
                pet.update(delta:delta,dt:1/60,buttons:0,clicks:0,scroll:false,volume:false)
                let frame=InkFrame(desktop:pet.cat,action:pet.act,age:pet.age,time:Double(n)/60)
                let tip=frame.rows[41].x
                if let last { precondition(abs(tip-last)<3) }
                last=tip
            }
        }
        print("Rear tail reach, attachment, step swing, sit/load continuity and both turns passed")
    }

    // Replay the horizontal sweep that used to switch sides in one frame
    // near the upper right corner (frame 134 at 1.06x on a 1470 pt screen).
    static func verifyBallClearance(_ renderer:InkRenderer) {
        let overlay=Overlay(renderer:renderer)
        overlay.panel.alphaValue=0
        defer { overlay.withdraw() }
        let screen=NSScreen.main!, bounds=screen.frame
        var now=0.0
        for scale in [0.42,0.62,0.84,1.06] {
            for depth in [1.0,22,48,68,98,115] {
                overlay.withdraw()
                var state=PointerState()
                var last:CGPoint?
                let n=Int(bounds.width/(depth==1 ? 10 : 15))
                let step=(bounds.width-3)/Double(n)
                for i in 0...n {
                    let point=CGPoint(x:bounds.minX+1+Double(i)*step,
                                      y:bounds.maxY-(depth==1 ? 1 : depth*scale))
                    now+=1/60
                    state.update(delta:CGPoint(x:i==0 ? 0 : step,y:0),dt:1/60,
                                 buttons:0,clicks:0,scroll:false,volume:false,scale:scale)
                    let drawn=overlay.draw(&state,at:point,on:screen,scale:scale,time:now,
                                           style:.tiaotiao,ensurePointerHidden:{true})
                    precondition(drawn && overlay.hasVisibleMarker)
                    let marker=overlay.panel.convertPoint(toScreen:overlay.marker.position)
                    precondition(hypot(marker.x-point.x,marker.y-point.y)<0.001)
                    let floor=overlay.panel.frame.minY+overlay.surface.frame.minY+72*scale
                    precondition(point.y-floor>110*scale+6)
                    let offset=CGPoint(x:overlay.panel.frame.minX-point.x,y:floor-point.y)
                    if let last { precondition(hypot(offset.x-last.x,offset.y-last.y)<step+2) }
                    last=offset
                }
            }
        }
        print("Top edge sweeps, ball clearance, panel containment and hotspot passed")
    }

    static func main() throws {
        verifyRearTail()
        verifyPointer()
        verifySlowMotionAndClicks()
        verifySteering()
        verifySuspension()
        let _ = NSApplication.shared
        verifyGroundContact()
        verifyTapHandoff()
        verifySleepClick()
        verifyWakeHandoff()
        verifyFloorMarks()
        verifyPawChoice()
        verifyYarnPreview()
        verifyDragSteps()
        verifyDragPose()
        var s=PointerState()
        func tick(_ times:Int, _ x:Double=0, _ y:Double=0, button:Int=0, click:Int=0,
                  wheel:Bool=false, volume:Bool=false) {
            for i in 0..<times {
                s.update(delta:CGPoint(x:x,y:y),dt:1.0/60,buttons:button,
                         clicks:i==0 ? click : 0,scroll:wheel,volume:volume)
            }
        }
        tick(40,-2)
        precondition(s.act == .walk && s.cat.heading < -1.4)
        tick(40,18)
        precondition(s.act == .run && sin(s.cat.heading)>0.95)
        for (b,expected) in [(1,Act.left),(2,.right),(3,.both),(4,.both)] {
            tick(1,click:b)
            precondition(s.act==expected)
            tick(44)
        }
        tick(1,button:1,click:1)
        tick(1,3,button:1)
        precondition(s.act == .left)
        tick(1,5,button:1)
        precondition(s.followsGround && s.cat.release==0)
        tick(65)
        tick(40,button:1,click:1)
        precondition(s.act == .left && s.age<0.34)
        tick(10,5,button:1)
        precondition(s.followsGround && s.cat.release==0)
        tick(6)
        tick(1,wheel:true)
        precondition(s.act == .roll)
        tick(100)
        tick(1,volume:true)
        precondition(s.act == .meow)
        tick(70)
        precondition(s.act == .idle)
        tick(65)
        // Let the independent idle turn finish after rightward movement.
        for _ in 0..<60 where s.act == .idle { tick(1) }
        precondition(s.act == .sit)
        tick(75)
        precondition(s.act == .lie)
        tick(130)
        precondition(s.act == .sleep)
        tick(1,1)
        precondition(s.act == .wake)
        for (speed,act) in [(4.0,Act.purr),(25.0,.spin)] {
            s=PointerState()
            for k in 0..<5 {tick(4,k%2==0 ? speed : -speed)}
            precondition(s.act==act)
        }
        print("Movement, press, hold, drag, scroll, shake, idle and wake transitions passed")
        for button in 0..<3 {
            var input=MouseInput(counts:[0,0,0,0])
            var counts:[UInt32]=[0,0,0,1]
            precondition(!input.hasPendingPress(counts:counts))
            for _ in 0..<2 {
                counts[button]+=1
                precondition(input.hasPendingPress(counts:counts))
                precondition(input.sample(counts:counts,buttons:0).1 == 1<<button)
                precondition(!input.hasPendingPress(counts:counts))
                precondition(input.sample(counts:counts,buttons:1<<button).1 == 0)
            }
        }
        for lag in [-1,0,1] {
            var input=MouseInput(counts:[0,0,0,0])
            var presses=0
            for i in 0...8 {
                let sample=input.sample(counts:[i>=2+lag ? 1 : 0,0,0,0],buttons:(2...4).contains(i) ? 1 : 0)
                presses+=sample.1
            }
            precondition(presses==1)
        }
        for (name,taps,count) in [("tap",[0],1),("hold",[0],1),("preview",[],1),("double",[0,22],2),("rapid",[0,6],2)] {
            s=PointerState()
            if name=="preview" { s.start(.left,preview:true) }
            var impacts=0, hit=false
            for i in 0..<120 {
                tick(1,button:name=="hold" && i<60 ? 1 : 0,click:taps.contains(i) ? 1 : 0)
                let frame=InkFrame(desktop:s.cat,action:s.act,age:s.age,time:Double(i)/60)
                let now=frame.rows[4].w>=0
                if now && !hit { impacts+=1 }
                hit=now
                if i==0 && name != "preview" {
                    let p=Overlay.anchor(frame,action:s.act)
                    precondition(abs(p.x-sin(-0.84)*44)<0.001 && abs(p.y-cos(-0.84)*25-7)<0.001)
                }
                if i==88 { precondition(s.act == .idle || s.act == .sit) }
            }
            precondition(impacts==count,name)
        }
        s=PointerState()
        tick(40,18)
        tick(12)
        precondition(s.act == .idle && s.cat.settle>0 && s.cat.heading>1)
        tick(44)
        precondition(s.cat.turn != nil && s.act == .idle)
        tick(56)
        precondition(s.act == .sit && abs(s.cat.heading+0.76)<0.01)
        s.toggleLoad()
        tick(17)
        precondition(s.act == .load && s.loading)
        tick(10,4)
        precondition(s.act == .walk && s.loading)
        tick(220)
        precondition(!s.loading && s.act == .sit)
        s.toggleLoad()
        s.toggleLoad()
        precondition(!s.loading)
        for t in [2.18,6.18,10.18] {
            let peak=InkFrame.accents(CatMotion(),.idle,0,t)
            precondition(peak.y>0.99 && InkFrame.accents(CatMotion(),.idle,0,t+0.4).y<0.001)
        }
        print("Input skew, tap/hold/preview, double clicks, stopping, Load and ear timing passed")
        s=PointerState()
        tick(1,button:1,click:1)
        tick(26,-3,button:1)
        precondition(s.followsGround && s.cat.yarnPull==0 && s.cat.stride>0.9)
        tick(40,button:1)
        precondition(s.isDragging && s.cat.dragPull==1 && s.cat.stride<0.01)
        tick(1)
        precondition(s.cat.release==0 && s.act == .idle && !s.isDragging && s.cat.dragPull>0)
        tick(30)
        precondition(s.cat.release==0 && s.cat.yarnPull<0.01 && s.cat.dragPull==0)
        for a in [Act.left,.right,.both] {
            var m=CatMotion()
            if a == .right { m.heading=0.84; m.tailHeading=m.heading }
            let hit=InkFrame(desktop:m,action:a,age:a.duration*0.41,time:0)
            let pt=Overlay.anchor(hit,action:a)
            let paw=hit.rows[a == .right ? 11 : 17]
            precondition(abs(pt.y-Double(paw.y+paw.w))<0.1)
            if a == .both {
                let other=hit.rows[11]
                precondition(other.x < -other.w && paw.x > paw.w)
                precondition(abs(pt.x-Double(other.x+paw.x)/2)<0.1 && abs(other.y-paw.y)<0.1)
            } else {
                precondition(abs(pt.x-Double(paw.x))<0.1)
                let shoulder=hit.rows[a == .right ? 9 : 15]
                let reach = (shoulder.x-paw.x)*(a == .right ? -1 : 1)
                precondition(reach > paw.y-shoulder.y && reach > 0)
            }
            let end=InkFrame(desktop:m,action:a,age:a.duration,time:0)
            let idle=InkFrame(desktop:m,action:.idle,age:0,time:0)
            for i in 0..<42 { precondition(simd_length(end.rows[i]-idle.rows[i])<0.01) }
        }
        for fps in [30,60,120] {
            var state=PointerState()
            for k in 0..<(fps*7) {
                let n=k-fps*5
                let drag=(fps..<(fps+fps/2)).contains(n)
                let pressed=n==0 || n==fps
                let delta=CGPoint(x:drag ? -4 : 0,y:0)
                state.update(delta:delta,dt:1/Double(fps),buttons:drag ? 1 : 0,
                             clicks:pressed ? 1 : 0,scroll:false,volume:false)
                let frame=InkFrame(desktop:state.cat,action:state.act,age:state.age,time:Double(k)/Double(fps))
                precondition(frame.rows.count==45 && frame.rows.allSatisfy { simd_length($0).isFinite })
                if n == -1 { precondition(state.act == .sleep) }
                if n == fps/2 { precondition(state.act == .idle) }
                if n == fps+fps/3 { precondition(state.followsGround) }
                precondition(state.act != .yarn && state.cat.release==0 && state.cat.yarnPull==0)
            }
            precondition(state.cat.release==0 && state.act == .idle)
        }
        print("Ball-free drag, stop, release, contact and recovery from sleep at 30/60/120 Hz passed")
        // Check the actual projected path around a fixed cursor, not angular speed.
        precondition(RestTurn(from:-0.65,room:.infinite)==nil)
        for fps in [30,60,120] {
            for heading in [0.0,Double.pi/2,-Double.pi/2,Double.pi,2.3,-2.3] {
                var cat=PointerState()
                cat.cat.heading=heading
                var previous:CGPoint?, distances=[Double]()
                var earliestSeat=Double.infinity, lastStep=0.0
                for i in 0..<(fps*5) {
                    let t=Double(i)/Double(fps)
                    cat.update(delta:.zero,dt:1/Double(fps),buttons:0,clicks:0,scroll:false,volume:false)
                    let frame=InkFrame(desktop:cat.cat,action:cat.act,age:cat.age,time:t)
                    if let turn=cat.cat.turn,turn.active {
                        precondition(cat.act == .idle && cat.cat.resting!.x==0)
                        let pt=Overlay.anchor(frame,action:cat.act)
                        if let old=previous { distances.append(hypot(pt.x-old.x,pt.y-old.y)) }
                        previous=pt
                        lastStep=t
                    }
                    if cat.act == .sit { earliestSeat=min(t,earliestSeat) }
                }
                let ratio=distances.max()!/distances.min()!
                precondition(ratio<1.01 && earliestSeat>lastStep && earliestSeat<2.2)
                precondition(cat.act == .sleep)
                if fps==60 {print("Heading",heading,"sit",earliestSeat,"speed ratio",ratio)}
            }
        }
        s=PointerState()
        tick(45,4)
        tick(49)
        precondition(s.cat.turn != nil)
        tick(1,-4)
        precondition(s.cat.turn==nil && s.act == .walk)
        let edge=CGRect(x:-520,y:-290,width:520,height:610)
        let rightTurn=RestTurn(from:-0.84,room:edge)!
        precondition(rightTurn.angle(at:rightTurn.duration)>0)
        // At 0.34 s the hips have come to rest, but the tip is still up.
        s=PointerState()
        tick(80)
        func tailFrame() -> InkFrame {
            InkFrame(desktop:s.cat,action:s.act,age:s.age,time:1.7)
        }
        let falling=tailFrame()
        tick(20)
        let sitting=tailFrame()
        precondition(abs(falling.rows[0].y-sitting.rows[0].y)<0.1)
        precondition(falling.rows[41].y<sitting.rows[41].y-10)
        tick(200)
        let curled=tailFrame()
        precondition(s.act == .sleep && curled.rows[41].z>0.95)
        precondition(curled.rows[41].x<curled.rows[0].x && curled.rows[41].x<curled.rows[30].x)
        print("Edge turn, delayed tip and sleeping curl passed")
        // The head turns to the cat's right. The two diagonal views should
        // reveal a frontal face and a profile, with the same pose at handoff.
        for heading in [-1.35, -0.84, -Double.pi/4, -0.50, 0.76, Double.pi/4, 1.12] {
            var cat=CatMotion()
            cat.heading=heading
            cat.tailSide=heading>0 ? -1 : 1
            func face(_ act:Act, _ age:Double) -> InkFrame.Row {
                InkFrame(desktop:cat,action:act,age:age,time:0).rows[3]
            }
            // A full clip passes through the normal seated angle.
            precondition(simd_distance(face(.lie,0),face(.idle,0))<0.001)
            precondition(simd_distance(face(.lie,Act.lie.duration*10/31),face(.sit,1))<0.001)
            let target=Float(heading + .pi/4)
            let seat=face(.sit,1)
            var last=Float(heading)
            for i in 1...310 {
                let v=face(.lie,Act.lie.duration*Double(i)/310)
                let next=atan2(v.x,v.y)
                let goal=i<=100 ? atan2(seat.x,seat.y) : target
                precondition(abs(next-goal)<=abs(last-goal)+0.0001 && abs(next-last)<0.03)
                last=next
            }
            let asleep=face(.sleep,1)
            precondition(abs(atan2(asleep.x,asleep.y)-target)<0.01 && abs(last-target)<0.01)
            precondition(abs(asleep.z)<0.32)
            let bed=InkFrame(desktop:cat,action:.sleep,age:0,time:0).rows
            let rise=InkFrame(desktop:cat,action:.wake,age:0,time:0).rows
            for i in [0,2]+Array(18...41) {
                precondition(simd_distance(bed[i],rise[i])<0.001)
            }
            precondition(bed[0].y < -13 && bed[41].y<bed[33].y)
            precondition(simd_distance(asleep,face(.wake,0))<0.001)
            precondition(simd_distance(face(.wake,1.5),face(.idle,0))<0.001)
            precondition(simd_distance(face(.wake,Act.wake.duration),face(.idle,0))<0.001)
        }
        print("Sleep yaw, arched back, tucked tail and wake alignment passed")
        func sampleRest(_ a:Act, _ index:Int) -> [InkFrame.Row] {
            let count:Double = a == .wake ? 41 : a == .lie ? 31 : 32
            return InkFrame(desktop:CatMotion(),action:a,age:a.duration*Double(index)/count,time:0).rows
        }
        precondition(sampleRest(.idle,10)[4].x<0.4 && sampleRest(.idle,11)[4].x>0.8)
        precondition(sampleRest(.load,0)[42].z>0 && sampleRest(.load,17)[4].x<0.1)
        precondition(sampleRest(.load,7)[3].z < sampleRest(.load,21)[3].z-0.25)
        precondition(sampleRest(.lie,27)[42].z==0 && sampleRest(.lie,31)[42].z == -1)
        precondition(simd_distance(sampleRest(.lie,31)[41],sampleRest(.sleep,0)[41])<0.001)
        precondition(sampleRest(.sleep,0)[42].w != sampleRest(.sleep,1)[42].w)
        precondition(sampleRest(.wake,0)[42].z == -1 && sampleRest(.wake,4)[42].z==0)
        precondition(sampleRest(.wake,33)[3].z>0.2 && sampleRest(.wake,34)[3].z < -0.2)
        precondition(sampleRest(.wake,35)[3].z>0.2 && sampleRest(.wake,36)[3].z < -0.1)
        print("Idle blink, loading sway, tail continuity, drifting Zs and wake shake passed")
        for fps in [30,60,120] {
            var pet=PointerState()
            func step(_ dx:Double=0,click:Int=0,scroll:Bool=false) {
                pet.update(delta:CGPoint(x:dx,y:0),dt:1/Double(fps),buttons:0,clicks:click,scroll:scroll,volume:false)
            }
            func pose() -> [InkFrame.Row] {
                InkFrame(desktop:pet.cat,action:pet.act,age:pet.age,time:0).rows
            }
            var previous=pose()
            var sat=false, lowered=false
            for _ in 0..<(fps*5) {
                let prior=pet.act
                step()
                let rows=pose()
                if pet.act == .sit { sat=true }
                if prior == .sit && pet.act == .lie {
                    precondition(simd_distance(previous[3],rows[3])<0.001 && abs(previous[2].y-rows[2].y)<0.1)
                    lowered=true
                }
                previous=rows
            }
            precondition(sat && lowered && pet.act == .sleep && previous[42].z<0)
            step(1)
            precondition(pet.act == .wake && simd_distance(previous[3],pose()[3])<0.001)
            let waking=pet
            for k in 1...Int(Act.wake.duration*Double(fps))+2 {
                step()
                if k==fps { precondition(pet.act == .wake && pose()[42].z==0) }
                if k==fps*3/2 { precondition(pose()[4].x<0.1 && pose()[11].x < -35) }
            }
            precondition(pet.act == .idle)
            for preview in [false,true] {
                pet=waking
                if preview { pet.start(.wake,preview:true) }
                step(2)
                precondition(pet.act == .walk || pet.act == .run)
            }
            pet=waking; step(click:1); precondition(pet.act == .left)
            pet=waking; step(scroll:true); precondition(pet.act == .roll)
            pet=PointerState()
            pet.start(.lie,preview:true)
            step()
            precondition(pet.act == .lie && pet.cat.resting == .zero)
            for _ in 0..<fps { step() }
            precondition(pet.act == .lie && pet.cat.resting!.x>0.5)
        }
        print("Standing preview, seated descent, full wake and movement/click/scroll interruption at 30/60/120 Hz passed")
        for fps in [30,60,120] {
            let dt=1.0/Double(fps)
            for clip in Act.allCases {
                var pet=PointerState()
                pet.start(clip,preview:true)
                var last:Double?
                for k in 1...9*fps {
                    pet.update(delta:.zero,dt:dt,buttons:0,clicks:0,scroll:false,volume:false)
                    let low=pet.cat.resting!.y
                    // The fastest continuous transition is waking up, with
                    // a maximum eased slope of 1.5 * 41 / (7 * 2.8) per second.
                    if let last { precondition(abs(low-last)<3.2*dt,"\(clip) at \(fps) Hz, frame \(k)") }
                    if (clip == .lie || clip == .sleep) && Double(k)*dt>clip.duration+dt {
                        precondition(pet.act == .sleep && low==1)
                    }
                    last=low
                }
                precondition(pet.act == .sleep && last==1)
            }
        }
        print("All menu previews settle continuously into sleep at 30/60/120 Hz")
        for fps in [30,60,120] {
            let dt=1.0/Double(fps)
            func scrollTest(_ speed: Double) -> Double {
                var pet=PointerState(), peak=0.0
                for k in 0..<(3*fps) {
                    let input=k<fps
                    pet.update(delta:.zero,dt:dt,buttons:0,clicks:0,scroll:input,volume:false,
                               wheelDelta:input ? speed*dt : 0)
                    if input {
                        precondition(pet.act == .roll)
                        let spin=pet.cat.roll!
                        if k>fps/4 { precondition(spin.tuck==1) }
                        peak=spin.turns
                    } else if let spin=pet.cat.roll, spin.tuck<1 {
                        precondition(abs(spin.turns.rounded()-spin.turns)<0.0001)
                    }
                }
                precondition(pet.act != .roll && pet.cat.roll==nil)
                return peak
            }
            let slow=scrollTest(220), fast=scrollTest(3950), reverse=scrollTest(-3950)
            precondition(fast>slow*1.5 && slow>0 && abs(reverse+fast)<0.01)
        }
        var preview=PointerState()
        preview.start(.roll,preview:true)
        for i in 0...24 {
            let turn=Double(i)/24
            let clip=RollMotion.preview(turn)
            precondition(clip.tuck==1 && clip.turns==turn)
            precondition(preview.cat.roll?.tuck==1 && abs(preview.cat.roll!.turns-turn)<0.0001)
            preview.update(delta:.zero,dt:Act.roll.duration/24,buttons:0,clicks:0,scroll:false,volume:false)
        }
        var reversing=PointerState()
        for n in 0..<90 {
            reversing.update(delta:.zero,dt:1/60,buttons:0,clicks:0,scroll:true,volume:false,
                             wheelDelta:n<30 ? 25 : -25)
            if n==29 { precondition(reversing.cat.roll!.turns>0) }
        }
        precondition(reversing.cat.roll!.turns<0)
        reversing.update(delta:.zero,dt:1/60,buttons:0,clicks:1,scroll:true,volume:false)
        precondition(reversing.act == .left && reversing.cat.roll == nil)
        print("Forward, reverse, speed, continuous tuck, click priority and landing passed")
        let renderer=try InkRenderer()
        verifyBallClearance(renderer)
        let w=400
        let spec=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:w,mipmapped:false)
        spec.usage = .renderTarget
        spec.storageMode = .shared
        let tex=renderer.device.makeTexture(descriptor:spec)!
        let cs=CGColorSpace(name:CGColorSpace.sRGB)!
        func path(_ name:String)->URL { URL(fileURLWithPath:"Artifacts/macOS/"+name) }
        func png(_ pic:CGImage,_ name:String) throws {
            try NSBitmapImageRep(cgImage:pic).representation(using:.png,properties:[:])!.write(to:path(name))
        }
        func render(_ act:Act,_ t:Double, state:PointerState?=nil, style:CatioStyle = .black,
                    checkForepaws:Bool=false) throws ->CGImage {
            var cat=CatMotion()
            if [.walk,.run,.yarn].contains(act) {
                cat.heading = -.pi/2;cat.tailHeading=cat.heading;cat.stride=1;cat.headTurn=0
                cat.phase=(0.5+t/act.duration).truncatingRemainder(dividingBy:1)
            }
            else if act == .both {cat.heading=0; cat.tailHeading=0;cat.headTurn=0}
            let original=InkFrame(desktop:state?.cat ?? cat,action:act,age:state?.age ?? t,time:t)
            let frame=original.styled(style)
            if style != .black {
                let flag=Float(CatioStyle.allCases.firstIndex(of:style)!)
                precondition(original.rows[44].x == 0 && frame.rows[44] == InkFrame.Row(flag,original.rows[44].y,0,0))
                precondition(frame.styled(.black).rows == original.rows && frame.tapAnchor == original.tapAnchor)
                precondition(frame.styled(.doubao).styled(style).rows == frame.rows)
            }
            for row in frame.rows { for i in 0..<4 {precondition(row[i].isFinite)} }
            // Keep the desktop's top and side margins for floating marks.
            // Pad the bottom by eight units so the preview stays square.
            let marked=act == .meow || act == .purr
            let cmd=try renderer.encode(frame,target:tex,size:marked ? [220,220] : [180,180],
                                         origin:marked ? [110,140] : [90,124])
            cmd.commit();cmd.waitUntilCompleted()
            precondition(cmd.error==nil)
            var raw=[UInt8](repeating:0,count:4*w*w)
            tex.getBytes(&raw,bytesPerRow:4*w,from:MTLRegionMake2D(0,0,w,w),mipmapLevel:0)
            let sample="\(style.rawValue) \(act.rawValue) at \(state?.age ?? t)s"
            precondition(raw[3]==0, "Nontransparent corner (alpha \(raw[3])) in \(sample)")
            precondition(stride(from:3,to:raw.count,by:4).contains{raw[$0]>250}, "Empty frame in \(sample)")
            if marked {
                for k in 0..<w {
                    for pixel in [k,(w-1)*w+k,k*w,k*w+w-1] {
                        precondition(raw[4*pixel+3]==0, "Clipped mark at (\(pixel%w),\(pixel/w)) in \(sample)")
                    }
                }
            }
            // Average the green channel in a small patch to suppress grain.
            func light(_ point:InkFrame.Row)->Int {
                let x=Int((point.x+90)*Float(w)/180), y=Int((point.y+124)*Float(w)/180)
                var sum=0
                for dy in -2...2 { for dx in -2...2 {
                    sum+=Int(raw[4*((y+dy)*w+x+dx)+1])
                }}
                return sum/25
            }
            if style == .xiongxiong && checkForepaws {
                let r=frame.rows
                // Check the centre as well as the sides. A tail behind the
                // raised chest must not cut through the middle of the bib.
                if act == .idle || act == .both {
                    for x:Float in [-4,0,4] {
                        precondition(light(r[1]+InkFrame.Row(x,5,0,0))>210,"Broken bib in \(sample)")
                    }
                }
                if act == .both {
                    for x:Float in [-9,9] {
                        precondition(light(r[1]+InkFrame.Row(x,4,0,0))<80,"Oversized bib in \(sample)")
                    }
                }
                for i in [9,15] {
                    let paw=r[i+2], axis=paw-r[i+1]
                    let tip=paw+axis*(0.55*paw.w/hypot(axis.x,axis.y))
                    precondition(light(tip)>195,"Missing white toe \(i) in \(sample)")
                    let wrist=(r[i]+2*r[i+1]+paw)/4
                    precondition(light(wrist)<100,"White wrist \(i) in \(sample)")
                }
                if act == .both {
                    for i in [8,14] { precondition(light(r[i])<80,"White hind paw in \(sample)") }
                }
            } else if style == .doubao {
                // Opaque copper coat in BGRA, excluding the golden eyes and effects.
                var coat=0
                for i in stride(from:0,to:raw.count,by:16) {
                    if raw[i+3]>250 && (100...229).contains(raw[i+2]) &&
                        Int(raw[i+2])>Int(raw[i+1])+40 && raw[i+1]>raw[i] { coat+=1 }
                }
                precondition(coat>500, "Missing Doubao coat in \(act.rawValue)")
            } else if style == .tiaotiao {
                var silver=0, white=0, iris=0, charcoal=0
                for i in stride(from:0,to:raw.count,by:4) where raw[i+3]>250 {
                    let b=Int(raw[i]), g=Int(raw[i+1]), r=Int(raw[i+2])
                    if (100...198).contains(g) && abs(r-b)<16 && abs(r-g)<10 { silver+=1 }
                    if r>226 && r<255 && g>220 && b>211 && r>b+5 { white+=1 }
                    if g>155 && g>r+5 && g>b+42 { iris+=1 }
                    if max(r,g,b)<52 { charcoal+=1 }
                }
                precondition(silver>400 && white>400,"Missing silver or white coat in \(sample)")
                if act == .idle || act == .walk {
                    precondition(iris>25 && charcoal>60,"Missing green iris or pupil in \(sample)")
                }
                if act == .sleep {
                    precondition(iris==0 && charcoal>40,"Expected dark closed lids in \(sample)")
                }
                if checkForepaws {
                    for i in [9,15] {
                        let r=frame.rows
                        precondition(light(r[i+2])>225,"Gray forepaw \(i) in \(sample)")
                        if act.isTap && r[i+1].w>0 {
                            let wrist=(r[i]+2*r[i+1]+r[i+2])/4
                            precondition(light(wrist)>200,"Dark raised wrist \(i) in \(sample)")
                        }
                    }
                }
                if act == .walk {
                    // In profile the tail follows the projected joints directly.
                    // At two stride phases its pale bands must stay on the same links.
                    func tone(_ link:Int) -> Int {
                        let point=frame.rows[18+link]
                        let x=Int((point.x+90)*Float(w)/180), y=Int((point.y+124)*Float(w)/180)
                        return Int(raw[4*(y*w+x)+1])
                    }
                    for link in [8,14,19] {
                        precondition(tone(link)>max(tone(link-2),tone(link+2))+22,
                                     "Missing curved tail band \(link) in \(sample)")
                    }
                }
            }
            return CGImage(width:w,height:w,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,space:cs,
                bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue),
                provider:CGDataProvider(data:Data(raw) as CFData)!,decode:nil,shouldInterpolate:true,intent:.defaultIntent)!
        }
        let acts:[Act]=[.idle,.walk,.run,.sit,.left,.right,.both,.sleep,.load,.yarn,.lie,.wake,.purr,.spin,.stretch,.roll,.meow,.idle,.left,.spin]
        func canvas(_ w:Int,_ h:Int)->CGContext {
            let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:cs,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(red:0.915,green:0.915,blue:0.912,alpha:1)
            ctx.fill(CGRect(x:0,y:0,width:w,height:h))
            ctx.interpolationQuality = .high
            return ctx
        }
        func yarn(_ ctx:CGContext, at point:CGPoint, angle:Double, scale:Double) {
            let layer=Overlay.yarnLayer()
            layer.isHidden=false
            ctx.saveGState()
            ctx.translateBy(x:point.x,y:point.y)
            ctx.saveGState()
            ctx.scaleBy(x:scale,y:scale)
            ctx.setLineCap(.round)
            for width in [4.1,1.7] {
                ctx.setLineWidth(width)
                ctx.setStrokeColor(width>2 ? NSColor.white.cgColor : layer.backgroundColor!)
                ctx.addPath(Overlay.strandPath(angle))
                ctx.strokePath()
            }
            ctx.restoreGState()
            ctx.rotate(by:angle)
            ctx.scaleBy(x:scale,y:scale)
            ctx.translateBy(x:-12,y:-12)
            layer.render(in:ctx)
            ctx.restoreGState()
        }
        // Keep the hotspot fixed in this preview, including through the turn.
        let restFrames=150
        let restMovie=CGImageDestinationCreateWithURL(path("Sit.gif") as CFURL,UTType.gif.identifier as CFString,restFrames,nil)!
        CGImageDestinationSetProperties(restMovie,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        let keys=[0,14,22,31,40,44,47,50,53,56,72,81,90,99,110,132]
        let stills=canvas(1080,800)
        var pets=[PointerState(),PointerState()]
        for i in -20..<restFrames { try autoreleasepool {
            let c=canvas(540,200)
            for j in 0..<2 {
                let dx:Double=i>=0 ? 0 : (j==0 ? 5 : -5)
                pets[j].update(delta:CGPoint(x:dx,y:0),dt:0.04,buttons:0,clicks:0,scroll:false,volume:false)
                if i<0 {continue}
                let state=pets[j], t=Double(i)*0.04
                let pic=try render(state.act,t,state:state)
                let frame=InkFrame(desktop:state.cat,action:state.act,age:state.age,time:t)
                let hit=Overlay.anchor(frame,action:state.act)
                let x=Double(j*270+135), y=34.0
                c.draw(pic,in:CGRect(x:x-hit.x-90,y:y+hit.y-56,width:180,height:180))
                c.setFillColor(red:0.96,green:0.7,blue:0.1,alpha:1)
                c.fillEllipse(in:CGRect(x:x-2.5,y:y-2.5,width:5,height:5))
            }
            if i<0 {return}
            let view=c.makeImage()!
            if let k=keys.firstIndex(of:i) {
                stills.draw(view.cropping(to:CGRect(x:0,y:0,width:270,height:200))!,in:CGRect(x:(k%4)*270,y:(3-k/4)*200,width:270,height:200))
            }
            CGImageDestinationAddImage(restMovie,view,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:0.04]] as CFDictionary)
        }}
        precondition(CGImageDestinationFinalize(restMovie))
        try png(stills.makeImage()!,"Sit.png")
        let rollSheet=canvas(1080,540)
        for j in 0..<3 {
            var pet=PointerState()
            pet.cat.heading=[-0.84,0,-Double.pi/2][j]
            pet.cat.headTurn=0
            pet.act = .roll
            for k in 0..<12 {
                var motion=RollMotion()
                motion.tuck=1
                motion.turns=Double(k)/12
                pet.cat.roll=motion
                let frame=try render(.roll,0.3,state:pet)
                rollSheet.draw(frame,in:CGRect(x:k%6*180,y:(5-j*2-k/6)*90-44,width:180,height:180))
            }
        }
        try png(rollSheet.makeImage()!,"RollFrames.png")
        let rolls=CGImageDestinationCreateWithURL(path("Roll.gif") as CFURL,UTType.gif.identifier as CFString,90,nil)!
        CGImageDestinationSetProperties(rolls,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        let transitions=canvas(900,640)
        var rolling=Array(repeating:PointerState(),count:3)
        for k in 0..<90 { try autoreleasepool {
            let image=canvas(540,170)
            for j in 0..<3 {
                let active=(8..<48).contains(k)
                rolling[j].update(delta:.zero,dt:0.04,buttons:0,clicks:0,scroll:active,volume:false,
                                  wheelDelta:active ? [12,-12,114][j] : 0)
                let pet=rolling[j]
                let pic=try render(pet.act,Double(k)*0.04,state:pet)
                image.draw(pic,in:CGRect(x:j*180,y:-12,width:180,height:180))
                if j==0,let q=[7,8,9,10,11,13,16,19,22,25,27,30,40,50,53,54,55,56,57,62].firstIndex(of:k) {
                    transitions.draw(pic,in:CGRect(x:q%5*180,y:(3-q/5)*160-8,width:180,height:180))
                }
            }
            CGImageDestinationAddImage(rolls,image.makeImage()!,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:0.04]] as CFDictionary)
        }}
        precondition(CGImageDestinationFinalize(rolls))
        try png(transitions.makeImage()!,"RollTransitions.png")
        let sheet=canvas(960,1200)
        for (i,act) in acts.enumerated() {
            var t=act.duration*0.38
            if act.isTap { t=act.duration*0.24 }
            if act == .walk { t=0.18 }
            if i==17 { t=2.18 }
            if i==18 { t=act.duration*0.43 }
            if i==19 { t=act.duration*0.68 }
            let im=try render(act,t)
            sheet.draw(im,in:CGRect(x:i%4*240,y:(4-i/4)*240,width:240,height:240))
            if act == .yarn { yarn(sheet,at:CGPoint(x:301,y:545),angle:0.25,scale:1.33) }
        }
        try png(sheet.makeImage()!,"Poses.png")
        try png(render(.idle,0.2),"Cat.png")
        for a in Act.allCases {
            _ = try render(a,a.duration*0.55)
            _ = try render(a,a.duration*(a.isTap ? 0.24 : 0.55),style:.doubao)
            _ = try render(a,a.duration*(a.isTap ? 0.24 : 0.55),style:.tiaotiao)
            _ = try render(a,a.duration*(a.isTap ? 0.24 : 0.55),style:.xiongxiong)
        }
        _ = try render(.walk,Act.walk.duration*0.23,style:.tiaotiao)
        for sign in [-1.0,1.0] {
            for act in [Act.idle,.walk,.left,.right] {
                var pet=PointerState()
                pet.cat.heading=sign * .pi / (act == .walk ? 2 : 4)
                pet.cat.tailHeading=pet.cat.heading
                pet.cat.tailSide = -sign
                pet.start(act)
                pet.age=act.duration*4/15
                if act == .walk {pet.cat.stride=1; pet.cat.phase=0.23}
                _ = try render(act,pet.age,state:pet,style:.tiaotiao,checkForepaws:true)
            }
        }
        print("Tiaotiao forepaws and raised wrists passed in both directions")
        for action in [Act.left,.right,.both] {
            _ = try render(action,action.duration*0.4,style:.tiaotiao)
        }
        var front=PointerState()
        front.cat.heading=0
        front.cat.tailHeading=0
        for action in [Act.idle,.left,.right,.both] {
            front.age=action.duration*0.24
            _ = try render(action,front.age,state:front,style:.xiongxiong,checkForepaws:true)
        }
        print("Xiongxiong bib, white toes, dark wrists and hind paws passed")
        print("All four styles rendered for \(Act.allCases.count) actions, with unchanged contact and reversible style")
        print("Tiaotiao silver coat, white fur, green eyes, dark lids, tail bands and tap contacts passed")
        let demo=CGImageDestinationCreateWithURL(path("Desktop.gif") as CFURL,UTType.gif.identifier as CFString,125,nil)!
        CGImageDestinationSetProperties(demo,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        var states=Array(repeating:PointerState(),count:4)
        states[2].toggleLoad()
        for i in 0..<125 { try autoreleasepool {
            let c=canvas(760,190)
            for j in 0..<4 {
                let drag=j==3 && i<70
                let dx:Double = j==0 && i<18 ? 6 : drag && i<54 ? -3 : 0
                let press=(j==1 && i==10) || (drag && i==0)
                states[j].update(delta:CGPoint(x:dx,y:0),dt:0.04,buttons:drag ? 1 : 0,
                                 clicks:press ? 1 : 0,scroll:false,volume:false)
                let state=states[j]
                let im=try render(state.act,Double(i)*0.04,state:state)
                c.draw(im,in:CGRect(x:j*190+5,y:5,width:180,height:180))
                if state.act == .yarn {
                    let p=CGPoint(x:Double(j*190+95)+sin(state.cat.heading)*44,y:54-cos(state.cat.heading)*25)
                    yarn(c,at:p,angle:state.cat.yarnTravel/12,scale:1)
                }
            }
            CGImageDestinationAddImage(demo,c.makeImage()!,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:0.04]] as CFDictionary)
        }}
        precondition(CGImageDestinationFinalize(demo))
        let out=CGImageDestinationCreateWithURL(path("Cursor.gif") as CFURL,UTType.gif.identifier as CFString,94,nil)!
        CGImageDestinationSetProperties(out,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        for i in 0..<94 { try autoreleasepool {
            let c=canvas(820,245)
            for (j,a) in [Act.walk,.left,.right,.both].enumerated() {
                let t=Double(i)*0.04
                let local=a.isTap ? min(a.duration,t.truncatingRemainder(dividingBy:0.94)) : t
                let im=try render(a,local)
                c.draw(im,in:CGRect(x:j*205-14,y:1,width:234,height:234))
            }
            CGImageDestinationAddImage(out,c.makeImage()!,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:0.04]] as CFDictionary)
        }}
        precondition(CGImageDestinationFinalize(out))
        print("Rendered",Act.allCases.count,"actions, 125 desktop and 94 cursor frames on",renderer.device.name)
    }

    // Check final projected pads on screen, including fractional panel steps.
    static func verifyGroundContact() {
        // Tiny reversals must unwind the same part of the stride, including
        // across phase zero. Test screen-space deltas in both axes.
        for heading in [0.0,Double.pi/2,Double.pi/4] {
            var pet=PointerState()
            pet.act = .walk
            pet.cat.heading=heading
            pet.cat.phase=0.001
            let p=CGPoint(x:-sin(heading),y:cos(heading)*CatMotion.depthScale)
            for _ in 0..<60 {
                pet.advanceFeet(from:.zero,to:p,scale:0.62,dt:1/60)
                precondition(pet.cat.phase>0.9 && pet.cat.phase<1)
                pet.advanceFeet(from:p,to:.zero,scale:0.62,dt:1/60)
                precondition(abs(pet.cat.phase-0.001)<1e-8)
            }
        }
        // Slide the body sideways across the reach limit of a loaded rear
        // paw. It can slide with the body at the limit, never snap back.
        var planted=PointerState(), contacts=FootContacts()
        planted.cat.heading=0
        planted.cat.phase=0.25
        planted.cat.stride=1
        let pose=InkFrame(desktop:planted.cat,action:.walk,age:0,time:0)
        _=contacts.apply(pose,state:planted,at:.zero,scale:1,dt:1/60)
        planted.act = .walk
        let pad=pose.rows[8].x
        for n in 1...24 {
            let point=CGPoint(x:n,y:0)
            let frame=contacts.apply(pose,state:planted,at:point,scale:1,dt:1/60)
            precondition(abs(frame.rows[8].x+Float(n)-pad-Float(max(0,n-20)))<0.001)
        }
        print("Subpixel panel travel, signed strides and continuous paw reach passed")
        var maxDrift = 0.0, checks=0
        for hz in [30,60,120] {
            let dt=1/Double(hz)
            for scale in [0.42,0.62,0.84,1.06] {
                for direction in [-1.0,1.0] {
                    for running in [false,true] {
                        var state=PointerState()
                        state.cat.heading=direction * .pi/2
                        state.cat.stride=1
                        state.cat.runBlend=running ? 1 : 0
                        state.act=running ? .run : .walk
                        let speed=(running ? CatMotion.boundLength : state.cat.strideLength)*scale*2.25
                        var last=CGPoint.zero, anchors=[Int:Double]()
                        for n in 1...hz {
                            let x=(direction*speed*dt*Double(n)*2).rounded()/2
                            let current=CGPoint(x:x,y:0)
                            state.advanceFeet(from:last,to:current,scale:scale,dt:dt)
                            last=current
                            let f=InkFrame(desktop:state.cat,action:state.act,age:0,time:Double(n)*dt)
                            for i in [8,11,14,17] {
                                let toe=f.rows[i]
                                let height=(toe.z*0.54-toe.y)/(1+0.54*0.54)
                                let contact:Float = running ? 6.4 : ((i==8 || i==14) ? 5.8+0.65/(1+0.54*0.54) : 5.8)
                                if height > contact+0.0001 { anchors[i]=nil; continue }
                                let pad=x+scale*Double(toe.x)
                                if let anchor=anchors[i] {
                                    maxDrift=max(maxDrift,abs(pad-anchor))
                                    checks+=1
                                } else { anchors[i]=pad }
                            }
                        }
                        let phase=state.cat.phase
                        state.advanceFeet(from:last,to:last,scale:scale,dt:dt)
                        precondition(state.cat.phase==phase && abs(phase-0.25)<0.02)
                    }
                }
            }
        }
        print("Ground contact at 30/60/120 Hz, 4 sizes, both directions, walk and run:", checks, "checks, max drift",maxDrift,"pt")
        precondition(checks>4500 && maxDrift<0.002)
        // A short start followed by a stop used to drag the loaded paw
        // inward as stride increased, then back as the walk faded out.
        for hz in [30,60,120] {
            let dt=1.0/Double(hz), scale=0.62
            var feet=FootContacts(), state=PointerState()
            state.cat.heading = -.pi/2
            state.cat.tailHeading=state.cat.heading
            state.cat.phase=0.5
            var last=CGPoint.zero, planted:Double?
            for n in 0...hz {
                let pt=CGPoint(x:-min(0.16,Double(n)*dt)*36,y:0)
                state.update(delta:CGPoint(x:pt.x-last.x,y:0),dt:dt,buttons:0,clicks:0,scroll:false,volume:false,scale:scale)
                state.advanceFeet(from:last,to:pt,scale:scale,dt:dt)
                let raw=InkFrame(desktop:state.cat,action:state.act,age:state.age,time:Double(n)*dt)
                let frame=feet.apply(raw,state:state,at:pt,scale:scale,dt:dt)
                let rear=pt.x+Double(frame.rows[14].x)*scale
                if n==0 { planted=rear }
                if state.act == .walk { precondition(abs(rear-planted!)<0.001) }
                if state.cat.settle>0 && state.age<0.1 {
                    precondition(abs(rear-planted!)<0.001)
                }
                if n==hz*3/5 { precondition(abs(raw.rows[14].x-frame.rows[14].x)<0.001) }
                last=pt
            }
        }
        print("Foot placement at start and stop passed at 30/60/120 Hz")
        // Stop at every part of a stride. Airborne feet must descend
        // immediately, while the loaded feet stay fixed until touchdown.
        for running in [false,true] {
            for index in 0..<128 {
                var s=PointerState(), feet=FootContacts()
                s.act=running ? .run : .walk
                s.cat.runBlend=running ? 1 : 0
                s.cat.heading = -.pi/2
                s.cat.phase=Double(index%64)/64
                s.cat.stride=1
                if index>=64 {
                    // Approach the stop vertically at changing speeds, after a turn.
                    s.cat.heading=0
                    for n in 1...14 {
                        let prev=CGPoint(x:0,y:Double(15-n)*Double(15-n)*0.05)
                        let next=CGPoint(x:0,y:Double(14-n)*Double(14-n)*0.05)
                        s.cat.heading=0.014*Double(14-n)
                        s.advanceFeet(from:prev,to:next,scale:1,dt:1/60)
                        let pose=InkFrame(desktop:s.cat,action:s.act,age:0,time:0)
                        _=feet.apply(pose,state:s,at:next,scale:1,dt:1/60)
                    }
                }
                let raw=InkFrame(desktop:s.cat,action:s.act,age:0,time:0)
                let start=feet.apply(raw,state:s,at:.zero,scale:1,dt:1/60)
                let paws=[8,11,14,17]
                let loaded=paws.map { i -> Bool in
                    let p=raw.rows[i]
                    return (p.z*0.54-p.y)/(1+0.54*0.54)<6.41
                }
                s.act = .idle
                s.cat.settle=1
                s.cat.runBlend=0
                s.cat.stride=0
                let rest=InkFrame(desktop:s.cat,action:.idle,age:0,time:0)
                for t in [0.04,0.08,0.12,0.18,0.23] {
                    s.age=t
                    let f=feet.apply(rest,state:s,at:.zero,scale:1,dt:0.04)
                    var fixed=0
                    for (k,i) in paws.enumerated() {
                        let a=start.rows[i], b=f.rows[i], c=rest.rows[i]
                        if t<0.12 && loaded[k] {
                            if abs(a.x-b.x)+abs(a.y-b.y)<0.001 { fixed+=1 }
                        } else if !loaded[k] {
                            let progress=Float(ease(t/0.12))
                            precondition(abs(b.y-(a.y+(c.y-a.y)*progress))<0.001)
                            if t>=0.12 { precondition(abs(b.x-c.x)<0.001) }
                        }
                    }
                    if t<0.12 && loaded.contains(true) { precondition(fixed>=1) }
                }
            }
        }
        print("256 stops from walk and run, horizontal and variable-speed vertical, passed")


    }
}
