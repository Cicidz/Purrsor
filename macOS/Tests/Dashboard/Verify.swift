// Build with all macOS sources, -D DASHBOARD_TEST, and this file instead of Tests/Verify.swift.
// Only the preview window is shown. No app delegate, pointer monitor or overlay is started.
import AppKit
import MetalKit

@main enum VerifyDashboard {
    @MainActor static func main() throws {
        if CommandLine.arguments.count == 4 && CommandLine.arguments[1] == "--read" {
            let saved = CursorSettings(defaults: UserDefaults(suiteName: CommandLine.arguments[2]))
            precondition(saved.style.rawValue == CommandLine.arguments[3])
            precondition(saved.companion && !saved.enabled && saved.scale == 0.84)
            precondition(!saved.soundEnabled && saved.soundVolume == 0.73)
            print("PASS persisted settings in a second process", saved.style.title)
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let suite = "Catio.PanelTest." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = CursorSettings(defaults: defaults)
        precondition(settings.style == .black && settings.enabled && !settings.companion && settings.scale == 0.62)
        precondition(settings.soundEnabled && settings.soundVolume == 0.5)
        for (input, expected) in [(-0.1, 0.05), (1.2, 1.0), (0.73, 0.73)] {
            defaults.set(input, forKey: "soundVolume")
            precondition(CursorSettings(defaults: defaults).soundVolume == expected)
        }
        defaults.set("unknown", forKey: "style")
        precondition(CursorSettings(defaults: defaults).style == .black)
        let owner = CursorDelegate(settings: settings)
        owner.configureMenu()
        let sound = owner.menu.item(withTitle: "音效")!
        let soundIndex = owner.menu.index(of: sound)
        var changed = 0, previews = 0
        settings.soundChanged = { changed += 1 }
        settings.soundPreview = { previews += 1 }
        owner.lastDraw = 123
        owner.previous = CGPoint(x: 18, y: 25)
        precondition(sound.state == .on)
        owner.menu.performActionForItem(at: soundIndex)
        precondition(!settings.soundEnabled && sound.state == .off && changed == 1)
        settings.volumeEditingChanged(false)
        precondition(previews == 0)
        settings.soundEnabled = true
        precondition(sound.state == .on && changed == 2)
        settings.volumeEditingChanged(true)
        settings.soundVolume = 0
        precondition(settings.soundVolume == 0.05)
        settings.soundVolume = 2
        precondition(settings.soundVolume == 1)
        settings.soundVolume = .nan
        precondition(settings.soundVolume == 0.5)
        settings.soundVolume = 0.73
        settings.soundVolume = 0.73
        precondition(previews == 0 && changed == 6)
        settings.volumeEditingChanged(false)
        precondition(previews == 1)
        settings.soundEnabled = false
        precondition(sound.state == .off && changed == 7 && settings.soundVolume == 0.73)
        precondition(owner.previous == CGPoint(x: 18, y: 25) && owner.lastDraw == 123)
        print("PASS sound default, clamping, two-way menu, one end-edit callback, no overlay reset")
        let roles = owner.menu.item(withTitle: "角色")!.submenu!
        precondition(roles.items.map(\.title) == CatioStyle.allCases.map(\.title))
        precondition(roles.item(withTitle: "跳跳") != nil)
        precondition(roles.item(withTitle: "熊熊") != nil)
        func checkSelection(_ style: CatioStyle) {
            precondition(settings.style == style)
            precondition(roles.items.filter { $0.state == .on }.map(\.title) == [style.title])
        }
        func pick(_ style: CatioStyle) {
            roles.performActionForItem(at: roles.indexOfItem(withTitle: style.title))
            checkSelection(style)
        }
        owner.mode()
        owner.toggle()
        owner.resize(owner.sizes[2])
        precondition(changed == 10 && previews == 1, "Non-audio preferences must also sync without preview")
        for role in CatioStyle.allCases {
            settings.style = role == .black ? .doubao : .black
            pick(role)
            precondition(CursorSettings(defaults: defaults).style == role)
            precondition(defaults.synchronize())
            let reader = Process()
            reader.executableURL = Bundle.main.executableURL!
            reader.arguments = ["--read", suite, role.rawValue]
            try reader.run()
            reader.waitUntilExit()
            precondition(reader.terminationStatus == 0)
        }
        let lastPoint = CGPoint(x: 12, y: 30)
        owner.previous = lastPoint
        settings.style = .black
        precondition(owner.previous == lastPoint)
        settings.scale = 0.62
        settings.companion = false
        owner.input = MouseInput(counts: Array(repeating: UInt32.max, count: 4))
        owner.state.start(.left)
        owner.wheelDelta = 25
        owner.lastVolume = -1
        settings.enabled = true
        let now = MouseInput.counts()
        let (_, clicks, scroll) = owner.input.sample(counts: now, buttons: 0)
        precondition(clicks == 0 && !scroll && owner.state.act == .idle)
        precondition(owner.wheelDelta == 0 && owner.lastVolume != -1)
        var next = now
        next[0] &+= 1
        precondition(owner.input.sample(counts: next, buttons: 0).1 == 1)
        print("PASS style swap preserves tracking, resume drops paused input and accepts the next click")
        precondition(roles.item(withTitle: "小黑")!.state == .on && roles.item(withTitle: "豆包")!.state == .off)
        precondition(owner.sizes[1].state == .on && owner.modeItem.state == .off)
        print("PASS defaults, invalid role, two-way menu bindings and reloading all settings")
        let renderer = try InkRenderer()
        let panel = DashboardWindow(settings: settings, renderer: renderer)
        let window = panel.window
        precondition(window.title == "Purrsor 控制面板")
        let stage = panel.stage
        precondition(stage.colorspace?.name == CGColorSpace.sRGB)
        precondition(stage.avatars.count == CatioStyle.allCases.count)
        for action in [Act.sit, .load] {
            for time in [0.0, 0.12, 1.2, action.duration] {
                precondition(PreviewStage.pose(action, time: time).rows[2].w == 1)
            }
        }
        try checkFraming(renderer)
        for act in Act.allCases {
            for index in 0..<60 {
                let pose = PreviewStage.pose(act, time: act.duration*Double(index)/60)
                for style in CatioStyle.allCases {
                    for row in pose.styled(style).rows {
                        for channel in 0..<4 { precondition(row[channel].isFinite) }
                    }
                }
            }
        }
        func run(_ duration: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: duration)) }
        func snapshot(_ name: String) throws {
            let id = CGWindowID(window.windowNumber)
            guard let image = CGWindowListCreateImage(.null, .optionIncludingWindow, id, [.boundsIgnoreFraming, .bestResolution])
            else { throw InkRenderer.Failure.unavailable }
            let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
            let directory = ProcessInfo.processInfo.environment["CATIO_PANEL_OUTPUT"] ?? "Local/Temp/Dashboard"
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
            try data.write(to: url)
            print(name, image.width, image.height, "frames", stage.frames, stage.action,
                  "sound", settings.soundEnabled, settings.soundVolume)
        }
        window.appearance = NSAppearance(named: .aqua)
        settings.soundEnabled = true
        settings.soundVolume = 0.5
        panel.show()
        panel.show()
        run(0.6)
        precondition(stage.frames > 1 && stage.window === window && window.isVisible)
        precondition(app.windows.filter { $0.title == window.title }.count == 1)
        try snapshot("Light")
        settings.soundVolume = 0.73
        owner.menu.performActionForItem(at: soundIndex)
        precondition(!settings.soundEnabled && settings.soundVolume == 0.73)
        pick(.doubao)
        settings.enabled = false
        settings.companion = true
        settings.scale = 0.84
        settings.preview = .walk
        window.appearance = NSAppearance(named: .darkAqua)
        let baseline = defaults.persistentDomain(forName: suite)! as NSDictionary
        let pausedFrames = stage.frames
        run(0.6)
        precondition(stage.frames > pausedFrames && stage.style == .doubao && stage.action == .walk)
        try snapshot("Dark")
        owner.menu.performActionForItem(at: soundIndex)
        precondition(settings.soundEnabled && settings.soundVolume == 0.73)
        pick(.xiongxiong)
        settings.preview = .sit
        run(0.6)
        precondition(stage.style == .xiongxiong && stage.action == .sit)
        try snapshot("XiongxiongDark")
        window.appearance = NSAppearance(named: .aqua)
        run(0.25)
        try snapshot("Xiongxiong")
        window.appearance = NSAppearance(named: .darkAqua)
        settings.preview = .walk
        settings.soundEnabled = false
        settings.style = .tiaotiao
        checkSelection(.tiaotiao)
        run(0.4)
        precondition(stage.style == .tiaotiao && !settings.enabled)
        try snapshot("TiaotiaoDark")
        window.close()
        let stopped = stage.frames
        run(0.1)
        precondition(stage.frames == stopped && !window.isVisible)
        pick(.black)
        pick(.tiaotiao)
        panel.show()
        run(0.3)
        precondition(stage.style == .tiaotiao && stage.frames > stopped && window.isVisible)
        precondition(!settings.soundEnabled && settings.soundVolume == 0.73 && previews == 1)
        settings.preview = .sit
        window.appearance = NSAppearance(named: .aqua)
        run(0.65)
        try snapshot("Tiaotiao")
        pick(.doubao)
        run(0.3)
        precondition(stage.style == .doubao)
        try snapshot("Doubao")
        settings.preview = .meow
        run(0.5)
        try snapshot("Meow")
        window.close()
        precondition(!owner.pointer.acquired && owner.timer == nil && owner.overlay == nil)
        precondition(defaults.persistentDomain(forName: suite)! as NSDictionary == baseline)
        // Menu tags alone cannot detect a shader that silently renders the default cat.
        let portraits = stage.avatars.values.compactMap { $0.dataProvider?.data as Data? }
        precondition(Set(portraits).count == CatioStyle.allCases.count, "Duplicate or missing role portrait")
        // Check the white bib below the chin, inside the avatar's circular crop.
        let bear = stage.avatars[.xiongxiong]!
        let bearPixels = bear.dataProvider!.data! as Data
        var bibPixels = 0
        for y in 70..<84 {
            for x in 29..<48 {
                let i = y*bear.bytesPerRow + x*4
                if min(bearPixels[i], bearPixels[i+1], bearPixels[i+2]) > 200 { bibPixels += 1 }
            }
        }
        precondition(bibPixels > 40, "Missing white bib in 熊熊 portrait")
        print("PASS 熊熊 white bib, light pixels below chin", bibPixels)
        // A new silhouette can still fall back to black. Sample the central face,
        // avoiding the white outline around the ears, before accepting the silver coat.
        let silver = stage.avatars[.tiaotiao]!
        let pixels = silver.dataProvider!.data! as Data
        let center = silver.width/2
        var lightPixels = 0
        for y in (center-12)..<(center+12) {
            for x in (center-12)..<(center+12) {
                let i = y*silver.bytesPerRow + x*4
                if min(pixels[i], pixels[i+1], pixels[i+2]) > 128 { lightPixels += 1 }
            }
        }
        precondition(lightPixels > 24*24/2, "Missing silver coat in 跳跳 portrait")
        print("PASS 跳跳 silver portrait, light central pixels", lightPixels, "of 576")
        print("PASS distinct Metal portraits for", CatioStyle.allCases.map(\.title))
        print("PASS", Act.allCases.count, "actions, avatars, paused preview, close, reopen, no desktop renderer")
    }

    // Render with extra space above and below the stage so cropped marks cannot go unnoticed.
    @MainActor static func checkFraming(_ renderer: InkRenderer) throws {
        let width = 260, height = 240, top = 166
        let spec = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width,
                                                            height: height, mipmapped: false)
        spec.storageMode = .shared
        spec.usage = .renderTarget
        let texture = renderer.device.makeTexture(descriptor: spec)!
        var bytes = [UInt8](repeating: 0, count: 4*width*height)
        for action in Act.allCases {
            var low = height, high = 0
            for style in CatioStyle.allCases {
                for i in 0..<36 {
                    let frame = PreviewStage.pose(action, time: Double(i)*action.duration/36).styled(style)
                    let command = try renderer.encode(frame, target: texture, size: [Float(width), Float(height)],
                                                      origin: [Float(width)/2, Float(top)])
                    command.commit()
                    command.waitUntilCompleted()
                    precondition(command.error == nil)
                    texture.getBytes(&bytes, bytesPerRow: width*4, from: MTLRegionMake2D(0,0,width,height), mipmapLevel: 0)
                    var first = 3, last = bytes.count-1
                    while first < bytes.count && bytes[first] <= 45 { first += 4 }
                    while last >= 0 && bytes[last] <= 45 { last -= 4 }
                    precondition(first < last, "Empty Metal preview")
                    low = min(low, first/(width*4))
                    high = max(high, last/(width*4))
                }
            }
            let origin = Int(PreviewStage.baseline(action))
            let margins = (origin + low - top, Int(PreviewStage.height) - origin - (high-top) - 1)
            print(action.rawValue, "top, bottom margins", margins)
            precondition(margins.0 > 0 && margins.1 > 0, "Clipped Metal preview")
        }
    }
}
