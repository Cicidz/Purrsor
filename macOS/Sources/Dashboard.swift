import SwiftUI
import MetalKit
import Combine

extension CatioStyle {
    // Leave room below 熊熊's chin for the white bib.
    var portraitSize: Float { self == .xiongxiong ? 98 : 88 }
}

// Both the menu and the panel edit this instance. The animation clocks never publish.
final class CursorSettings: ObservableObject {
    static let sizes = [(42, "Small", "小巧"), (62, "Medium", "标准"), (84, "Large", "大号"), (106, "XL", "特大")]
    var localizedSizes: [(Int, String)] {
        Self.sizes.map { ($0.0, language.text($0.1, $0.2)) }
    }
    private let defaults: UserDefaults?
    enum Key: String { case style, size, companion, enabled, soundEnabled, soundVolume, language }
    var didChange: ((Key) -> Void)?
    var soundChanged: (() -> Void)?
    var soundPreview: (() -> Void)?
    static let soundRange = 0.05...1.0
    @Published var preview = Act.idle   // Window only, independent of the desktop pointer.

    @Published var language: AppLanguage {
        didSet { if language != oldValue { save(language.rawValue, for: .language) } }
    }
    @Published var style: CatioStyle {
        didSet { if style != oldValue { save(style.rawValue, for: .style) } }
    }
    @Published var scale: CGFloat {
        didSet { if scale != oldValue { save(Double(scale), for: .size) } }
    }
    @Published var companion: Bool {
        didSet { if companion != oldValue { save(companion, for: .companion) } }
    }
    @Published var enabled: Bool {
        didSet { if enabled != oldValue { save(enabled, for: .enabled) } }
    }
    @Published var soundEnabled: Bool {
        didSet { if soundEnabled != oldValue { save(soundEnabled, for: .soundEnabled) } }
    }
    @Published private var volume: Double
    var soundVolume: Double {
        get { volume }
        set {
            let value = Self.clampVolume(newValue)
            guard volume != value else { return }
            volume = value
            save(value, for: .soundVolume)
        }
    }

    private static func clampVolume(_ value: Double) -> Double {
        value.isFinite ? min(soundRange.upperBound, max(soundRange.lowerBound, value)) : 0.5
    }

    func volumeEditingChanged(_ editing: Bool) {
        if !editing && soundEnabled { soundPreview?() }
    }

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        language = AppLanguage(rawValue: defaults?.string(forKey: Key.language.rawValue) ?? "") ?? .english
        style = CatioStyle(rawValue: defaults?.string(forKey: Key.style.rawValue) ?? "") ?? .black
        let saved = defaults?.double(forKey: Key.size.rawValue) ?? 0
        scale = saved > 0 ? min(1.2, max(0.4, saved)) : 0.62
        companion = defaults?.bool(forKey: Key.companion.rawValue) ?? false
        enabled = defaults?.object(forKey: Key.enabled.rawValue) as? Bool ?? true
        soundEnabled = defaults?.object(forKey: Key.soundEnabled.rawValue) as? Bool ?? true
        volume = Self.clampVolume(defaults?.object(forKey: Key.soundVolume.rawValue) as? Double ?? 0.5)
    }

    private func save(_ value: Any, for key: Key) {
        defaults?.set(value, forKey: key.rawValue)
        didChange?(key)
    }
}

final class DashboardWindow: NSObject, NSWindowDelegate {
    let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
    let stage: PreviewStage

    private var titleSubscription: AnyCancellable?

    @MainActor init(settings: CursorSettings, renderer: InkRenderer, updates: Updates, about: AboutWindow) {
        stage = PreviewStage(renderer: renderer)
        super.init()
        titleSubscription = settings.$language.sink { [weak self] language in
            self?.window.title = language.dashboardTitle
        }
        window.isReleasedWhenClosed = false
        window.delegate = self
        let panel = Dashboard(settings: settings, stage: stage, updates: updates, about: about)
        window.contentViewController = NSHostingController(rootView: panel)
        window.center()
    }

    func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        stage.play()
    }

    func windowWillClose(_ notification: Notification) { stage.stop() }
    func windowDidMiniaturize(_ notification: Notification) { stage.stop() }
    func windowDidDeminiaturize(_ notification: Notification) { stage.play() }
}

enum ProjectLinks {
    static let about = URL(string: "https://github.com/Cicidz/Purrsor")!
    static let original = URL(string: "https://cat-cursor-xi.vercel.app/#play")!
    #if DASHBOARD_TEST
    private static let info = NSDictionary(contentsOfFile: "macOS/Info.plist") as? [String: Any]
    static let icon = NSImage(contentsOfFile: "docs/Cat.png") ?? NSImage(size: NSSize(width: 88, height: 88))
    #else
    private static let info = Bundle.main.infoDictionary
    static let icon = NSImage(named: "CatStatus") ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
    #endif
    static let version = (info?["CFBundleShortVersionString"] as? String).map { "Purrsor \($0)" } ?? "Purrsor"
    static let build = info?["CFBundleVersion"] as? String ?? ""
    static let copyright = info?["NSHumanReadableCopyright"] as? String ?? ""
}

@MainActor final class AboutWindow {
    let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable],
                          backing: .buffered, defer: false)
    private var titleSubscription: AnyCancellable?

    init(settings: CursorSettings) {
        window.isReleasedWhenClosed = false
        titleSubscription = settings.$language.sink { [weak self] language in
            self?.window.title = language.aboutTitle
        }
        window.contentViewController = NSHostingController(rootView: AboutView(settings: settings))
        window.center()
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

private struct AboutView: View {
    @ObservedObject var settings: CursorSettings

    var body: some View {
        let language = settings.language
        VStack(spacing: 8) {
            Image(nsImage: ProjectLinks.icon)
                .resizable().scaledToFit().frame(width: 88, height: 88)
                .accessibilityHidden(true)
            Text(ProjectLinks.version).font(.title.bold())
            Text(language.text("Build \(ProjectLinks.build)", "构建号 \(ProjectLinks.build)"))
                .foregroundStyle(.secondary)
            Link(language.text("View on GitHub", "在 GitHub 查看项目"), destination: ProjectLinks.about)
                .padding(.vertical, 5)
            Divider()
            Link(language.text("Inspired by Bitan’s Cat cursor", "创意来自 Bitan 的 Cat cursor"),
                 destination: ProjectLinks.original)
                .padding(.top, 6)
            Text(ProjectLinks.copyright)
            Text(language.text("Source code licensed under GPL-3.0-only", "源码许可 GPL-3.0-only"))
                .font(.caption).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(width: 300).padding(24).fixedSize()
    }
}

private struct Dashboard: View {
    @ObservedObject var settings: CursorSettings
    private var language: AppLanguage { settings.language }
    let stage: PreviewStage
    @ObservedObject var updates: Updates
    let about: AboutWindow
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 14) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(CatioStyle.allCases, id: \.self) { style in
                            roleButton(style).id(style)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .onAppear { reader.scrollTo(settings.style) }
                .onChange(of: settings.style) { _, style in reader.scrollTo(style) }
            }
            .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 0) {
                StageView(stage: stage, style: settings.style, action: settings.preview)
                    .frame(height: 188)
                    .accessibilityHidden(true)
                    .background {
                        let dark = scheme == .dark
                        LinearGradient(colors: dark
                            ? [Color(red: 0.16, green: 0.21, blue: 0.33), Color(red: 0.36, green: 0.35, blue: 0.46)]
                            : [Color(red: 0.83, green: 0.9, blue: 0.99), Color(red: 1, green: 0.94, blue: 0.84)],
                            startPoint: .top, endPoint: .bottom)
                        Image(systemName: dark ? "moon.stars.fill" : "sun.max.fill")
                            .font(.system(size: 27)).foregroundStyle(.white.opacity(0.85))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                            .padding(20)
                    }
                HStack {
                    Label(language.preview, systemImage: "play.circle")
                    Spacer()
                    Picker(language.text("Preview Action", "预览动作"), selection: $settings.preview) {
                        ForEach(Act.allCases, id: \.self) { act in Text(language.action(act)).tag(act) }
                    }
                    .labelsHidden().frame(width: 158)
                }
                .padding(.horizontal, 16).frame(height: 46)
            }
            .groupSurface()

            VStack(spacing: 0) {
                HStack {
                    Label(language.text("Cursor Size", "指针大小"), systemImage: "arrow.up.left.and.arrow.down.right")
                    Spacer()
                    Picker(language.text("Cursor Size", "指针大小"), selection: $settings.scale) {
                        ForEach(settings.localizedSizes, id: \.0) { percent, title in
                            Text(title).tag(CGFloat(percent) / 100)
                        }
                        if !CursorSettings.sizes.contains(where: { CGFloat($0.0)/100 == settings.scale }) {
                            Text(Double(settings.scale).formatted(.percent)).tag(settings.scale)
                        }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 234)
                }.frame(height: 48)
                Divider()
                HStack {
                    Label(language.keepArrow, systemImage: "cursorarrow")
                    Spacer()
                    Toggle(language.keepArrow, isOn: $settings.companion).labelsHidden()
                }.frame(height: 46)
                Divider()
                HStack {
                    Label(language.enableCat, systemImage: "pawprint")
                    Spacer()
                    Toggle(language.enableCat, isOn: $settings.enabled).labelsHidden()
                }.frame(height: 46)
                Divider()
                HStack(spacing: 12) {
                    Label(language.sound, systemImage: settings.soundEnabled ? "speaker.wave.2" : "speaker.slash")
                    Spacer()
                    HStack(spacing: 8) {
                        Slider(value: $settings.soundVolume, in: CursorSettings.soundRange) {
                            Text(language.text("Volume", "音效音量"))
                        } onEditingChanged: { settings.volumeEditingChanged($0) }
                        .labelsHidden()
                        .accessibilityValue(settings.soundVolume.formatted(.percent.precision(.fractionLength(0))))
                        Text(settings.soundVolume, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 42, alignment: .trailing)
                    }
                    .frame(width: 234)
                    .disabled(!settings.soundEnabled)
                    .opacity(settings.soundEnabled ? 1 : 0.45)
                    Toggle(language.sound, isOn: $settings.soundEnabled).labelsHidden()
                }.frame(height: 46)
                Divider()
                HStack {
                    Label(language.languageLabel, systemImage: "globe")
                    Spacer()
                    Picker(language.languageLabel, selection: $settings.language) {
                        ForEach(AppLanguage.allCases, id: \.self) { option in
                            Text(option.nativeName).tag(option)
                        }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 234)
                    .accessibilityIdentifier("interfaceLanguage")
                }.frame(height: 46)
            }
            .toggleStyle(.switch)
            .padding(.horizontal, 16)
            .groupSurface()

            HStack(spacing: 16) {
                Text(ProjectLinks.version).foregroundStyle(.secondary).textSelection(.enabled)
                Spacer()
                Button(language.text("About", "关于")) { about.show() }
                    .buttonStyle(.link)
                    .help(language.aboutTitle)
                    .accessibilityIdentifier("projectAbout")
                Toggle(language.text("Auto-check", "自动检查"),
                       isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic))
                    .toggleStyle(.checkbox)
                    .help(language.text("Check for updates daily. You choose when to install.", "每天自动检查更新，由你决定何时安装。"))
                    .accessibilityIdentifier("automaticChecks")
                Button(language.checkUpdates) { updates.check() }
                    .controlSize(.small)
                    .disabled(!updates.canCheck)
                    .accessibilityIdentifier("projectUpdates")
            }
            .font(.callout)
            .padding(.horizontal, 4)
        }
        .frame(width: 448)
        .environment(\.locale, Locale(identifier: language.rawValue))
        .labelStyle(SettingLabel())
        .padding(20)
        .fixedSize()
    }

    private func roleButton(_ style: CatioStyle) -> some View {
        let selected = settings.style == style
        let gold = Color(red: 0.94, green: 0.70, blue: 0.19)
        let vertical = language == .english
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 5))
        return Button {
            settings.style = style
        } label: {
            layout {
                if let avatar = stage.avatars[style] {
                    Image(decorative: avatar, scale: 2)
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(selected ? gold : .clear, lineWidth: 2.5))
                }
                Text(language.name(style)).font(.headline).lineLimit(1).minimumScaleFactor(0.9)
            }
            .frame(width: 106, height: 78)
            .groupSurface()
            .overlay(alignment: .topTrailing) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(gold).padding(6).opacity(selected ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(language.name(style))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SettingLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 9) {
            configuration.icon.frame(width: 17)
            configuration.title
        }
    }
}

private extension View {
    func groupSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return background(Color(nsColor: .controlBackgroundColor))
            .clipShape(shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.10), lineWidth: 1))
    }
}

private struct StageView: NSViewRepresentable {
    let stage: PreviewStage
    let style: CatioStyle
    let action: Act

    func makeNSView(context: Context) -> PreviewStage { stage }
    func updateNSView(_ view: PreviewStage, context: Context) {
        view.style = style
        if view.action != action { view.action = action }
    }
}

final class PreviewStage: MTKView {
#if DASHBOARD_TEST
    private(set) var frames = 0
#endif
    private let renderer: InkRenderer
    private var timer: Timer?
    private let ball = Overlay.yarnLayer()
    private var start = CACurrentMediaTime()
    private(set) var avatars: [CatioStyle: CGImage] = [:]
    var style = CatioStyle.black
    var action = Act.idle {
        didSet {
            start = CACurrentMediaTime()
            ball.isHidden = action != .yarn
        }
    }

    init(renderer: InkRenderer) {
        self.renderer = renderer
        super.init(frame: .zero, device: renderer.device)
        isPaused = true
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer?.isOpaque = false
        layer?.addSublayer(ball)
        for style in CatioStyle.allCases { avatars[style] = portrait(style) }
    }
    required init(coder: NSCoder) { fatalError("Use init(renderer:)") }

    // A retained MTKView can lose its automatic display link when the window closes.
    // Use explicit drawing so every reopen gets a fresh clock, including after minimization.
    func play() {
        guard timer == nil else { return }
        let tick = Timer(timeInterval: 1/30, repeats: true) { [weak self] tick in
            guard let self else { tick.invalidate(); return }
            self.draw()
        }
        timer = tick
        RunLoop.main.add(tick, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // Render one head crop per role, once per window, using the desktop shader.
    private func portrait(_ style: CatioStyle) -> CGImage? {
        let frame = Self.pose(.sit, time: 1).styled(style)
        let head = frame.rows[2]
        let side = 96
        let spec = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                                                            width: side, height: side, mipmapped: false)
        spec.usage = .renderTarget
        spec.storageMode = .shared
        let crop = style.portraitSize
        guard let tex = renderer.device.makeTexture(descriptor: spec),
              let command = try? renderer.encode(frame, target: tex, size: [crop,crop],
                                                  origin: [crop/2-2-head.x, 50-head.y]) else { return nil }
        command.commit()
        command.waitUntilCompleted()
        guard command.error == nil else { return nil }
        var bytes = [UInt8](repeating: 0, count: side*side*4)
        tex.getBytes(&bytes, bytesPerRow: side*4, from: MTLRegionMake2D(0,0,side,side), mipmapLevel: 0)
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: side*4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)],
                       provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    static func pose(_ action: Act, time: Double) -> InkFrame {
        var cat = CatMotion()
        let period = action.isTap ? 1.4 : action.duration
        let age = min(action.duration, time.truncatingRemainder(dividingBy: period))
        switch action {
        case .walk, .run, .yarn:
            cat.heading = -.pi/2
            cat.stride = 1
            let strideDuration = action == .run ? Act.run.duration : Act.walk.duration
            cat.phase = time.truncatingRemainder(dividingBy: strideDuration) / strideDuration
        case .both: cat.heading = 0
        case .sit, .load:
            cat.seatTime = 0.56
            cat.resting = SIMD2(1,0)
        default: break
        }
        cat.tailHeading = cat.heading
        return InkFrame(desktop: cat, action: action, age: age, time: time)
    }

    // Allow for speech marks above the ears and keep low poses near the center.
    static let height: Float = 176
    static func baseline(_ action: Act) -> Float {
        switch action {
        case .meow, .purr: return 146
        case .sleep, .roll: return 116
        case .both: return 128
        default: return 132
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard timer != nil, bounds.height > 0, let drawable = currentDrawable else { return }
        let time = CACurrentMediaTime() - start
        let frame = Self.pose(action, time: time).styled(style)
        let scale = Float(bounds.height) / Self.height
        let width = Float(bounds.width) / scale
        guard let command = try? renderer.encode(frame, target: drawable.texture,
                                                  size: [width,Self.height], origin: [width/2,Self.baseline(action)]) else { return }
        if action == .yarn {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ball.position = CGPoint(x: bounds.midX-60*CGFloat(scale), y: bounds.height*0.25)
            ball.setAffineTransform(CGAffineTransform(rotationAngle: time*5).scaledBy(x: CGFloat(scale), y: CGFloat(scale)))
            CATransaction.commit()
        }
        command.present(drawable)
        command.commit()
#if DASHBOARD_TEST
        frames += 1
#endif
    }
}
