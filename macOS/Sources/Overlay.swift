import AppKit
import simd
import QuartzCore
import Metal

// The panel follows the AppKit hotspot without moving it or receiving clicks.
final class Overlay {
    let renderer: InkRenderer
    let panel: NSPanel
    let surface = CAMetalLayer()
    let marker = CALayer()
    let markerTexture = CALayer()
    private(set) var markerAngle = 0.0
    private var markerPoint = CGPoint.zero
    private var markerDirection = CGVector.zero
    private var markerSpin = -1.0
    private let yarn = Overlay.yarnLayer()
    private let strand = CAShapeLayer()
    private let strandEdge = CAShapeLayer()
    private var lastBall = CGPoint.zero
    private var ballVelocity = CGVector.zero

    var hasVisibleMarker: Bool {
        guard let host=panel.contentView?.layer else { return false }
        return panel.isVisible && marker.superlayer === host && !marker.isHidden
            && marker.opacity>0 && !marker.bounds.isEmpty && host.bounds.contains(marker.frame)
    }

    private static func yarnColor(light:Float, groove:Float) -> SIMD3<Float> {
        let tone=min(1,max(0,light-0.26*groove-0.25*groove*groove))
        return SIMD3<Float>(132,65,30)+SIMD3<Float>(122,147,112)*tone
    }

    // Orthographic views of three windings on a sphere. Rotating the
    // winding planes keeps the illumination and silhouette in screen space.
    private static let yarnFrames: [CGImage] = {
        let count=72, size=48, width=64, height=60
        let light=simd_normalize(SIMD3<Float>(-0.48,0.72,0.68))
        let axis=simd_normalize(SIMD3<Float>(0.08,1,-0.34))
        let space=CGColorSpace(name:CGColorSpace.sRGB)!
        return (0..<count).map { index in
            let angle=Float(index)*2 * .pi/Float(count)
            let rotation=simd_quatf(angle:angle,axis:axis)
            let across=rotation.act(simd_normalize(SIMD3<Float>(0.82,-0.57,0.12)))
            let under=rotation.act(simd_normalize(SIMD3<Float>(0.63,0.77,-0.15)))
            let base=rotation.act(simd_normalize(SIMD3<Float>(-0.2,0.96,0.22)))
            // Leave 4 pt to the right and 3 pt below the ball for the loose end.
            let ctx=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                              space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            let bytes=ctx.data!.assumingMemoryBound(to:UInt8.self)
            for row in 0..<size {
                for col in 0..<size {
                    let px=Float(col)-23.5, py=23.5-Float(row)
                    let r=sqrt(px*px+py*py)
                    let coverage=min(1,21.5-r)
                    guard coverage>0 else { continue }
                    let x=px/max(21,r), y=py/max(21,r)
                    let n=SIMD3<Float>(x,y,sqrt(max(0,1-x*x-y*y)))
                    let a=simd_dot(n,across), b=simd_dot(n,under), c=simd_dot(n,base)
                    // A pair of thicker cords lies over three finer loops.
                    let top=a*2.42+0.11*b*b
                    let mid=b*2.68-0.18*a*a
                    let plane:SIMD3<Float>, phase:Float, occlusion:Float
                    if abs(top)<1 {
                        plane=across
                        phase=top
                        occlusion=0
                    } else if abs(mid)<1.5 {
                        plane=under
                        phase=mid+0.5
                        occlusion=max(0,1.25-abs(top))
                    } else {
                        plane=base
                        phase=c*2.85-0.1*b
                        occlusion=max(0,1.25-abs(top),1.75-abs(mid))
                    }
                    let d=2*(phase-floor(phase))-1
                    let groove=d*d
                    let tangent=plane-n*simd_dot(n,plane)
                    let diffuse=simd_dot(n,light)+0.4*d*simd_dot(tangent,light)
                    let fibers=0.038*sin(phase*24+2*sin(c*13+a*9))+0.023*sin(phase*41+b*5)
                    let yarn=yarnColor(light:0.6+0.36*diffuse-occlusion+fibers,groove:groove)*coverage
                    let i=(row*width+col)*4
                    bytes[i]=UInt8(yarn.x)
                    bytes[i+1]=UInt8(yarn.y)
                    bytes[i+2]=UInt8(yarn.z)
                    bytes[i+3]=UInt8(255*coverage)
                }
            }
            drawYarnTip(bytes:bytes,width:width,height:height,angle:angle)
            return ctx.makeImage()!
        }
    }()

    // The last winding crosses the edge in one continuous arc, tapering
    // toward its free end. Use the same groove and warm palette as the ball.
    private static func drawYarnTip(bytes:UnsafeMutablePointer<UInt8>,width:Int,height:Int,angle:Float) {
        let lift=0.19*sin(angle)
        for col in 20..<width {
            let x=(Float(col)+0.5)/4
            let t=min(x,13)-8, bend=max(0,t-2.5)
            let y=1.4-0.69*t+0.057*t*t+0.05*bend*bend+lift
            let slope = -0.69+0.114*t+0.1*bend
            let radius=0.76-0.04*max(0,t)
            let fade=min(1,(x-5)/2.3)
            for row in 20..<height {
                let dy=(11.875-Float(row)/4-y)/sqrt(1+slope*slope)
                let dx=max(0,x-13)
                let distance=sqrt(dx*dx+dy*dy)
                let white=min(1,0.5+4*(radius+0.59-distance))
                guard white>0 else { continue }
                let core=max(0,min(1,0.5+4*(radius-distance)))*fade
                let d=min(1,distance/radius), groove=d*d
                let fibers=0.041*sin(11*dy+sin(t*2+angle))
                let yarn=yarnColor(light:0.67+0.1*dy+fibers,groove:groove)
                let i=(row*width+col)*4
                // Fill only uncovered pixels with the outer white stroke.
                let rim=(255-Float(bytes[i+3]))*white
                for channel in 0..<3 {
                    let under=Float(bytes[i+channel])+rim
                    bytes[i+channel]=UInt8(under+(yarn[channel]-under)*core)
                }
                bytes[i+3]=UInt8(Float(bytes[i+3])+rim)
            }
        }
    }

    private func rollMarker(to point: CGPoint, dt: Double) {
        defer { markerPoint=point }
        // Start a fresh path after a menu, pause, or system cursor handoff.
        guard !marker.isHidden else { markerDirection = .zero; return }
        let dx=point.x-markerPoint.x, dy=point.y-markerPoint.y
        let distance=hypot(dx,dy)
        guard distance>0 else { return }
        let direction=CGVector(dx:dx/distance,dy:dy/distance)
        // Use arc length even on diagonals. Keep the spin through bends and
        // alternating horizontal/vertical pixels, reverse it on a turn back.
        if markerDirection == .zero {
            markerSpin=(abs(dx)>=abs(dy) ? dx : dy)>0 ? -1 : 1
        } else if markerDirection.dx*direction.dx + markerDirection.dy*direction.dy < -0.5 {
            markerSpin = -markerSpin
        }
        markerDirection=direction
        let turn=min(distance/marker.cornerRadius,18*dt,.pi/6)
        markerAngle=(markerAngle+markerSpin*turn).truncatingRemainder(dividingBy:2 * .pi)
        let count=Self.yarnFrames.count
        let step=Int((-markerAngle*Double(count)/(2 * .pi)).rounded())
        markerTexture.contents=Self.yarnFrames[(step+count)%count]
    }

    static func yarnLayer() -> CALayer {
        let ball = CALayer()
        ball.bounds=CGRect(x:0,y:0,width:24,height:24)
        ball.cornerRadius=12
        ball.backgroundColor=NSColor(calibratedRed:1,green:0.69,blue:0.12,alpha:1).cgColor
        ball.borderWidth=1.3
        ball.borderColor=NSColor(calibratedWhite:1,alpha:0.94).cgColor
        ball.masksToBounds=true
        let thread=CAShapeLayer()
        let path=CGMutablePath()
        for d in [-5.0,-1,3,7] {
            path.move(to:CGPoint(x:1,y:8+d))
            path.addQuadCurve(to:CGPoint(x:20,y:22+d),control:CGPoint(x:9,y:8+d))
        }
        for d in [0.0,4,8] {
            path.move(to:CGPoint(x:6+d,y:8))
            path.addQuadCurve(to:CGPoint(x:15+d,y:24),control:CGPoint(x:15+d,y:14))
        }
        thread.path=path
        thread.strokeColor=NSColor(calibratedRed:0.64,green:0.31,blue:0.03,alpha:1).cgColor
        thread.fillColor=nil
        thread.lineWidth=1.3
        thread.lineCap = .round
        ball.addSublayer(thread)
        ball.isHidden=true
        return ball
    }
    private var lastSize = CGSize.zero
    private var bodyPoint: CGPoint?
    private var renderTime = 0.0
    private var feet=FootContacts()

    // Switch between following on the floor and following below the ball.
    // Move out to one side before lowering the body past the hotspot.
    private var belowBall=false
    private var edgePhase=0.0
    private var edgeSide=1.0
    private func follow(point:CGPoint, bounds:CGRect, scale:Double, floor:Double,
                        target:CGPoint, dt:Double) -> CGPoint {
        let room=bounds.maxY-point.y-110*scale-floor
        let reset = !panel.isVisible || dt>=0.15
        if reset || room > 72*scale { belowBall=false }
        if room < 40*scale { belowBall=true }
        if reset { edgePhase = belowBall ? 1 : 0 }
        let reach=100*scale+10
        let inset=reach+62*scale
        if edgePhase==0 || edgePhase==1 {
            edgeSide = target.x<point.x ? -1 : 1
            if point.x-bounds.minX < inset+160 { edgeSide=1 }
            if bounds.maxX-point.x < inset+160 { edgeSide = -1 }
        }
        edgePhase=min(1,max(0,edgePhase+(belowBall ? dt : -dt)/0.42))
        // A fast approach can use up the headroom before the first step.
        if room<0 { edgePhase=max(0.3,edgePhase) }
        let roomX=edgeSide>0 ? bounds.maxX-point.x : point.x-bounds.minX
        if roomX < inset && edgePhase>0 && edgePhase<1 {
            edgePhase = belowBall ? 1 : 0
        }
        let side=ease(min(edgePhase,1-edgePhase)/0.3)
        let down=ease((edgePhase-0.3)/0.4)
        let x=target.x+(point.x+edgeSide*reach-target.x)*side
        let y=min(point.y+72*scale-9,max(target.y,point.y+floor))
        return CGPoint(x:x,y:y+(point.y-116*scale-10-y)*down)
    }

    static func strandPath(_ angle:Double) -> CGPath {
        let path=CGMutablePath()
        path.move(to:CGPoint(x:2,y:-9))
        let wave=2.4*sin(angle*0.6)
        path.addCurve(to:CGPoint(x:20,y:-12),control1:CGPoint(x:9,y:-17+wave),
                      control2:CGPoint(x:13,y:-9-wave))
        path.addQuadCurve(to:CGPoint(x:32,y:-11+wave),control:CGPoint(x:27,y:-16-wave))
        return path
    }

    init(renderer: InkRenderer) {
        self.renderer = renderer
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless,.nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.level = Self.cursorLevel
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        panel.animationBehavior = .none
        let view = NSView()
        let host = CALayer()
        view.layer = host
        view.wantsLayer = true
        panel.contentView = view
        surface.device = renderer.device
        surface.pixelFormat = .bgra8Unorm
        surface.colorspace = CGColorSpace(name:CGColorSpace.sRGB)
        surface.isOpaque = false
        surface.maximumDrawableCount = 3
        surface.allowsNextDrawableTimeout = true
        host.addSublayer(surface)
        for line in [strandEdge,strand] {
            line.fillColor=nil
            line.lineCap = .round
            line.lineWidth = line === strand ? 1.7 : 4.1
            line.strokeColor = line === strand ? yarn.backgroundColor : NSColor.white.cgColor
            host.addSublayer(line)
        }
        host.addSublayer(yarn)
        // A fixed-size hotspot above the cat and yarn, independent of pet scale.
        // withdraw() can run outside the frame's disabled-actions transaction.
        marker.actions=["hidden":NSNull(),"position":NSNull()]
        marker.bounds=CGRect(x:0,y:0,width:12,height:12)
        marker.cornerRadius=6
        marker.backgroundColor=NSColor.white.cgColor
        markerTexture.actions=["contents":NSNull()]
        markerTexture.frame=CGRect(x:0,y:-3,width:16,height:15)
        markerTexture.contents=Self.yarnFrames[0]
        marker.addSublayer(markerTexture)
        marker.shadowColor=NSColor.black.cgColor
        marker.shadowOpacity=0.25
        marker.shadowOffset=CGSize(width:0,height:-0.5)
        marker.shadowRadius=0.8
        marker.isHidden=true
        host.addSublayer(marker)
    }

    // The pose is anchored only at contact. While walking, keep the
    // pointer just in front of the toes rather than underneath the body.
    static func anchor(_ frame: InkFrame, action: Act) -> CGPoint {
        if action.isTap { return frame.tapAnchor }
        let ground=frame.rows[43]
        return CGPoint(x:Double(ground.x),y:Double(ground.y))
    }

    private(set) var besideSystemCursor = false
    private var side: CGFloat = 1
    static var cursorLevel: NSWindow.Level { NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.cursorWindow))-1) }
    static var fallbackLevel: NSWindow.Level { NSWindow.Level(rawValue: NSWindow.Level.modalPanel.rawValue+1) }

    // The system owns the hotspot. Keep the cat below system UI and clear
    // every yarn layer, including a preview or its fading trail.
    func yieldHotspot() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        marker.isHidden=true
        for layer in [yarn,strand,strandEdge] { layer.isHidden=true }
        if panel.level != Self.fallbackLevel { panel.level=Self.fallbackLevel }
        besideSystemCursor=true
        CATransaction.commit()
    }

    private func beside(_ point: CGPoint, in frame: CGRect, scale: CGFloat) -> CGPoint {
        // The Metal surface includes a wide transparent rim. Place the
        // paw baseline and the visible flank, not the edge of that surface.
        let flank=62*scale, bottom=32*scale, top=110*scale
        let low=frame.minX+flank, high=frame.maxX-flank
        let clearance=flank+14
        let x:CGFloat, y:CGFloat
        if point.y < frame.minY {
            // Stay above the bottom Dock rather than jumping across its icons.
            x=point.x
            y=frame.minY+bottom+5
        } else if point.x < frame.minX || point.x >= frame.maxX {
            x = point.x < frame.minX ? low+5 : high-5
            y = point.y-18*scale
        } else {
            if point.x+clearance > high { side = -1 }
            else if point.x-clearance < low { side = 1 }
            x=point.x+side*clearance
            y=point.y-(top-bottom)/2
        }
        return CGPoint(x:max(low,min(high,x)), y:max(frame.minY+bottom,min(frame.maxY-top,y)))
    }

    // Pause, menus and protected system UI still withdraw the entire panel.
    func withdraw() {
        besideSystemCursor=false
        marker.isHidden=true
        if panel.isVisible {
            panel.orderOut(nil)
            CATransaction.flush()
        }
    }

    @discardableResult
    func draw(_ state: inout PointerState, at point: CGPoint, on screen: NSScreen,
              scale: CGFloat, time: Double, style: CatioStyle = .black,
              companion: Bool = false, beside usableFrame: CGRect? = nil, ensurePointerHidden: () -> Bool) -> Bool {
        // Only a strike needs the posed toe to locate the window.
        let strike = state.act.isTap ? InkFrame(desktop:state.cat,action:state.act,age:state.age,time:time) : nil
        let hit = strike.map { Self.anchor($0,action:state.act) } ?? state.cat.groundAnchor
        let bounds=screen.frame
        let width=220*scale, height=212*scale
        var target=CGPoint(x:point.x-hit.x*scale,y:point.y+hit.y*scale)
        let yielding = usableFrame != nil
        let transition = yielding != besideSystemCursor
        let followBall = !companion && !state.isDragging && state.cat.dragPull==0 &&
            (state.followsGround || [.idle,.sit,.load,.lie,.sleep,.wake].contains(state.act))
        let floor=(12+13*abs(cos(state.cat.heading)))*scale+10
        if followBall {
            target.x=point.x-sin(state.cat.heading)*46*scale
            target.y=point.y+floor
        }
        // The cat follows with inertia. The hotspot itself is never filtered.
        let dt = max(0,time-renderTime)
        if let old=bodyPoint, !transition, !yielding, panel.isVisible, dt < 0.15, state.cat.turn == nil {
            let rate:Double = state.act.isTap ? 44 : 24
            let lag = exp(-dt*rate)
            let dx = old.x-target.x, dy = old.y-target.y
            let cap = (state.act == .yarn ? 7.0 : 23.0)*scale
            let contact=max(Double(strike?.rows[42].x ?? 0),ease(state.cat.dragPull))
            let factor = min(lag,cap/max(0.001,hypot(dx,dy)))*(1-contact)
            target.x += dx*factor
            target.y += dy*factor
        }
        if let usableFrame {
            target=beside(point,in:usableFrame,scale:scale)
        } else if followBall {
            target=follow(point:point,bounds:bounds,scale:scale,floor:floor,target:target,dt:dt)
        }
        renderTime=time
        let centerX=min(bounds.maxX-62*scale,max(bounds.minX+62*scale,target.x))
        let floorY=min(bounds.maxY-110*scale,max(bounds.minY+32*scale,target.y))
        bodyPoint=CGPoint(x:centerX,y:floorY)
        let backing=screen.backingScaleFactor
        // Leave a transparent rim for the unscaled ball on small panels.
        let padX=companion ? 0.0 : max(0,20-10*scale).rounded(.up)
        let padY=companion ? 0.0 : max(0,20-24*scale).rounded(.up)
        let box = CGRect(x:((centerX-110*scale)*backing).rounded()/backing-padX,
                         y:((floorY-72*scale)*backing).rounded()/backing,
                         width:width+2*padX,height:height+padY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let previous=panel.frame
        if previous != box { panel.setFrame(box,display:false) }
        // AppKit can round a requested half-point origin. Measure both gait
        // and planted pads in the panel's actual screen coordinates.
        let origin=panel.frame.origin
        if !transition && panel.isVisible && abs(previous.width-box.width) < 1 {
            state.advanceFeet(from:previous.origin,to:origin,scale:scale,dt:dt)
        } else { feet=FootContacts() }
        let pose = strike ?? InkFrame(desktop:state.cat,action:state.act,age:state.age,time:time)
        let frame = feet.apply(pose,state:state,at:origin,scale:scale,dt:dt)
        let dims=CGSize(width:(width*backing).rounded(),height:(height*backing).rounded())
        surface.frame=CGRect(x:padX,y:0,width:width,height:height)
        if lastSize != dims {
            surface.contentsScale=backing
            surface.drawableSize=dims
            lastSize=dims
        }
        let dragging=state.act == .yarn
        let release=state.cat.release
        yarn.isHidden = yielding || (!dragging && release<=0)
        strand.isHidden=yarn.isHidden
        strandEdge.isHidden=yarn.isHidden
        if dragging {
            if dt>0 && dt<0.08 && state.age>0 {
                let dx=point.x-lastBall.x, dy=point.y-lastBall.y
                let speed=min(1/dt,480*scale/max(0.01,hypot(dx,dy)))
                ballVelocity=CGVector(dx:dx*speed,dy:dy*speed)
            } else { ballVelocity = .zero }
            lastBall=point
        }
        if !yarn.isHidden {
            let drift = dragging ? 0 : (1-release*release)*0.105
            yarn.position=CGPoint(x:lastBall.x-box.minX+ballVelocity.dx*drift,
                                  y:lastBall.y-box.minY+ballVelocity.dy*drift)
            let angle=state.cat.yarnTravel/(12*scale)+ballVelocity.dx*drift/(12*scale)
            let factor=scale*(dragging ? 1 : 0.7+0.3*release)
            yarn.setAffineTransform(CGAffineTransform(rotationAngle:angle).scaledBy(x:factor,y:factor))
            yarn.opacity=dragging ? 1 : Float(ease(release))
            let path=Self.strandPath(angle)
            for line in [strandEdge,strand] {
                line.position=yarn.position
                line.path=path
                line.opacity=yarn.opacity
                line.setAffineTransform(CGAffineTransform(scaleX:factor,y:factor))
            }
        }
        guard let drawable=surface.nextDrawable(),
              let command=try? renderer.encode(frame.styled(style),target:drawable.texture,
                                               size:[220,212],origin:[110,140]) else { return false }
        command.present(drawable)
        command.commit()
        // A rendered frame is ready before we take a hide count. A refused
        // hide is not a render error: keep the pointer's retry state intact.
        if !companion && !ensurePointerHidden() {
            withdraw()
            return true
        }
        // The view and AppKit screen both use y-up points. Subtract the
        // actual origin, never the rounded request or the lagging cat centre.
        marker.contentsScale=backing
        marker.position=CGPoint(x:point.x-origin.x,y:point.y-origin.y)
        if !companion { rollMarker(to:point,dt:dt) }
        marker.isHidden=companion
        besideSystemCursor=yielding
        let level = yielding ? Self.fallbackLevel : Self.cursorLevel
        if panel.level != level { panel.level=level }
        if !panel.isVisible { panel.orderFrontRegardless() }
        return panel.isVisible
    }
}


// Keep planted pads in screen coordinates while stride length, speed and
// heading change. The free foot sheds its correction during the swing.
struct FootContacts {
    private var previous: InkFrame?
    private var origin = CGPoint.zero
    private var offsets = [SIMD2<Float>](repeating:.zero,count:4)
    private var planted = [Bool](repeating:true,count:4)
    private var braking: InkFrame?
    private var start = CGPoint.zero
    private var loaded = [Bool]()

    mutating func apply(_ frame: InkFrame, state s: PointerState, at point: CGPoint,
                        scale: Double, dt: Double) -> InkFrame {
        let m=s.cat
        let idle=s.act == .idle && m.turn == nil
        // Planted-foot corrections must never displace the paws holding the pointer.
        let rearOnly=s.isDragging && m.dragPull==1 && m.dragStride>0
        guard m.dragPull==0 || rearOnly, (idle || s.followsGround), dt<0.15, dt>0, m.resting == nil || m.resting == .zero else {
            self=FootContacts()
            return frame
        }
        let brakeTime=rearOnly ? m.dragPause-0.075 : s.age
        let stopping=rearOnly ? brakeTime>0 && brakeTime<0.24 && (m.dragStride>0.1 || braking != nil)
                              : idle && (m.settle>0 || braking != nil) && s.age<0.24
        if !stopping { braking=nil }
        if stopping && braking == nil, let pose=previous {
            braking=pose
            start=origin
            // Screen corrections translate the pad but never change its
            // height above the floor. Classify using the uncorrected pose.
            loaded=[8,11,14,17].enumerated().map { k,i in
                if rearOnly { return (i==8 || i==14) && planted[k] }
                let toe=pose.rows[i]
                let y=toe.y-offsets[k].y
                return (toe.z*0.54-y)/(1+0.54*0.54)<6.41
            }
        }
        func movement(from old:CGPoint) -> SIMD2<Float> {
            SIMD2(Float((point.x-old.x)/scale),Float((old.y-point.y)/scale))
        }
        let delta=movement(from:origin)
        defer { origin=point }
        guard let last=previous, simd_length(delta)<28, !idle || stopping else {
            previous=frame
            offsets=Array(repeating:.zero,count:4)
            planted=Array(repeating:idle,count:4)
            braking=nil
            return frame
        }
        var rows=frame.rows
        var rest=m
        rest.stride=0; rest.settle=0; rest.runBlend=0; rest.dragStride=0
        let goal=stopping ? InkFrame(desktop:rest,action:s.act,age:0,time:0) : nil
        for (k,i) in [8,11,14,17].enumerated() {
            if rearOnly && (i==11 || i==17) { continue }
            let toe=rows[i]
            var shift=SIMD2<Float>.zero
            var pickup:Float=0
            if let brake=braking, let goal {
                // Lower airborne feet first. Only choose a diagonal
                // arbitrarily if all four feet were on the ground.
                let wait=loaded[k] && (!loaded.allSatisfy { $0 } || k==0 || k==3)
                let t=min(1,max(0,brakeTime/0.12-(wait ? 1 : 0)))
                let lift=loaded[k] ? Float(2.8*sin(.pi*t)) : 0
                planted[k]=(loaded[k] && t==0) || t==1
                let a=brake.rows[i].xy-movement(from:start)
                shift=a+(goal.rows[i].xy-a)*Float(ease(t))-toe.xy
                shift.y-=lift
                if rearOnly {
                    // Preserve the height of the swinging toe as it lands.
                    let z=brake.rows[i].z+(goal.rows[i].z-brake.rows[i].z)*Float(ease(t))
                    rows[i].z=z+lift*0.54
                }
            } else {
                let fore=i==11 || i==17
                let phase=(m.phase+(i>11 ? 0.5 : 0)+(fore ? 0.79-0.04*m.profile : 0))
                    .truncatingRemainder(dividingBy:1)
                let stance=0.5+0.125*m.profile
                let height=(toe.z*0.54-toe.y)/(1+0.54*0.54)
                let support=rearOnly ? height<=5.8001
                                     : (m.runBlend>0.5 ? height<6.41 : phase<=stance)
                if support && planted[k] {
                    let target=last.rows[i].xy-delta-toe.xy
                    // A screen jump or reversal must never stretch a limb across the body.
                    let stretch=simd_length(target)
                    let reach:Float=rearOnly ? 9 : 20
                    shift=stretch>reach ? target*(reach/stretch) : target
                    // On a tight turn, pick up a foot that can no longer
                    // reach its footprint instead of sliding it over the floor.
                    if rearOnly && stretch>reach { pickup=min(4,stretch-reach) }
                } else if !support || rearOnly {
                    shift=offsets[k]*Float(max(0,1-dt/(rearOnly ? 0.06 : 0.04)))
                }
                planted[k]=support && pickup==0
                if rearOnly { rows[i].z+=shift.y/0.54+pickup*0.54 }
            }
            offsets[k]=shift
            rows[i].xy+=shift
            rows[i].y-=pickup
            rows[i-1].xy+=shift*0.5
            rows[i-1].y-=pickup*0.5
        }
        let result=InkFrame(contactRows:rows)
        previous=result
        return result
    }
}

private extension InkFrame {
    init(contactRows: [Row]) { self.rows=contactRows }
}

private extension SIMD4 where Scalar == Float {
    var xy: SIMD2<Float> {
        get { SIMD2(x,y) }
        set { x=newValue.x; y=newValue.y }
    }
}
