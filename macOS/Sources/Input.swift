import AppKit
import CoreAudio

// Sleep, display sleep and switching users can overlap and end in any order.
struct WorkspaceSuspension {
    static let resumeForPause: [Notification.Name:Notification.Name] = [
        NSWorkspace.willSleepNotification: NSWorkspace.didWakeNotification,
        NSWorkspace.screensDidSleepNotification: NSWorkspace.screensDidWakeNotification,
        NSWorkspace.sessionDidResignActiveNotification: NSWorkspace.sessionDidBecomeActiveNotification
    ]
    private var waitingFor=Set<Notification.Name>()
    var suspended:Bool { !waitingFor.isEmpty }

    // Only the first pause and final corresponding resume change the overlay.
    mutating func changed(by name:Notification.Name) -> Bool {
        let wasSuspended=suspended
        if let resume=Self.resumeForPause[name] { waitingFor.insert(resume) }
        else { waitingFor.remove(name) }
        return wasSuspended != suspended
    }
}

struct MouseInput {
    // Counters catch presses shorter than one frame. No event tap or
    // keyboard monitoring. Polling does not post or redirect any events.
    static let types: [CGEventType] = [.leftMouseDown,.rightMouseDown,.otherMouseDown,.scrollWheel]
    static func counts() -> [UInt32] {
        types.map { CGEventSource.counterForEventType(.combinedSessionState,eventType:$0) }
    }
    private var last: [UInt32]
    init(counts: [UInt32] = MouseInput.counts()) { last = counts }
    // A mouse-down notification can race the regular tick. Only sample()
    // consumes the counters, so either path can win without a second strike.
    func hasPendingPress(counts now: [UInt32] = MouseInput.counts()) -> Bool {
        !now.prefix(3).elementsEqual(last.prefix(3))
    }
    mutating func sample() -> (Int,Int,Bool) {
        sample(counts: Self.counts(), buttons: NSEvent.pressedMouseButtons & 7)
    }
    mutating func sample(counts now: [UInt32], buttons down: Int) -> (Int,Int,Bool) {
        // A button edge can arrive a frame before or after its event count.
        // Only the count starts a strike. The button mask sustains a hold.
        var clicks=0
        for i in 0..<3 where now[i] != last[i] { clicks |= 1 << i }
        defer { last=now }
        return (down,clicks,now[3] != last[3])
    }

    static func outputVolume() -> Float? {
        var address=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultOutputDevice,
            mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var id=AudioDeviceID(0), size=UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,0,nil,&size,&id) == noErr else { return nil }
        address.mScope=kAudioDevicePropertyScopeOutput
        address.mSelector=kAudioDevicePropertyVolumeScalar
        var value:Float=0
        for channel:UInt32 in [0,1] {
            address.mElement=channel
            if AudioObjectHasProperty(id,&address) &&
                AudioObjectGetPropertyData(id,&address,0,nil,&size,&value) == noErr { return value }
        }
        return nil
    }
}

protocol CursorBackend {
    var visible:Bool? { get }
    func background(_ on:Bool) -> Bool
    func hide() -> Bool
    func show() -> Bool
}

private final class WindowServerCursor: CursorBackend {
    private let symbols=dlopen(nil, RTLD_LAZY)
    private typealias Query = @convention(c) () -> UInt32
    private lazy var visibility: Query? = {
        guard let address=dlsym(symbols,"CGCursorIsVisible") else { return nil }
        return unsafeBitCast(address,to:Query.self)
    }()
    var visible:Bool? { visibility.map { $0() != 0 } }
    func hide() -> Bool { CGDisplayHideCursor(CGMainDisplayID()) == .success }
    func show() -> Bool { CGDisplayShowCursor(CGMainDisplayID()) == .success }

    // Optional, non-public WindowServer feature, limited to this connection.
    // A system that lacks it can still use the companion mode.
    func background(_ on: Bool) -> Bool {
        typealias ID = @convention(c) () -> Int32
        typealias Setter = @convention(c) (Int32,Int32,CFString,CFBoolean) -> Int32
        guard let main=dlsym(symbols,"CGSMainConnectionID"),
              let change=dlsym(symbols,"CGSSetConnectionProperty") else { return false }
        let id=unsafeBitCast(main,to:ID.self)()
        guard id != 0 else {return false}
        return unsafeBitCast(change,to:Setter.self)(id,id,"SetsCursorInBackground" as CFString,
                                                   on ? kCFBooleanTrue : kCFBooleanFalse) == 0
    }
    deinit { if let symbols { dlclose(symbols) } }
}

final class SystemPointer {
    private let backend: CursorBackend
    // All visibility queries and count changes use this queue. Its timer
    // never calls AppKit or waits for the main thread.
    private let queue=DispatchQueue(label:"Catio.cursor",qos:.userInteractive)
    private var watch:DispatchSourceTimer?
    private var generation:UInt=0
    private var ownsCount=false
    private var pendingRelease=false
    private var retryAt=0.0
    private var confirmBy=0.0
    private var unconfirmed=0
    private var activationPending=false
    private var lastFallback = -Double.infinity
    private var cooldown=0.25
    var acquired:Bool { queue.sync { ownsCount } }
    var withdrawing:Bool { queue.sync { pendingRelease } }
    var blocked:Bool { queue.sync { retryAt > 0 } }
    var visible:Bool? { queue.sync { backend.visible } }
    func waiting(at now:Double) -> Bool { queue.sync { !ownsCount && now < retryAt } }

    init(backend:CursorBackend) { self.backend=backend }
    convenience init() { self.init(backend:WindowServerCursor()) }

    func foregroundChanged() { queue.sync { resetRetry(activation:true) } }

    private func resetRetry(activation:Bool) {
        retryAt=0
        confirmBy=0
        unconfirmed=0
        activationPending=activation
        lastFallback = -Double.infinity
        cooldown=0.25
    }

    // Only a confirmed hide authorizes presenting the replacement window.
    func update(at now:Double, activated:Bool=false) -> Bool {
        queue.sync {
            // Reuse our single count if a new frame wins the handoff race.
            if pendingRelease { stopWatch() }
            if activated { resetRetry(activation:true) }
            let ready=reconcile(at:now)
            if !ready { stopWatch() }
            return ready
        }
    }

    // Arm only after the panel is ordered in. A slow drawable, audio query
    // or AppKit tracking loop must not leave an override up for a whole frame.
    func watchReplacement(onLoss:@escaping () -> Void) -> Bool {
        queue.sync {
            guard watch == nil else { return true }
            guard ownsCount, reconcile(at:ProcessInfo.processInfo.systemUptime) else { return false }
            generation &+= 1
            let token=generation
            let timer=DispatchSource.makeTimerSource(queue:queue)
            timer.schedule(deadline:.now() + .milliseconds(4),repeating:.milliseconds(4),leeway:.milliseconds(1))
            timer.setEventHandler { [weak self] in
                guard let self, self.generation==token, self.ownsCount else { return }
                if self.backend.visible == false { return }
                // Check again before touching the count. A transient cursor
                // transition may already have settled between the two reads.
                guard !self.reconcile(at:ProcessInfo.processInfo.systemUptime) else { return }
                self.watch?.cancel()
                self.watch=nil
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.queue.sync(execute:{ self.generation==token }) else { return }
                    onLoss()
                }
            }
            watch=timer
            timer.resume()
            return true
        }
    }

    private func stopWatch() {
        generation &+= 1
        pendingRelease=false
        watch?.cancel()
        watch=nil
    }

    private func reconcile(at now:Double) -> Bool {
        if now < retryAt { return ownsCount && backend.visible == false }
        let renewing = ownsCount || activationPending || retryAt>0
        activationPending=false
        retryAt=0
        if ownsCount {
            if backend.visible == false { confirmBy=0; unconfirmed=0; return true }
            // A successful hide may take a few frames to become observable.
            if now < confirmBy { return false }
            // An app or text cursor can override the hide. Never stack a second
            // hide on top of ours, even if the matching show fails.
            guard releaseCount() else { retryAt=now+0.25; return false }
            // Retry a transient override on the next tick. Only back off
            // after several consecutive hides have never taken effect.
            if unconfirmed >= 6 { unconfirmed=0; retryAt=now+0.25; return false }
        }
        // A text editor may have hidden the pointer until the next movement.
        // Own one count independently of the initial visibility.
        guard backend.visible != nil, backend.background(true) else { retryAt=now+1; return false }
        guard backend.hide() else {
            _=backend.background(false)
            retryAt=now+1
            return false
        }
        ownsCount=true
        let hidden = backend.visible == false
        if !hidden && unconfirmed==0 {
            // Two distinct failed takeovers close together would alternate
            // between the system pointer and the cat. Stay on the arrow briefly.
            if now-lastFallback < 0.2 {
                _=releaseCount()
                retryAt=now+cooldown
                lastFallback=retryAt
                cooldown=min(2,cooldown*2)
                return false
            }
            lastFallback=now
            cooldown=0.25
        }
        unconfirmed = hidden ? 0 : unconfirmed+1
        // Give the initial hide time to settle. When switching apps the next
        // timer tick must be able to repair a lost hide immediately.
        confirmBy = hidden || renewing ? 0 : now+0.12
        return hidden
    }

    private func releaseCount() -> Bool {
        guard ownsCount else { return true }
        guard backend.show() else { return false }
        ownsCount=false
        _=backend.background(false)
        return true
    }
    // orderOut changes NSWindow.isVisible before the compositor drops the
    // old frame. Query only our panel, off both the UI and cursor queues.
    func restoreAfterWithdrawal(of window:CGWindowID?) {
        queue.sync {
            guard !pendingRelease else { return }
            stopWatch()
            resetRetry(activation:false)
            guard ownsCount, let window else { _=releaseCount(); return }
            pendingRelease=true
            let token=generation
            let deadline=DispatchTime.now() + .milliseconds(32)
            queue.asyncAfter(deadline:deadline) { [weak self] in
                self?.finishWithdrawal(token)
            }
            checkWithdrawal(window,token:token)
        }
    }

    private func checkWithdrawal(_ window:CGWindowID, token:UInt) {
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            guard let info=CGWindowListCopyWindowInfo(.optionIncludingWindow,window) as? [[String:Any]] else { return }
            let ordered=info.first?[kCGWindowIsOnscreen as String] as? Bool == true
            self?.queue.async { [weak self] in
                guard let self, self.pendingRelease, self.generation==token else { return }
                if !ordered { self.finishWithdrawal(token); return }
                self.queue.asyncAfter(deadline:.now() + .milliseconds(2)) { [weak self] in
                    guard let self, self.pendingRelease, self.generation==token else { return }
                    self.checkWithdrawal(window,token:token)
                }
            }
        }
    }

    private func finishWithdrawal(_ token:UInt) {
        guard pendingRelease, generation==token else { return }
        pendingRelease=false
        _=releaseCount()
    }

    func restore() {
        queue.sync {
            stopWatch()
            resetRetry(activation:false)
            _=releaseCount()
        }
    }
    deinit {
        // The last reference can be released by a timer tick on this queue.
        stopWatch()
        _=releaseCount()
    }
}
