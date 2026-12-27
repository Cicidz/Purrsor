import AVFoundation

// Edge detection stays on the frame clock. Decoding, playback and fades run on the audio queue.
final class CatioAudio {
    enum Cue: String, CaseIterable {
        case left, right, both, rub, drop, fall, roll, purr, meow
        var isTap: Bool { self == .left || self == .right || self == .both }
        // Both single paws share the browser clip and its 40 ms gate.
        var group: Cue { self == .right ? .left : self }
        var webName: String {
            switch self {
            case .left, .right: return "pat"
            case .both: return "pats"
            default: return rawValue
            }
        }
    }

    struct Voice: Equatable {
        enum Clip: String, CaseIterable { case meow1, meow2, meow3, meow4, mew1, mew2 }
        let clip: Clip
        let rate: Double
    }

    struct Loop: Equatable {
        enum Kind { case sleep, roll, purr }
        let kind: Kind
        var rise: Double {
            switch kind { case .sleep: return 1.2; case .roll: return 0.08; case .purr: return 0.35 }
        }
        var release: Double {
            switch kind { case .sleep: return 1.6; case .roll: return 0.12; case .purr: return 0.6 }
        }
        var end: Double { fade + 2 * release }
        let start: Double
        var rate: Double
        var fade: Double

        init(now: Double, rate: Double, kind: Kind = .sleep) {
            self.kind = kind
            start = now
            self.rate = rate
            fade = kind == .sleep ? now + 14 : .infinity
        }

        func gain(at now: Double) -> Float {
            guard now + 1e-9 < end else { return 0 }
            let ramp = min(1, max(0, (min(now, fade) - start) / rise))
            return Float((0.0001 + 0.9999 * ramp) * exp(-max(0, now - fade) / (release / 3)))
        }
    }

    enum Command: Equatable {
        case prepareTaps(pat: Double, pats: Double)
        case play(Cue, Float, rate: Double = 1)
        case stopFall
        case voice(Voice, Float)
        case loop(Loop, Float)
        case fade(Loop.Kind, Double)
        case volume(Float)
        case stop
    }

    private let send: (Command) -> Void
    private var volume: Float = 0
    private var previous: Act = .idle
    private var age = 0.0
    private var lastStart = [Cue: Double]()
    private var requestedWarmup = false
    private var needsStop = false
    private var loudIndex = 0
    private var loop: Loop?
    private var pendingTap = false
    private var gripping = false
    private var dropArmed = false
    private var falling = false
    private var warmRates = [Cue: Double]()
    private var fadingUntil = 0.0
    private let random: () -> Double

    init(random: @escaping () -> Double = { Double.random(in: 0..<1) }, send: @escaping (Command) -> Void) {
        self.random = random
        self.send = send
    }

    static func desktop() -> CatioAudio {
        #if DASHBOARD_TEST
        return CatioAudio { _ in }
        #else
        guard !CommandLine.arguments.contains("--check") else { return CatioAudio { _ in } }
        return CatioAudio(send: CatioPlayer().submit)
        #endif
    }

    func configure(enabled: Bool, volume value: Double) {
        let level = enabled && value.isFinite ? Float(min(1, max(0, value))) : 0
        guard level != volume else { return }
        volume = level
        if level == 0 {
            stop()
        } else if !requestedWarmup {
            // One short warmup per launch, only when sound is enabled.
            requestedWarmup = true
            needsStop = true
            let pat = varied(0.08), pats = varied(0.08)
            warmRates = [.left: pat, .both: pats]
            send(.prepareTaps(pat: pat, pats: pats))
        } else if !lastStart.isEmpty || loop != nil || fadingUntil > 0 {
            send(.volume(level))
        }
    }

    // Keep the observed action across a suspension to avoid replaying it.
    func stop() {
        if needsStop { send(.stop) }
        needsStop = false
        loop = nil
        fadingUntil = 0
        pendingTap = false
        dropArmed = false
        falling = false
        warmRates.removeAll()
        lastStart.removeAll(keepingCapacity: true)
    }

    private func varied(_ amount: Double) -> Double { 1 + (random()*2 - 1) * amount }

    @discardableResult private func play(_ cue: Cue, now: Double) -> Bool {
        guard volume > 0 else { return false }
        if let prior = lastStart[cue.group], now + 1e-9 < prior + 0.04 { return false }
        let rate: Double
        if cue.isTap { rate = warmRates.removeValue(forKey: cue.group) ?? varied(0.08) }
        else { rate = cue == .fall ? 1 : varied(0.05) }
        lastStart[cue.group] = now
        needsStop = true
        send(.play(cue, volume, rate: rate))
        return true
    }

    private func voiceRate(_ style: CatioStyle) -> Double {
        switch style {
        case .black, .xiongxiong: return 1.06
        case .doubao: return 0.88
        case .tiaotiao: return 1
        }
    }

    func previewVolume(now: Double, softer: Bool = false, style: CatioStyle = .black) {
        guard volume > 0 else { return }
        // Both groups share one clock. Only a played loud voice moves the index.
        if let prior = lastStart[.meow], now < prior + (softer ? 0.35 : 0.7) { return }
        let clip: Voice.Clip
        if softer {
            clip = random() < 0.5 ? .mew1 : .mew2
        } else {
            let loud: [Voice.Clip] = [.meow1, .meow2, .meow3, .meow4]
            loudIndex = (loudIndex + (random() < 0.5 ? 1 : 2)) % loud.count
            clip = loud[loudIndex]
        }
        let rate = voiceRate(style) * (1 + (random() - 0.5) * 0.1)
        lastStart[.meow] = now
        needsStop = true
        send(.voice(Voice(clip: clip, rate: rate), volume))
    }

    private func updateLoop(_ act: Act, now: Double, style: CatioStyle, preview: Bool) {
        if now >= fadingUntil { fadingUntil = 0 }
        let kind: Loop.Kind
        // Only a real transition may arm a loop. Wrapping the animation,
        // enabling sound or resuming a suspended session cannot replay it.
        if let current = loop, act != previous {
            if now < current.fade {
                send(.fade(current.kind, now))
                fadingUntil = max(fadingUntil, now + current.release * 2)
            } else if now < current.end {
                fadingUntil = max(fadingUntil, current.end)
            }
            loop = nil
        }
        guard volume > 0 else { return }
        switch act {
        case .roll: kind = .roll
        case .purr: kind = .purr
        case .sleep: kind = .sleep
        default: return
        }
        let rate = kind == .roll ? 1 : voiceRate(style)
        if previous != act || (preview && loop == nil) {
            let next = Loop(now: now, rate: rate, kind: kind)
            loop = next
            needsStop = true
            send(.loop(next, volume))
        } else if var current = loop, now < current.fade, current.rate != rate {
            current.rate = rate
            loop = current
            send(.loop(current, volume))
        }
    }

    func frame(_ state: PointerState, now: Double, preview: Bool = false,
               softer: Bool = false, style: CatioStyle = .black) {
        let act = state.act
        let restarted = (act.isTap || act == .meow) && state.age == 0 && age > 0
        let start = act != previous || preview || restarted
        defer { previous = act; age = state.age }
        updateLoop(act, now: now, style: style, preview: preview)
        if falling && act != .spin {
            send(.stopFall)
            falling = false
        }

        // Track the physical grip even while muted. Only an audible grip
        // arms a release, and a spin replaces the release altogether.
        let grip = state.isDragging || act == .stretch || act == .yarn
        if grip != gripping || (preview && grip && !dropArmed) {
            gripping = grip
            if grip { dropArmed = play(.rub, now: now) }
            else {
                if dropArmed && act != .spin { play(.drop, now: now) }
                dropArmed = false
            }
        }

        // A drag or a chord can replace a raised paw before it lands.
        if start { pendingTap = act.isTap && volume > 0 }
        if pendingTap && act.isTap && state.age >= act.duration * 0.4 {
            pendingTap = false
            play(act == .both ? .both : act == .right ? .right : .left, now: now)
        }
        if start && act == .meow { previewVolume(now: now, softer: softer, style: style) }
        if act == .spin && (previous != .spin || (preview && !falling)) {
            falling = play(.fall, now: now)
        }
    }
}

// A complete in-app sound pack takes priority over optional files beside the app.
// Only the audio queue uses the cache. A bad clip affects just its own cue.
struct CatioSoundLibrary {
    typealias Cue = CatioAudio.Cue
    let directory: URL
    private var clips = [Cue: Data]()
    private var local = Set<Cue>()
    private var voices = [CatioAudio.Voice.Clip: Data]()
    private var sleepPCM: (bytes: Data, sampleRate: Int)?
    private let bundledSleep: URL?
    private var effects = [Cue: Data]()
    var sharesSingleTap: Bool { effects[.left] != nil }

    static func directory(beside app: URL) -> URL {
        app.deletingLastPathComponent().appendingPathComponent("CatioSounds", isDirectory: true)
    }

    static func defaultDirectory(in bundle: Bundle) -> URL {
        if let resources = bundle.resourceURL {
            let packed = resources.appendingPathComponent("CatioSounds", isDirectory: true)
            if (try? packed.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                return packed
            }
        }
        return directory(beside: bundle.bundleURL)
    }

    init(directory: URL = Self.defaultDirectory(in: .main),
         bundledSleep: URL? = Bundle.main.url(forResource: "Sleep", withExtension: "wav")) {
        self.directory = directory
        self.bundledSleep = bundledSleep
    }

    // Local browser exports are canonical mono PCM16 WAVs at 48 kHz.
    private func browserPCM(_ name: String) -> Data? {
        guard let data = readWAV(name), data.count >= 46, data.count.isMultiple(of: 2) else { return nil }
        let pcm = Data(data.dropFirst(44))
        return Cue.wav(pcm: pcm, rate: 48000) == data ? pcm : nil
    }

    mutating func sleepPlayer(rate: Double) -> AVAudioPlayer? {
        if sleepPCM == nil {
            if let pcm = browserPCM("sleep"), abs(pcm.count/2 - 257934) <= 1 {
                sleepPCM = (pcm, 48000)
            } else {
                // The bundled 3.5 s loop is 24 kHz. Keep its native pitch.
                guard let url = bundledSleep, let wav = try? Data(contentsOf: url),
                      wav.count == 44 + 84000 * 2 else { return nil }
                let pcm = Data(wav.dropFirst(44))
                guard Cue.wav(pcm: pcm, rate: 24000) == wav else { return nil }
                sleepPCM = (pcm, 24000)
            }
        }
        guard let clip = sleepPCM else { return nil }
        let sampleRate = Int((Double(clip.sampleRate) * rate).rounded())
        guard let player = try? AVAudioPlayer(data: Cue.wav(pcm: clip.bytes, rate: sampleRate)) else { return nil }
        player.numberOfLoops = -1
        return player
    }

    mutating func actionPlayer(for cue: Cue, rate: Double) -> AVAudioPlayer? {
        if effects[cue.group] == nil {
            if let pcm = browserPCM("web-" + cue.webName) {
                let frames = pcm.count / 2
                let valid: Bool
                switch cue {
                case .roll: valid = frames == 22080
                case .purr: valid = abs(frames - 385566) <= 1
                default: valid = frames <= 5 * 48000
                }
                if valid { effects[cue.group] = pcm }
            }
        }
        if let pcm = effects[cue.group],
           let player = try? AVAudioPlayer(data: Cue.wav(pcm: pcm, rate: Int((48000 * rate).rounded()))) {
            return player
        }
        return player(for: cue)
    }

    mutating func loopPlayer(_ loop: CatioAudio.Loop) -> AVAudioPlayer? {
        if loop.kind == .sleep { return sleepPlayer(rate: loop.rate) }
        let player = actionPlayer(for: loop.kind == .roll ? .roll : .purr, rate: loop.rate)
        player?.numberOfLoops = -1
        return player
    }

    private mutating func webPlayer(_ voice: CatioAudio.Voice) -> AVAudioPlayer? {
        if voices[voice.clip] == nil {
            guard let pcm = browserPCM(voice.clip.rawValue), pcm.count <= 480000 else { return nil }
            voices[voice.clip] = pcm
        }
        guard let pcm = voices[voice.clip] else { return nil }
        let data = Cue.wav(pcm: pcm, rate: Int((48000 * voice.rate).rounded()))
        return try? AVAudioPlayer(data: data)
    }

    // A decoder or output device may reject the first choice. Keep the
    // existing local WAV and synthetic voice as independent fallbacks.
    mutating func startVoice(_ voice: CatioAudio.Voice, start: (AVAudioPlayer) -> Bool) {
        if let web = webPlayer(voice), start(web) { return }
        if let wav = player(for: .meow), start(wav) { return }
        if let backup = fallback(for: .meow) { _ = start(backup) }
    }

    private func read(_ cue: Cue) -> Data? {
        let name: String
        switch cue {
        case .left: name = "tap"
        case .right: name = "tap2"
        case .meow: name = "voice-cat"
        case .roll: name = "roll"
        case .purr: name = "purr"
        case .fall, .rub, .drop, .both: return nil
        }
        return readWAV(name)
    }

    private func readWAV(_ name: String) -> Data? {
        let url = directory.appendingPathComponent(name + ".wav")
        guard url.isFileURL,
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let size = info.fileSize, (44...4_194_304).contains(size),
              let data = try? Data(contentsOf: url), data.count == size,
              data.starts(with: "RIFF".utf8), data[8..<12].elementsEqual("WAVE".utf8) else { return nil }
        // A truncated PCM file can still report a positive duration to AVAudioPlayer.
        let declared = data[4..<8].reversed().reduce(0) { $0 * 256 + Int($1) }
        return declared + 8 == size ? data : nil
    }

    mutating func player(for cue: Cue) -> AVAudioPlayer? {
        if let data = clips[cue] {
            return (try? AVAudioPlayer(data: data)) ?? fallback(for: cue)
        }
        if let data = read(cue), let player = try? AVAudioPlayer(data: data),
           player.duration > 0, player.duration <= 5 {
            clips[cue] = data
            local.insert(cue)
            return player
        }
        return synthesize(cue)
    }

    // A device may reject a file during preparation, after parsing its header.
    mutating func fallback(for cue: Cue) -> AVAudioPlayer? {
        guard local.remove(cue) != nil else { return nil }
        return synthesize(cue)
    }

    mutating func synthesize(_ cue: Cue) -> AVAudioPlayer? {
        let data = cue.wav()
        clips[cue] = data
        return try? AVAudioPlayer(data: data)
    }
}

// Keep the audio device and waveform generation off the pointer timer.
// Retain a small pool so a rapid second press doesn't cut the first one off.
private final class CatioPlayer {
    private let queue = DispatchQueue(label: "catio.audio", qos: .userInitiated)
    private let lock = NSLock()
    private var generation = 0
    private var library = CatioSoundLibrary()
    private var players = [CatioAudio.Cue: [AVAudioPlayer]]()
    private var prepared = [CatioAudio.Cue: AVAudioPlayer]()
    private typealias Loop = CatioAudio.Loop
    private var loops = [Loop.Kind: (player: AVAudioPlayer, loop: Loop, volume: Float)]()
    private var loopTimer: DispatchSourceTimer?

    // One queue timer handles overlapping tails. Leave it idle during
    // steady playback, waking only at the sleep cutoff or a gain change.
    private func updateLoops() {
        let now = ProcessInfo.processInfo.systemUptime
        var delay = Double.infinity
        for (kind, current) in loops {
            let loop = current.loop
            let gain = loop.gain(at: now)
            if gain == 0 {
                current.player.stop()
                loops.removeValue(forKey: kind)
                continue
            }
            current.player.volume = current.volume * gain
            if now >= loop.start + loop.rise && now < loop.fade {
                delay = min(delay, loop.fade - now)
            } else {
                delay = min(delay, 0.016, loop.end - now)
            }
        }
        guard delay.isFinite else {
            loopTimer?.cancel()
            loopTimer = nil
            return
        }
        if loopTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.setEventHandler { [weak self] in self?.updateLoops() }
            loopTimer = timer
            timer.resume()
        }
        loopTimer?.schedule(deadline: .now() + delay)
    }

    private func startLoop(_ loop: Loop, volume: Float, ticket: Int) {
        guard lock.withLock({ ticket == generation }) else { return }
        func start(_ player: AVAudioPlayer?) -> Bool {
            guard let player else { return false }
            player.numberOfLoops = -1
            guard player.prepareToPlay() else { return false }
            if let old = loops.removeValue(forKey: loop.kind) {
                if old.loop.start == loop.start {
                    player.currentTime = old.player.currentTime * old.loop.rate / loop.rate
                }
                old.player.stop()
            }
            let now = ProcessInfo.processInfo.systemUptime
            player.volume = volume * loop.gain(at: now)
            guard now < loop.fade, lock.withLock({ ticket == generation }) else { return true }
            guard player.play() else { return false }
            loops[loop.kind] = (player, loop, volume)
            updateLoops()
            return true
        }
        if !start(library.loopPlayer(loop)), loop.kind != .sleep,
           lock.withLock({ ticket == generation }) {
            _ = start(library.synthesize(loop.kind == .roll ? .roll : .purr))
        }
    }

    // Queue-confined. Never play a silent clip or keep an idle device open.
    private func prepareTaps(pat: Double, pats: Double, ticket: Int) {
        for (cue, rate) in [(CatioAudio.Cue.left, pat), (.both, pats)] {
            guard lock.withLock({ ticket == generation }) else { return }
            guard let player = library.actionPlayer(for: cue, rate: rate) else { continue }
            player.volume = 0
            guard lock.withLock({ ticket == generation }) else { return }
            if player.prepareToPlay() { prepared[cue] = player }
        }
        queue.asyncAfter(deadline: .now() + 1.25) { [weak self] in
            self?.releasePrepared()
        }
    }

    private func releasePrepared() {
        for player in prepared.values { player.stop() }
        prepared.removeAll()
    }

    func submit(_ command: CatioAudio.Command) {
        let ticket = lock.withLock {
            if command == .stop { generation &+= 1 }
            return generation
        }
        queue.async { [self] in
            switch command {
            case .prepareTaps(let pat, let pats):
                prepareTaps(pat: pat, pats: pats, ticket: ticket)
            case .stop:
                loopTimer?.cancel()
                loopTimer = nil
                for item in loops.values { item.player.stop() }
                loops.removeAll()
                releasePrepared()
                for pool in players.values { for player in pool { player.stop() } }
                players.removeAll()
            case .volume(let level):
                for kind in loops.keys { loops[kind]?.volume = level }
                updateLoops()
                for pool in players.values { for player in pool { player.volume = level } }
            case .loop(let loop, let level):
                startLoop(loop, volume: level, ticket: ticket)
            case .fade(let kind, let time):
                loops[kind]?.loop.fade = time
                updateLoops()
            case .stopFall:
                players.removeValue(forKey: .fall)?.forEach { $0.stop() }
            case .voice(let voice, let level):
                guard lock.withLock({ ticket == generation }) else { return }
                players[.meow]?.removeAll { !$0.isPlaying }
                library.startVoice(voice) { player in
                    guard lock.withLock({ ticket == generation }) else { return true }
                    player.volume = level
                    guard player.prepareToPlay(), lock.withLock({ ticket == generation }), player.play() else { return false }
                    players[.meow, default: []].append(player)
                    return true
                }
            case .play(let cue, let level, let rate):
                guard lock.withLock({ ticket == generation }) else { return }
                // Playback rate is encoded in each WAV header. Reusing an
                // idle player here would also reuse the previous random pitch.
                players[cue.group]?.removeAll { !$0.isPlaying }
                // The old fallback sounds distinguish left and right. Share
                // the prepared single hit only when the web clip was loaded.
                let ready = cue == .right && !library.sharesSingleTap
                    ? nil : prepared.removeValue(forKey: cue.group)
                func start(_ sound: AVAudioPlayer?) -> Bool {
                    guard let sound else { return false }
                    sound.volume = level
                    guard sound === ready || sound.prepareToPlay() else { return false }
                    guard lock.withLock({ ticket == generation }) else { return true }
                    guard sound.play() else { return false }
                    players[cue.group, default: []].append(sound)
                    return true
                }
                if !start(ready ?? library.actionPlayer(for: cue, rate: rate)),
                   lock.withLock({ ticket == generation }) {
                    _ = start(library.synthesize(cue))
                }
            }
        }
    }
}

// Original mono effects, synthesized once per cue. Times and levels are based
// on measurements of the Mac effects, independent of the panel's master gain.
extension CatioAudio.Cue {
    static let sampleRate = 24000

    private var shape: (seconds: Double, peak: Double) {
        switch self {
        case .left:  return (0.050, 0.44)
        case .right: return (0.0625, 0.39)
        case .both: return (0.23, 0.46)
        case .rub: return (0.40, 0.33)
        case .drop: return (0.23, 0.29)
        case .roll:  return (0.55, 0.245)
        case .purr:  return (1.90, 0.62)
        case .fall:  return (1.90, 0.65)
        case .meow:  return (0.70, 0.68)
        }
    }

    // Second-order Butterworth edge for the purr's narrow band of airflow.
    private struct BandEdge {
        let b0, b1, a1, a2: Double
        var z1 = 0.0, z2 = 0.0

        init(hz: Double, highPass: Bool = false) {
            let w = 2 * Double.pi * hz / Double(CatioAudio.Cue.sampleRate)
            let damping = sin(w) / sqrt(2)
            let scale = 1 / (1 + damping)
            let sign = highPass ? -1.0 : 1.0
            b0 = 0.5 * (1 - sign * cos(w)) * scale
            b1 = 2 * sign * b0
            a1 = -2 * cos(w) * scale
            a2 = (1 - damping) * scale
        }

        mutating func filter(_ x: Double) -> Double {
            let y = b0*x + z1
            z1 = b1*x - a1*y + z2
            z2 = b0*x - a2*y
            return y
        }
    }

    func samples() -> [Int16] {
        let rate = Double(Self.sampleRate)
        let count = Int(rate * shape.seconds)
        let tau = 2 * Double.pi
        var seed: UInt32 = 318417
        var fast = 0.0, mid = 0.0, phase = 0.0
        var body = BandEdge(hz: 102, highPass: true)
        var throat = BandEdge(hz: 610)
        var fur = BandEdge(hz: 640)
        var raw = [Double]()
        raw.reserveCapacity(count)

        func bell(_ x: Double) -> Double { exp(-x*x) }
        func ramp(_ x: Double) -> Double {
            let a = min(1, max(0, x))
            return a*a*(3-2*a)
        }
        for i in 0..<count {
            let t = Double(i) / rate
            let u = Double(i) / Double(count-1)
            seed = seed &* 1664525 &+ 1013904223
            let white = Double(seed) / Double(UInt32.max) * 2 - 1
            fast += 0.52 * (white - fast)
            mid += 0.14 * (white - mid)
            let air = fast - mid

            let value: Double
            switch self {
            case .left, .right:
                // A yielding pad, with a brief brush of fur. The right paw
                // has a little more weight and settles at a lower pitch.
                let pitch = (self == .right ? 0.8 : 1.0) * (234 + 262*exp(-4.6*u))
                phase += tau*pitch/rate
                let pad = sin(phase) + 0.52*air*exp(-2*u)
                value = pad * ramp(u/0.08) * exp(-3.6*u) * ramp((1-u)/0.66)
            case .both, .drop:
                func contact(_ x: Double, _ hz: Double) -> Double {
                    guard x > 0, x < 0.2 else { return 0 }
                    let pad = sin(tau * hz * x + 1.9 * (1-exp(-155*x)))
                    return ramp(x/0.002) * (0.54 * pad * exp(-43*x) + air * exp(-75*x))
                }
                let hits = self == .both ? 0.88 * contact(t, 302) + 0.78 * contact(t-0.044, 368)
                    : contact(t, 185) + 0.33 * contact(t-0.079, 244)
                value = hits * ramp((1-u)/0.1)
            case .rub:
                let brush = bell((u-0.26)/0.17) + 0.58 * bell((u-0.64)/0.18)
                value = brush * (0.54*air + 0.56*mid) * (0.78 + 0.22*sin(118*t)) * ramp(u/0.08) * ramp((1-u)/0.08)
            case .roll:
                // One buoyant up/down swoop, even on a long trackpad scroll.
                let arch = 1 - abs(2*u-1)
                let pitch = 302 + 326*arch + 26*sin(31*u - 0.02) - 23*bell((u-0.65)/0.085)
                phase += tau*pitch/rate
                let swell = 1-0.25*bell((u-0.47)/0.048)
                value = sin(phase) * swell * ramp(u/0.042) * ramp((1-u-0.035)/0.18)
            case .purr:
                // Soft filtered air pulsed at the throat, with two breaths.
                let breath = 0.67 + 0.33*sin(5.1*t)
                phase += tau*(25.5 + 1.7*sin(4.8*t) + 0.31*sin(18*t))/rate
                let pulse = pow(max(0, sin(phase)), 2.4)
                let breathNoise = fur.filter(throat.filter(body.filter(white)))
                value = breathNoise * (0.10+pulse) * breath * ramp(t/0.25) * ramp((1.9-t)/0.40)
            case .fall:
                // A descending whistle, a padded thud and an irregular
                // airy wobble as the cat settles. No musical chime sequence.
                let x = max(0,t-0.45)
                phase += tau*(1300 - 1035*min(t/0.45,1))/rate
                let dive = 0.45*sin(phase)*ramp(t/0.022)*ramp((0.46-t)/0.078)
                let thud = sin(tau*82*x + 8*(1-exp(-46*x))) + 0.44*mid
                let wobble = sin(tau*892*x + 3.4*sin(24*x)) + 0.42*air
                let tail = 0.17*wobble*bell((x-0.58)/0.40)*(0.6+0.4*cos(34*x+x*x*3))
                value = dive + ramp(x/0.004)*(thud*exp(-14*x)+tail)*ramp((1-u)/0.13)
            case .meow:
                // A quick nasal rise, open vowel and a softer closing mouth.
                let rise = ramp(u/0.29)
                let settle = max(0,u-0.29)/0.71
                let pitch = 501 + 229*rise - 314*pow(settle,1.38) + 4*sin(45*t)
                phase += tau*pitch/rate
                let open = ramp(u/0.24)*ramp((1-u)/0.52)
                let first = 780 + 525*open
                let second = 2470 - 970*ramp(u)
                var voice = 0.58*sin(phase)
                for n in 2...9 {
                    let f = pitch*Double(n)
                    let energy = 0.39*bell((f-first)/440) + 0.25*bell((f-second)/480) + 0.071*bell((f-3800)/590)
                    voice += energy*sin(Double(n)*phase+0.27*Double(n-1))
                }
                let contour = 0.80 + 0.32*bell((u-0.21)/0.14)
                value = (voice + 0.049*air) * contour * ramp(u/0.10) * ramp((1-u)/0.19)
            }
            raw.append(value)
        }
        let peak = raw.reduce(0.0) { max($0, abs($1)) }
        let gain = shape.peak * Double(Int16.max) / max(peak, 0.001)
        return raw.map { Int16(($0 * gain).rounded()) }
    }

    func wav() -> Data {
        samples().withUnsafeBytes { Self.wav(pcm: Data($0), rate: Self.sampleRate) }
    }

    static func wav(pcm: Data, rate: Int) -> Data {
        var data = Data()
        func tag(_ label: String) { data.append(contentsOf: label.utf8) }
        func put<T: FixedWidthInteger>(_ value: T) {
            var bytes = value.littleEndian
            withUnsafeBytes(of: &bytes) { data.append(contentsOf: $0) }
        }
        let size = UInt32(pcm.count)
        tag("RIFF"); put(size + 36); tag("WAVEfmt "); put(UInt32(16))
        put(UInt16(1)); put(UInt16(1)); put(UInt32(rate))
        put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        tag("data"); put(size)
        data.append(pcm)
        return data
    }
}
