import AppKit

final class CursorDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let pointer: SystemPointer
    var overlay: Overlay!
    var state = PointerState()
    var input = MouseInput()
    var timer: Timer?
    var previous: CGPoint?
    var last: Double = 0
    var clock = 0.0
    var lastVolume = MouseInput.outputVolume()
    var volumeTime = 0.0
    var inMenu = false
    let settings: CursorSettings
    private let audio: CatioAudio
    private var pendingPreviewSofter: Bool?
    private var dashboard: DashboardWindow?
    private var enabled: Bool { settings.enabled }
    private var suspension=WorkspaceSuspension()
    private var suspended:Bool { suspension.suspended }
    private var companion: Bool { settings.companion }
    private var scale: CGFloat { settings.scale }
    let menu = NSMenu()
    lazy var status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
    private var roles: [NSMenuItem] = []
    var switchItem: NSMenuItem!
    var loadItem: NSMenuItem!
    var modeItem: NSMenuItem!
    private var soundItem: NSMenuItem!
    var label: NSMenuItem!
    var sizes:[NSMenuItem] = []
    var pending: Act?
    var activeScreen: NSScreen?
    var lastDraw = 0.0
    var drawCount = 0
    var wheelMonitor: Any?
    private var pressMonitors: [Any] = []
    var wheelDelta = 0.0

    init(settings: CursorSettings, pointer: SystemPointer = SystemPointer(), audio: CatioAudio = .desktop()) {
        self.audio = audio
        self.settings = settings
        self.pointer = pointer
        super.init()
        var wasOn = settings.soundEnabled
        var previewBaseline = settings.soundVolume
        audio.configure(enabled: wasOn && enabled, volume: settings.soundVolume)
        settings.soundChanged = { [weak self] in
            guard let self else { return }
            let on = self.settings.soundEnabled
            self.audio.configure(enabled: on && self.enabled, volume: self.settings.soundVolume)
            if !on || !self.enabled {
                self.pendingPreviewSofter = nil
                previewBaseline = self.settings.soundVolume
            }
            if on && !wasOn { self.previewSound() }
            wasOn = on
        }
        settings.soundPreview = { [weak self] in
            guard let self else { return }
            let value = self.settings.soundVolume
            self.previewSound(softer: value < previewBaseline)
            previewBaseline = value
        }
    }

    private func previewSound(softer: Bool = false) {
        guard enabled, settings.soundEnabled, !suspended else { return }
        if inMenu { pendingPreviewSofter = softer; return }
        audio.previewVolume(now: ProcessInfo.processInfo.systemUptime, softer: softer, style: settings.style)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do { overlay=try Overlay(renderer:InkRenderer()) }
        catch {
            let alert = NSAlert(error:error)
            alert.runModal(); NSApp.terminate(nil); return
        }
        status.button?.image=NSImage(systemSymbolName:"pawprint.fill",accessibilityDescription:"Purrsor")
        if status.button?.image == nil { status.button?.title="Purrsor" }
        status.menu=menu
        configureMenu()
        startMonitoring()
        if CommandLine.arguments.contains("--check") { check(); return }
        if let appIcon=NSImage(named:"CatStatus") {
            appIcon.size=NSSize(width:26,height:26)
            status.button?.image=appIcon
        }
        if CommandLine.arguments.contains("--dashboard") { openDashboard() }
    }

    func configureMenu() {
        menu.delegate=self
        settings.didChange = { [weak self] key in
            guard let self else { return }
            if key == .language { self.buildMenu(); return }
            if key == .enabled && self.enabled { self.resetInput() }
            self.refreshMenu()
            self.settings.soundChanged?()
            if key == .soundEnabled || key == .soundVolume { return }
            if key == .style { self.lastDraw=0 }
            else { self.rebuild() }
        }
        buildMenu()
    }

    private func buildMenu() {
        let language = settings.language
        if overlay != nil {
            status.button?.toolTip = language.text("Purrsor · Click for cursor settings", "Purrsor · 点击打开光标设置")
        }
        menu.removeAllItems()
        roles.removeAll()
        sizes.removeAll()
        func item(_ title:String,_ action:Selector?,_ target:NSMenu) -> NSMenuItem {
            let i=NSMenuItem(title:title,action:action,keyEquivalent:"")
            i.target=self; target.addItem(i); return i
        }
        label=item("Purrsor",nil,menu)
        item(language.text("Open Dashboard…", "打开控制面板…"),#selector(openDashboard),menu).keyEquivalent=","
        let roleMenu=NSMenu()
        item(language.text("Cat", "角色"),nil,menu).submenu=roleMenu
        for style in CatioStyle.allCases {
            let row=item(language.name(style),#selector(selectRole(_:)),roleMenu)
            row.representedObject=style
            roles.append(row)
        }
        menu.addItem(.separator())
        switchItem=item("",#selector(toggle),menu)
        modeItem=item(language.keepArrow,#selector(mode),menu)
        soundItem=item(language.sound,#selector(toggleSound),menu)
        let sizeMenu=NSMenu()
        item(language.text("Cat Size", "角色大小"),nil,menu).submenu=sizeMenu
        for (n,title) in settings.localizedSizes {
            let row=item(title,#selector(resize(_:)),sizeMenu)
            row.tag=n; sizes.append(row)
        }
        loadItem=item(language.loading,#selector(toggleLoad),menu)
        loadItem.keyEquivalent="l"
        loadItem.keyEquivalentModifierMask=[]
        let demo=NSMenu()
        item(language.text("Preview Actions", "动作预览"),nil,menu).submenu=demo
        for (i,act) in Act.allCases.enumerated() {
            item(language.action(act),#selector(preview(_:)),demo).tag=i
        }
        menu.addItem(.separator())
        item(language.text("Quit and Restore Cursor", "退出并恢复系统光标"),#selector(quit),menu).keyEquivalent="q"
        refreshMenu()
    }

    private func startMonitoring() {
        let center=NSWorkspace.shared.notificationCenter
        center.addObserver(self,selector:#selector(foregroundChanged),name:NSWorkspace.didActivateApplicationNotification,object:nil)
        for (pause,resume) in WorkspaceSuspension.resumeForPause {
            for name in [pause,resume] {
                center.addObserver(self,selector:#selector(workspaceChanged(_:)),name:name,object:nil)
            }
        }
        NotificationCenter.default.addObserver(self,selector:#selector(rebuild),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        wheelMonitor=NSEvent.addGlobalMonitorForEvents(matching:.scrollWheel) { [weak self] event in
            let x=event.scrollingDeltaX, y=event.scrollingDeltaY
            let amount=abs(x)>abs(y) ? x : y
            self?.wheelDelta -= amount*(event.hasPreciseScrollingDeltas ? 1 : 12)
        }
        let presses: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global=NSEvent.addGlobalMonitorForEvents(matching:presses, handler:{ [weak self] _ in
            self?.requestPressFrame()
        }) { pressMonitors.append(global) }
        if let local=NSEvent.addLocalMonitorForEvents(matching:presses, handler:{ [weak self] event in
            self?.requestPressFrame()
            return event
        }) { pressMonitors.append(local) }
        let tick=Timer(timeInterval:1/60,repeats:true) { [weak self] _ in
            autoreleasepool { self?.draw() }
        }
        tick.tolerance=0.002
        RunLoop.main.add(tick,forMode:.common)
        timer=tick
    }

    private func requestPressFrame() {
        // Finish dispatching the original click before touching AppKit. A
        // delayed notification or a click in the paused session does nothing.
        DispatchQueue.main.async { [weak self] in
            guard let self, let timer=self.timer, timer.isValid,
                  self.enabled, !self.suspended, !self.inMenu, self.input.hasPendingPress() else { return }
            // Give the lift a full frame even when a tick was about to fire.
            timer.fireDate=Date(timeIntervalSinceNow:1/60)
            self.draw()
        }
    }

    @objc private func openDashboard() {
        if dashboard == nil { dashboard=DashboardWindow(settings:settings, renderer:overlay.renderer) }
        dashboard?.show()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openDashboard()
        return false
    }

    @objc private func selectRole(_ item:NSMenuItem) {
        if let style=item.representedObject as? CatioStyle { settings.style=style }
    }

    @objc private func toggleSound() { settings.soundEnabled.toggle() }

    private func refreshMenu() {
        let language = settings.language
        let name = language.name(settings.style)
        if !enabled { label.title=language.text("Purrsor · Paused", "Purrsor · 已暂停") }
        else if companion { label.title=language.text("Purrsor · \(name) follows the cursor", "Purrsor · \(name)跟随系统箭头") }
        else if pointer.blocked { label.title=language.text("Purrsor · Using system cursor, retrying…", "Purrsor · 暂用系统指针，正在重试") }
        else { label.title=language.text("Purrsor · \(name)", "Purrsor · \(name)指针") }
        switchItem.title=enabled ? language.text("Pause and Restore Cursor", "暂停并恢复系统光标") : language.enableCat
        loadItem.title=state.loading ? language.text("Stop Loading", "停止加载") : language.loading
        modeItem.state=companion ? .on : .off
        soundItem.state=settings.soundEnabled ? .on : .off
        for row in roles { row.state=(row.representedObject as? CatioStyle) == settings.style ? .on : .off }
        for row in sizes {row.state=Int((scale*100).rounded()) == row.tag ? .on : .off}
    }
    func menuWillOpen(_ menu:NSMenu) {
        inMenu=true
        hide()
        refreshMenu()
    }
    func menuDidClose(_ menu:NSMenu) {
        inMenu=false; wheelDelta=0; input=MouseInput(); previous=nil; lastDraw=0
        lastVolume=MouseInput.outputVolume()
        if let softer=pendingPreviewSofter { pendingPreviewSofter=nil; previewSound(softer:softer) }
    }
    func hide() {
        audio.stop()
        wheelDelta=0
        let window=overlay?.panel.isVisible == true ? CGWindowID(exactly:overlay.panel.windowNumber) : nil
        overlay?.withdraw()
        pointer.restoreAfterWithdrawal(of:window)
        previous=nil
    }
    func applicationWillResignActive(_ notification:Notification) {
        audio.stop()
        // AppKit can unhide the cursor during the handoff, before the next
        // app's activation notification. Withdraw first, then reacquire on tick.
        guard !companion, overlay?.panel.isVisible == true else { return }
        hide()
        pointer.foregroundChanged()
    }
    @objc func foregroundChanged() {
        audio.stop()
        guard enabled, !suspended, !inMenu, !companion else { return }
        guard overlay?.panel.isVisible == true else { pointer.foregroundChanged(); return }
        checkReplacement(at:ProcessInfo.processInfo.systemUptime,activated:true)
    }
    // Never leave a stale cat on screen on an idle tick or an app switch.
    @discardableResult
    private func checkReplacement(at now:Double, activated:Bool=false) -> Bool {
        if pointer.update(at:now,activated:activated) { return true }
        audio.stop()
        overlay.withdraw()
        return false
    }
    private func watchReplacement() {
        guard enabled, !companion, !suspended, !inMenu, overlay.panel.isVisible else { return }
        let ready=pointer.watchReplacement { [weak self] in
            // Recheck on the main thread: a delayed hide may now be effective.
            self?.watchReplacement()
        }
        if !ready { audio.stop(); overlay.withdraw() }
    }
    @objc func workspaceChanged(_ note:Notification) {
        guard suspension.changed(by:note.name) else { return }
        if suspended { pendingPreviewSofter=nil; hide(); return }
        resetInput()
        rebuild()
    }
    private func resetInput() {
        // Discard clicks, scroll and volume changes from the inactive session.
        input=MouseInput()
        state.cancelDrag()
        if state.act.isTap || state.act == .yarn { state.start(.idle) }
        lastVolume=MouseInput.outputVolume()
        last=ProcessInfo.processInfo.systemUptime
    }
    @objc func rebuild(){ hide(); activeScreen=nil; lastDraw=0 }
    @objc func toggleLoad(){ settings.enabled=true; state.toggleLoad() }
    @objc func toggle(){ settings.enabled.toggle() }
    @objc func quit(){ hide(); NSApp.terminate(nil) }
    @objc func resize(_ item:NSMenuItem){
        settings.scale=Double(item.tag)/100
    }
    @objc func mode(){ settings.companion.toggle() }
    @objc func preview(_ item:NSMenuItem){ settings.enabled=true; pending=Act.allCases[item.tag] }
    func applicationWillTerminate(_ note:Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        timer?.invalidate()
        for monitor in pressMonitors { NSEvent.removeMonitor(monitor) }
        pressMonitors.removeAll()
        if let wheelMonitor { NSEvent.removeMonitor(wheelMonitor) }
        hide()
        pointer.restore() // Termination cannot wait for another run loop pass.
    }

    func draw() {
        // Retry a failed show even while the overlay is paused or in companion mode.
        if pointer.acquired && (!enabled || suspended || inMenu || companion) {
            if pointer.withdrawing { return }
            pointer.restore()
        }
        guard enabled && !suspended && !inMenu else {return}
        let now=ProcessInfo.processInfo.systemUptime
        // Reconcile an external override before input sampling or Metal work.
        // Poll an unconfirmed count without feeding a withdrawn Metal layer.
        // Let an old handoff finish during rendering. Only a ready frame may
        // cancel that release and reuse the count in ensurePointerHidden.
        if !companion && !pointer.withdrawing && (pointer.acquired || overlay.panel.isVisible)
            && !checkReplacement(at:now) { return }
        let dt=min(0.08,max(0.001,now-last)); last=now; clock+=dt
        let here=NSEvent.mouseLocation
        if activeScreen?.frame.contains(here) != true {
            activeScreen=NSScreen.screens.first { $0.frame.contains(here) } ?? NSScreen.main
        }
        guard let screen=activeScreen else { hide(); return }
        let old=previous ?? here
        let delta=CGPoint(x:here.x-old.x,y:old.y-here.y)
        previous=here
        let (down,clicks,scroll)=input.sample()
        var volume=false, softer=false
        if clicks == 0 && now-volumeTime>0.25 {
            let value=MouseInput.outputVolume()
            if let value, let lastVolume {
                volume=abs(value-lastVolume)>0.005
                softer=volume && value<lastVolume
            }
            lastVolume=value;volumeTime=now
        }
        let previewing = pending != nil
        if let pending {
            state.start(pending,preview:true)
            self.pending=nil
        }
        // Available body positions relative to the stationary cursor in pose units.
        let room=screen.frame.insetBy(dx:62*scale,dy:0)
        state.restRoom=CGRect(x:(room.minX-here.x)/scale,y:(room.minY-here.y)/scale+32,
                              width:room.width/scale,height:room.height/scale-142)
        state.update(delta:delta,dt:dt,buttons:down,clicks:clicks,scroll:scroll || wheelDelta != 0,volume:volume,wheelDelta:wheelDelta,scale:scale)
        wheelDelta=0
        let rest = [.idle,.sleep,.sit].contains(state.act)
        if !companion && pointer.waiting(at:now) { audio.stop(); return }
        audio.frame(state, now: now, preview: previewing, softer: softer, style: settings.style)
        if rest && state.cat.turn == nil && old==here && now-lastDraw < 1/24 && state.age>0.5 && previous != nil && overlay.panel.isVisible {
            return
        }
        lastDraw=now
        if overlay.draw(&state,at:here,on:screen,scale:scale,time:clock,style:settings.style,companion:companion,ensurePointerHidden:{
            pointer.update(at:ProcessInfo.processInfo.systemUptime)
        }) {
            drawCount+=1
            watchReplacement()
        } else {
            hide()
        }
    }

    // Self-test uses the real overlay and the live visibility count.
    // It neither warps the pointer nor synthesizes any input.
    func check() {
        settings.companion=false
        let before=pointer.visible
        DispatchQueue.main.asyncAfter(deadline:.now()+1.0) {
            let hidden=self.pointer.visible == false && self.pointer.acquired
            let owns=self.pointer.acquired
            let ready=self.overlay.panel.isVisible && self.overlay.panel.ignoresMouseEvents
                && self.overlay.surface.superlayer != nil
            let marker=self.overlay.hasVisibleMarker
            self.settings.enabled=false
            DispatchQueue.main.asyncAfter(deadline:.now()+0.25) {
                print("Initial",before as Any,"Frames",self.drawCount,"Panel",ready,"Marker",marker,"OwnsHideCount",owns,"Hidden",hidden,
                      "Released",!self.pointer.acquired,"VisibleAfter",self.pointer.visible as Any,"Restored",self.pointer.visible == before,"Foreground",NSApp.isActive)
                NSApp.terminate(nil)
            }
        }
    }
}

#if !DASHBOARD_TEST
@main enum CatioApp {
    static func main() {
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        let settings=CursorSettings(defaults:CommandLine.arguments.contains("--check") ? nil : .standard)
        let controller=CursorDelegate(settings:settings)
        app.delegate=controller
        withExtendedLifetime(controller) { app.run() }
    }
}
#endif
