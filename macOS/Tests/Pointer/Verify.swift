import AppKit

// Use the application's real window and renderer without touching the desktop
// cursor. Zero opacity keeps the test panel invisible even if a check fails.
private final class SimulatedCursor: CursorBackend {
    private let lock=NSLock()
    private var shown=true, working=true, releasable=true
    private var attempt:DispatchSemaphore?
    private var hiddenCount=0, shownCount=0
    private var permitted=true
    var allowed:Bool {
        get { lock.withLock { permitted } }
        set { lock.withLock { permitted=newValue } }
    }
    var hides:Int { lock.withLock { hiddenCount } }
    var shows:Int { lock.withLock { shownCount } }
    var visible:Bool? { lock.withLock { shown } }
    var effective:Bool {
        get { lock.withLock { working } }
        set { lock.withLock { working=newValue } }
    }
    var canRelease:Bool {
        get { lock.withLock { releasable } }
        set { lock.withLock { releasable=newValue } }
    }
    func overrideCursor(wait:Bool=false) {
        let signal=DispatchSemaphore(value:0)
        lock.withLock {
            shown=true
            attempt=wait ? signal:nil
        }
        if wait {
            // The main thread is deliberately unavailable to render or poll.
            precondition(signal.wait(timeout:.now()+0.1) == .success,"no independent repair")
        }
    }
    func background(_ on:Bool) -> Bool { !on || allowed }
    func hide() -> Bool {
        lock.withLock {
            precondition(hiddenCount==shownCount)
            hiddenCount+=1
            shown = !working
            attempt?.signal()
            attempt=nil
            return true
        }
    }
    func show() -> Bool {
        lock.withLock {
            precondition(hiddenCount==shownCount+1)
            guard releasable else { return false }
            shownCount+=1
            shown=true
            return true
        }
    }
}

@main enum VerifyPointer {
    @MainActor static func main() throws {
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let backend=SimulatedCursor()
        let pointer=SystemPointer(backend:backend)
        let settings=CursorSettings(defaults:nil)
        let owner=CursorDelegate(settings:settings,pointer:pointer)
        owner.overlay=try Overlay(renderer:InkRenderer())
        owner.overlay.panel.alphaValue=0
        owner.configureMenu()
        defer { owner.hide() }
        func expect(cat:Bool, arrow:Bool, _ label:String) {
            let panel=owner.overlay.panel
            precondition(panel.isVisible==cat && backend.visible==arrow,label)
            precondition(panel.ignoresMouseEvents && panel.alphaValue==0)
            let showMarker=cat && !arrow
            precondition(owner.overlay.hasVisibleMarker==showMarker,label)
            precondition(owner.overlay.marker.isHidden != showMarker,label)
            precondition(owner.overlay.marker.animation(forKey:"hidden")==nil,label)
            precondition(owner.overlay.marker.animation(forKey:"position")==nil,label)
            precondition(backend.hides-backend.shows == (pointer.acquired ? 1 : 0))
        }
        let screen=NSScreen.main!
        let point=CGPoint(x:screen.frame.midX,y:screen.frame.midY)
        func render() { owner.draw(at:point,on:screen,visibleFrame:screen.frame) }
        func tick() {
            render()
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.018))
        }
        func awaitWithdrawal() {
            let deadline=CACurrentMediaTime()+0.1
            while pointer.withdrawing && CACurrentMediaTime()<deadline {
                RunLoop.main.run(until:Date(timeIntervalSinceNow:0.002))
            }
            precondition(!pointer.withdrawing)
        }
        var source = CursorDelegate.Surface.other
        owner.systemSurface = { _ in source }
        backend.allowed=false
        tick()
        expect(cat:false,arrow:true,"refused at startup")
        precondition(pointer.blocked)
        backend.allowed=true
        owner.foregroundChanged()
        tick()
        expect(cat:true,arrow:false,"activation restores replacement")
        owner.applicationWillResignActive(Notification(name:NSApplication.willResignActiveNotification))
        awaitWithdrawal()
        expect(cat:false,arrow:true,"withdraw before foreground handoff")
        owner.foregroundChanged()
        tick()
        expect(cat:true,arrow:false,"replacement after handoff")
        // Simulate a compositor that never acknowledges withdrawal. Our own
        // transparent test panel stays ordered until the safety timeout.
        pointer.restoreAfterWithdrawal(of:CGWindowID(owner.overlay.panel.windowNumber))
        awaitWithdrawal()
        precondition(backend.visible==true && !pointer.acquired)
        owner.rebuild()
        tick()
        expect(cat:true,arrow:false,"rebuild after withdrawal timeout")
        let beforeRepair=owner.drawCount
        for _ in 0..<12 {
            backend.overrideCursor(wait:true)
            expect(cat:true,arrow:false,"override while main thread is blocked")
        }
        precondition(owner.drawCount==beforeRepair)
        source = .files
        backend.effective=false
        backend.overrideCursor(wait:true)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.03))
        expect(cat:true,arrow:true,"background loss clears yarn while retaining the cat")
        source = .other
        backend.effective=true
        owner.foregroundChanged()
        tick()
        expect(cat:true,arrow:false,"reacquire after background failure")
        // Queue a loss, leave replacement mode, and re-enter before delivery.
        // An old callback must not withdraw or acquire on behalf of a new session.
        for mode in 0..<3 {
            backend.effective=false
            backend.overrideCursor(wait:true)
            if mode==0 { owner.menuWillOpen(owner.menu) }
            if mode==1 { settings.enabled=false }
            if mode==2 { settings.companion=true }
            source = .other
            backend.effective=true
            let stopped=backend.hides
            awaitWithdrawal()
            precondition(backend.hides==stopped && stopped==backend.shows && backend.visible==true)
            if mode==0 { owner.menuDidClose(owner.menu) }
            if mode==1 { settings.enabled=true }
            if mode==2 { settings.companion=false }
            tick()
            expect(cat:true,arrow:false,"stale repair after handoff")
            precondition(backend.hides==stopped+1)
        }
        print("PASS 12 blocked-main overrides without a render, failure handoff, pending menu/pause/companion callbacks")
        let host=owner.overlay.panel.contentView!.layer!
        let marker=owner.overlay.marker
        marker.isHidden=true
        precondition(!owner.overlay.hasVisibleMarker)
        marker.isHidden=false
        precondition(owner.overlay.hasVisibleMarker)
        func markerPixels() -> [UInt8] {
            let bitmap=CGContext(data:nil,width:24,height:24,bitsPerComponent:8,bytesPerRow:96,
                                 space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                 bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            bitmap.scaleBy(x:2,y:2)
            marker.render(in:bitmap)
            return Array(UnsafeBufferPointer(start:bitmap.data!.assumingMemoryBound(to:UInt8.self),count:24*96))
        }
        let pixels=markerPixels()
        var malt=0, grooves=0
        for y in 3..<21 {
            for x in 3..<21 where hypot(Double(x)-11.5,Double(y)-11.5)<9 {
                let i=y*96+x*4
                let red=Int(pixels[i]), green=Int(pixels[i+1]), blue=Int(pixels[i+2])
                precondition(red>=green && green>blue && pixels[i+3]>245)
                if red>205 && green>140 && green-blue>42 { malt+=1 }
                if red<190 && green<135 && blue<88 { grooves+=1 }
            }
        }
        precondition(malt>65 && grooves>20 && pixels[12*4+1]>210)
        // Crop the winding as it crosses the rim and continues to the tip.
        func tipPixels() -> [UInt8] {
            let bitmap=CGContext(data:nil,width:24,height:24,bitsPerComponent:8,bytesPerRow:96,
                                 space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                 bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            bitmap.scaleBy(x:4,y:4)
            bitmap.translateBy(x:-9,y:3)
            marker.render(in:bitmap)
            return Array(UnsafeBufferPointer(start:bitmap.data!.assumingMemoryBound(to:UInt8.self),count:24*96))
        }
        let tip=tipPixels()
        let beyond=stride(from:0,to:tip.count,by:4).filter { $0%96>=48 }
        let thread=beyond.filter { Int(tip[$0])-Int(tip[$0+2])>70 }
        let white=beyond.filter { tip[$0+2]>165 }
        precondition(thread.count>=4 && white.count>=4)
        var state=PointerState()
        var time=owner.clock
        var samples=0, maxError=0.0, minInset=Double.infinity
        func drawSample(_ label:String, at location:CGPoint?=nil, yarn:Bool=false) {
            time+=1/60
            var checked=false
            let hotspot=location ?? point
            let ok=owner.overlay.draw(&state,at:hotspot,on:screen,scale:settings.scale,time:time,
                                      style:settings.style,ensurePointerHidden:{
                checked=true
                return pointer.update(at:ProcessInfo.processInfo.systemUptime)
            })
            precondition(ok && checked,label)
            expect(cat:true,arrow:false,label)
            let layers=host.sublayers!.filter { !$0.isHidden }
            precondition(layers.first === owner.overlay.surface && layers.last === marker,label)
            precondition(layers.count == (yarn ? 5 : 2),label)
            precondition(marker.bounds.size==CGSize(width:12,height:12) && marker.cornerRadius==6)
            precondition(marker.backgroundColor==NSColor.white.cgColor && marker.borderWidth==0)
            let p=owner.overlay.panel.convertPoint(toScreen:marker.position)
            maxError=max(maxError,hypot(p.x-hotspot.x,p.y-hotspot.y))
            let b=host.bounds, f=marker.frame
            precondition(f.maxX+4<=b.maxX && f.minY-3>=b.minY,label)
            minInset=min(minInset,f.minX-b.minX,b.maxX-f.maxX,f.minY-b.minY,b.maxY-f.maxY)
            precondition(maxError<0.001 && minInset>=0,label)
            samples+=1
        }
        func turnSince(_ start:Double) -> Double {
            let delta=owner.overlay.markerAngle-start
            return atan2(sin(delta),cos(delta))
        }
        owner.hide()
        let hiddenAngle=owner.overlay.markerAngle
        drawSample("seed after withdrawal")
        precondition(turnSince(hiddenAngle)==0)
        let texture=owner.overlay.markerTexture.contents as! CGImage
        let seedTip=tipPixels()
        for dx in -1...1 {
            for dy in -1...1 where dx != 0 || dy != 0 {
                let start=owner.overlay.markerAngle, before=markerPixels()
                let next=CGPoint(x:point.x+CGFloat(dx),y:point.y+CGFloat(dy))
                drawSample("roll",at:next)
                let turn=turnSince(start), moved=markerPixels()
                precondition(abs(abs(turn)-hypot(Double(dx),Double(dy))/6)<1e-8)
                precondition(before != moved)
                precondition(owner.overlay.markerTexture.contents as! CGImage !== texture)
                precondition(owner.overlay.markerTexture.affineTransform().isIdentity)
                let movedTip=tipPixels()
                drawSample("stop",at:next)
                precondition(turnSince(start)==turn && moved==markerPixels() && movedTip==tipPixels())
                drawSample("reverse")
                precondition(abs(turnSince(start))<1e-8)
                precondition(owner.overlay.markerTexture.contents as! CGImage === texture)
                precondition(tipPixels()==seedTip)
            }
        }
        let start=owner.overlay.markerAngle
        drawSample("fast roll",at:CGPoint(x:point.x+120,y:point.y))
        precondition(abs(abs(turnSince(start))-18/60)<1e-8)
        for step in 1...5 {
            drawSample("roll to quarter turn",at:CGPoint(x:point.x+120+CGFloat(step)*2,y:point.y))
        }
        precondition(tipPixels() != seedTip,"loose end follows the winding")
        var lastCenter:Double?
        for phase in 0...72 {
            drawSample("tip continuity",at:CGPoint(x:point.x+130+CGFloat(phase)*CGFloat.pi/6,y:point.y))
            let crop=tipPixels()
            var previous=Set(0..<24)
            for x in 0..<16 {
                let rows=(0..<24).filter { y in
                    let i=y*96+x*4
                    return Int(crop[i])-Int(crop[i+2])>60 && previous.contains(y)
                }
                precondition(rows.count>=2,"disconnected yarn at the rim")
                previous=Set(rows.flatMap { [$0-1,$0,$0+1] })
                if x==12 {
                    let center=Double(rows.reduce(0,+))/Double(rows.count)
                    if let lastCenter { precondition(abs(center-lastCenter)<=1,"jumping tip") }
                    lastCenter=center
                }
            }
        }
        precondition(owner.overlay.markerTexture.animationKeys()?.isEmpty != false)
        print("PASS spherical roll in 8 directions, stop, reverse, speed limit and frame reuse. Malt/groove pixels",malt,grooves)
        print("PASS connected yarn over 72 phases. Thread/white pixels beyond rim",thread.count,white.count)
        // AppKit can round an origin differently from the requested box.
        // Once the actual panel stops, the stride must stop too.
        state.act = .walk
        state.cat.heading = .pi/2
        state.cat.stride=1
        for _ in 0..<30 { drawSample("settle panel") }
        let origin=owner.overlay.panel.frame.origin, phase=state.cat.phase
        for _ in 0..<6 {
            drawSample("stationary panel")
            precondition(owner.overlay.panel.frame.origin==origin && state.cat.phase==phase)
        }
        for style in CatioStyle.allCases {
            settings.style=style
            state=PointerState()
            drawSample("idle")
            state.update(delta:.zero,dt:1/60,buttons:1,clicks:1,scroll:false,volume:false)
            drawSample("tap")
            state.update(delta:CGPoint(x:8,y:0),dt:1/60,buttons:1,clicks:0,scroll:false,volume:false)
            precondition(state.isDragging)
            drawSample("drag")
            state.start(.yarn,preview:true)
            drawSample("yarn preview",yarn:true)
        }
        let bounds=screen.frame
        for style in CatioStyle.allCases {
            settings.style=style
            for (size,_,_) in CursorSettings.sizes {
                settings.scale=CGFloat(size)/100
                state=PointerState()
                for x in [bounds.minX,bounds.maxX-0.5,bounds.midX+0.25] {
                    for y in [bounds.maxY-0.5,bounds.minY,bounds.midY+0.25] {
                        let p=CGPoint(x:x,y:y)
                        state.update(delta:.zero,dt:1/60,buttons:0,clicks:0,scroll:false,volume:false)
                        drawSample("edge move",at:p)
                        for n in 0...4 {
                            state.update(delta:.zero,dt:1/60,buttons:1,clicks:n==0 ? 1:0,scroll:false,volume:false)
                        }
                        drawSample("edge contact",at:p)
                        state.update(delta:CGPoint(x:8,y:0),dt:1/60,buttons:1,clicks:0,scroll:false,volume:false)
                        precondition(state.isDragging)
                        drawSample("edge drag",at:p)
                    }
                }
            }
        }
        print("Hotspot samples",samples,"max error",maxError,"pt, minimum panel margin",minInset,"pt")
        for style in CatioStyle.allCases {
            settings.style=style
            tick()
            expect(cat:true,arrow:false,"role switch")
            source = .files
            backend.effective=false
            backend.overrideCursor()
            owner.foregroundChanged()
            expect(cat:true,arrow:true,"override on activation")
            let frames=owner.drawCount
            for attempt in 0..<20 {
                tick()
                expect(cat:true,arrow:true,"persistent override")
                precondition(owner.overlay.besideSystemCursor)
                precondition(abs(owner.overlay.panel.frame.midX-point.x)>62*settings.scale+10)
                precondition(owner.overlay.panel.level == Overlay.fallbackLevel)
                if attempt==4 { precondition(owner.drawCount>frames,"cat must keep following") }
            }
            source = .other
            backend.effective=true
            for _ in 0..<25 where !owner.overlay.hasVisibleMarker { tick() }
            expect(cat:true,arrow:false,"automatic recovery")
        }
        let bottom = CGRect(x:bounds.minX,y:bounds.minY+72,width:bounds.width,height:bounds.height-100)
        let left = CGRect(x:bounds.minX+64,y:bounds.minY,width:bounds.width-64,height:bounds.height-28)
        let right = CGRect(x:bounds.minX,y:bounds.minY,width:bounds.width-64,height:bounds.height-28)
        precondition(!CursorDelegate.dockArea(CGPoint(x:point.x,y:bounds.maxY-2),frame:bounds,visible:bottom))
        precondition(!CursorDelegate.dockArea(point,frame:bounds,visible:bounds))
        let areas = [(bottom,CGPoint(x:point.x,y:bounds.minY+10)),
                     (left,CGPoint(x:bounds.minX+8,y:point.y)),
                     (right,CGPoint(x:bounds.maxX-8,y:point.y))]
        source = .dock
        for (size,_,_) in CursorSettings.sizes {
            settings.scale=CGFloat(size)/100
            tick()
            for (usable,p) in areas {
                let hides=backend.hides
                for n in 0..<12 {
                    let shifted=CGPoint(x:p.x+(usable == bottom ? CGFloat(n) : 0),
                                        y:p.y+(usable == bottom ? 0 : CGFloat(n)))
                    owner.draw(at:shifted,on:screen,visibleFrame:usable)
                    expect(cat:true,arrow:true,"Dock keeps cat with no second cursor")
                    precondition(!pointer.acquired && backend.hides==hides && !settings.companion)
                    let rect=owner.overlay.panel.frame
                    let gap:CGFloat
                    if usable == bottom {
                        gap = rect.minY + 40*settings.scale - usable.minY
                    } else if usable == left {
                        gap = rect.midX - 62*settings.scale - usable.minX
                    } else {
                        gap = usable.maxX - rect.midX - 62*settings.scale
                    }
                    precondition(abs(gap-5)<1.1,"visible paw or flank must follow the Dock edge")
                    if n==0 { print("Dock edge clearance",size,gap) }
                    precondition(owner.overlay.panel.level == Overlay.fallbackLevel)
                }
                source = .other
                tick()
                expect(cat:true,arrow:false,"leaving the Dock restores hotspot")
                source = .dock
                precondition(owner.overlay.panel.level == Overlay.cursorLevel)
            }
        }
        print("PASS 144 Dock samples, three edges, four sizes, no hides, no overlap, restore on exit")
        owner.draw(at:areas[0].1,on:screen,visibleFrame:bottom)
        owner.updateProtectedUI("com.apple.SecurityAgent")
        awaitWithdrawal()
        tick()
        expect(cat:false,arrow:true,"security dialog leaves only system cursor")
        owner.updateProtectedUI(nil)
        source = .other
        tick()
        expect(cat:true,arrow:false,"return after protected UI")
        source = .dock
        owner.draw(at:areas[1].1,on:screen,visibleFrame:left)
        source = .other
        settings.enabled=false
        awaitWithdrawal()
        tick()
        expect(cat:false,arrow:true,"paused in Dock")
        settings.enabled=true
        tick()
        expect(cat:true,arrow:false,"return after pause in Dock")
        print("PASS security and pause override the Dock fallback")
        owner.draw(at:areas[0].1,on:screen,visibleFrame:bottom)
        expect(cat:true,arrow:false,"clear desktop in the reserved strip retains replacement")
        owner.draw(at:point,on:screen,visibleFrame:bounds)
        source = .dock
        backend.effective=false
        backend.overrideCursor()
        tick()
        expect(cat:true,arrow:true,"revealed Dock without a reserved strip")
        source = .other
        backend.effective=true
        tick()
        expect(cat:true,arrow:false,"leaving unreserved Dock")
        print("PASS uncovered strip and auto-hidden Dock recovery")
        backend.effective=false
        source = .other
        backend.overrideCursor()
        tick()
        expect(cat:false,arrow:true,"unknown protected owner wins")
        backend.effective=true
        owner.foregroundChanged()
        tick()
        expect(cat:true,arrow:false,"resume after unrecognized override")
        source = .files
        backend.canRelease=false
        backend.overrideCursor()
        tick()
        expect(cat:true,arrow:true,"failed show")
        source = .other
        backend.canRelease=true
        owner.foregroundChanged()
        tick()
        expect(cat:true,arrow:false,"balanced reacquisition")
        // Re-enter before a pending release callback, then let the old
        // deadline expire. It must not release the new frame's count.
        owner.menuWillOpen(owner.menu)
        owner.menuDidClose(owner.menu)
        render()
        let resumedShows=backend.shows
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05))
        precondition(backend.shows==resumedShows)
        expect(cat:true,arrow:false,"immediate reopen cancels stale release")
        settings.enabled=false
        render()
        awaitWithdrawal()
        expect(cat:false,arrow:true,"pause completes asynchronous release")
        settings.enabled=true
        tick()
        expect(cat:true,arrow:false,"resume after release")
        owner.menuWillOpen(owner.menu)
        render()
        awaitWithdrawal()
        expect(cat:false,arrow:true,"menu")
        owner.menuDidClose(owner.menu)
        tick()
        expect(cat:true,arrow:false,"menu dismissed")
        settings.companion=true
        awaitWithdrawal()
        tick()
        expect(cat:true,arrow:true,"explicit companion mode")
        settings.enabled=false
        tick()
        expect(cat:false,arrow:true,"pause")
        settings.companion=false
        settings.enabled=true
        tick()
        expect(cat:true,arrow:false,"resume")
        backend.effective=false
        backend.overrideCursor(wait:true)
        owner.applicationWillTerminate(Notification(name:NSApplication.willTerminateNotification))
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.025))
        expect(cat:false,arrow:true,"exit")
        print("PASS ordered withdrawal, bounded release, re-entry, rebuild, pause, companion and termination")
        precondition(backend.hides==backend.shows)
        print("PASS marker on idle, tap, drag and yarn preview, refusal, foreground handoff, all roles, persistent override, recovery, failed show, menu, companion, pause, resume, exit. Balanced hides/shows",backend.hides,backend.shows)
    }
}
