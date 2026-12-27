import AVFoundation
import AppKit

private final class TestPointer: CursorBackend {
    var visible: Bool? { true }
    func background(_ on: Bool) -> Bool { false }
    func hide() -> Bool { preconditionFailure("Audio tests never acquire the cursor") }
    func show() -> Bool { preconditionFailure("Audio tests never show the cursor") }
}

@main enum VerifyAudio {
    // Construct AVAudioPlayer with known bytes, without preparing or playing.
    private static func checkLocalSounds(in root: URL) throws {
        typealias Cue = CatioAudio.Cue
        let app = root.appendingPathComponent("Purrsor.app", isDirectory: true)
        let directory = CatioSoundLibrary.directory(beside: app)
        precondition(directory.path == root.path + "/CatioSounds")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let files: [(Cue, String, Cue)] = [
            (.left,"tap",.right), (.right,"tap2",.left), (.meow,"voice-cat",.roll),
            (.roll,"roll",.purr), (.purr,"purr",.meow)
        ]
        var library = CatioSoundLibrary(directory: directory)
        for (cue, name, fixture) in files {
            let data = fixture.wav()
            try data.write(to: directory.appendingPathComponent(name + ".wav"))
            precondition(data != cue.wav())
            for _ in 0..<2 {
                let player = library.player(for: cue)
                precondition(player?.data == data && player?.isPlaying == false)
            }
            print("PASS local", name, "player received", data.count, "fixture bytes, including cache hit")
        }
        try Cue.meow.wav().write(to: directory.appendingPathComponent("fall.wav"))
        precondition(library.player(for: .fall)?.data == Cue.fall.wav())
        precondition(library.fallback(for: .meow)?.data == Cue.meow.wav())
        precondition(library.player(for: .meow)?.data == Cue.meow.wav())
        precondition(library.player(for: .left)?.data == Cue.right.wav())
        print("PASS legacy fall.wav ignored without web-fall.wav, late failure isolated by cue")

        let subset = root.appendingPathComponent("Partial", isDirectory: true)
        try FileManager.default.createDirectory(at: subset, withIntermediateDirectories: true)
        try Cue.left.wav().write(to: subset.appendingPathComponent("tap2.wav"))
        try Data("bad header".utf8).write(to: subset.appendingPathComponent("tap.wav"))
        try Cue.left.wav().dropLast(4).write(to: subset.appendingPathComponent("roll.wav"))
        var invalid = Cue.right.wav()
        invalid.replaceSubrange(12..<16, with: "????".utf8)
        try invalid.write(to: subset.appendingPathComponent("voice-cat.wav"))
        var partial = CatioSoundLibrary(directory: subset)
        for cue in Cue.allCases {
            let expected = cue == .right ? Cue.left.wav() : cue.wav()
            precondition(partial.player(for: cue)?.data == expected, "fallback failed for \\(cue)")
        }
        var missing = CatioSoundLibrary(directory: root.appendingPathComponent("Missing"))
        for cue in Cue.allCases { precondition(missing.player(for: cue)?.data == cue.wav()) }
        print("PASS missing directory, missing cue, malformed, truncated and undecodable WAV, valid neighbor")
    }

    private static func checkVoices(in root: URL) throws {
        typealias Voice = CatioAudio.Voice
        let tryVoice = Voice(clip: .meow1, rate: 1.06)
        let path = root.appendingPathComponent("CatioSounds")
        try Data("invalid wav".utf8).write(to: path.appendingPathComponent("meow1.wav"))
        var library = CatioSoundLibrary(directory: path)
        var sent = [Data]()
        library.startVoice(tryVoice) { sent.append($0.data!); return true }
        precondition(sent == [CatioAudio.Cue.roll.wav()])
        var empty = CatioSoundLibrary(directory: root.appendingPathComponent("Missing"))
        empty.startVoice(tryVoice) { sent.append($0.data!); return true }
        precondition(sent == [CatioAudio.Cue.roll.wav(), CatioAudio.Cue.meow.wav()])
        print("PASS malformed voice to voice-cat, missing both WAVs to synthesized voice")

        // Exercise the same player selector even on machines with no sidecars.
        let pcm = Data(CatioAudio.Cue.right.wav().dropFirst(44))
        let fixture = CatioAudio.Cue.wav(pcm: pcm, rate: 48000)
        let url = path.appendingPathComponent("meow1.wav")
        try fixture.write(to: url)
        sent.removeAll()
        library.startVoice(tryVoice) { sent.append($0.data!); return true }
        precondition(sent == [CatioAudio.Cue.wav(pcm: pcm, rate: 50880)])
        var malformed = fixture
        malformed[22] = 2
        try malformed.write(to: path.appendingPathComponent("mew1.wav"))
        library.startVoice(Voice(clip: .mew1, rate: 1)) { sent.append($0.data!); return true }
        precondition(sent.count == 2 && sent[1] == CatioAudio.Cue.roll.wav())
        print("PASS rate-adjusted mono PCM fixture and malformed format fallback")

        // Real optional local files are never written to fixtures or the bundle.
        guard CommandLine.arguments.count > 2 else { return }
        let directory = URL(fileURLWithPath: CommandLine.arguments[2])
        var real = CatioSoundLibrary(directory: directory)
        for clip in Voice.Clip.allCases {
            let file = try Data(contentsOf: directory.appendingPathComponent(clip.rawValue+".wav"))
            let pcm = file.dropFirst(44)
            for rate in [1.06, 0.88, 1.0] {
                var attempts = 0
                real.startVoice(Voice(clip: clip, rate: rate)) { player in
                    attempts += 1
                    precondition(!player.isPlaying && player.data!.dropFirst(44).elementsEqual(pcm))
                    let expected = Double(pcm.count)/96000/rate
                    precondition(abs(player.duration - expected) < 0.0001)
                    print("PASS",clip.rawValue,pcm.count,"matching PCM bytes, rate",rate,"duration",player.duration)
                    return true
                }
                precondition(attempts == 1)
            }
        }
        let backup = try Data(contentsOf: directory.appendingPathComponent("voice-cat.wav"))
        sent.removeAll()
        real.startVoice(tryVoice) { sent.append($0.data!); return false }
        precondition(sent.count == 3 && sent[1] == backup && sent[2] == CatioAudio.Cue.meow.wav())
        print("PASS late playback failure, web WAV to Mac WAV to synthetic fallback")
    }

    private static func checkRotation() {
        var voices = [CatioAudio.Voice]()
        var random = 0.0
        let audio = CatioAudio(random: { random }) { event in
            if case .voice(let voice, _) = event { voices.append(voice) }
        }
        audio.configure(enabled: true, volume: 0.5)
        audio.previewVolume(now: 0)
        audio.previewVolume(now: 0.699)
        audio.previewVolume(now: 0.7, style: .doubao)
        random = 0.99999
        audio.previewVolume(now: 1.4, style: .tiaotiao)
        audio.previewVolume(now: 1.74, softer: true)
        audio.previewVolume(now: 1.75, softer: true, style: .xiongxiong)
        audio.previewVolume(now: 2.11)
        random = 0
        var state = PointerState()
        state.start(.meow)
        audio.frame(state, now: 2.12, softer: true)
        audio.previewVolume(now: 2.83)
        audio.configure(enabled: false, volume: 1)
        audio.previewVolume(now: 4)
        precondition(voices.map(\.clip) == [.meow2, .meow3, .meow1, .mew2, .mew1, .meow2])
        for (v, expected) in zip(voices, [1.06*0.95, 0.88*0.95, 1.05, 1.06*1.05, 1.06*0.95, 1.06*0.95]) {
            precondition(abs(v.rate - expected) < 0.00001)
        }
        print("PASS four styles, ±5% rate, loud +1/+2 rotation, both soft variants, shared 700/350 ms clock and mute")
    }

    private static func checkSleep(in fixtures: URL) throws {
        typealias Loop = CatioAudio.Loop
        typealias Command = CatioAudio.Command
        var loop = Loop(now: 0, rate: 1.06)
        precondition(abs(loop.gain(at: 0.6)-0.50005) < 0.00001)
        precondition(loop.gain(at: 1.2)==1 && loop.gain(at: 14)==1)
        precondition(abs(loop.gain(at: 15.6)-Float(exp(-3.0))) < 0.00001)
        precondition(loop.gain(at: 17.19)>0 && loop.gain(at: 17.2)==0)
        loop.fade = 0.6
        precondition(abs(loop.gain(at: 0.6+1.6/3)-0.50005/Float(exp(1.0))) < 0.00001)
        precondition(loop.gain(at: loop.fade+3.2)==0)

        var events: [Command] = []
        let audio = CatioAudio(random: { 0.5 }) { events.append($0) }
        audio.configure(enabled: true, volume: 0.5)
        var pet = PointerState()
        pet.start(.lie)
        audio.frame(pet, now: 0)
        pet.start(.sleep)
        audio.frame(pet, now: 1)
        audio.frame(pet, now: 1.5, style: .xiongxiong)
        audio.frame(pet, now: 2, style: .doubao)
        audio.frame(pet, now: 3, style: .tiaotiao)
        audio.configure(enabled: true, volume: 0.3)
        pet.start(.left)
        audio.frame(pet, now: 4)
        pet.update(delta: .zero, dt: 1.0/60, buttons: 0, clicks: 0, scroll: false, volume: false)
        audio.frame(pet, now: 4 + 1.0/60)
        precondition(events == [.prepareTaps(pat: 1, pats: 1), .loop(Loop(now: 1, rate: 1.06),0.5),
                                .loop(Loop(now: 1, rate: 0.88),0.5), .loop(Loop(now: 1, rate: 1),0.5),
                                .volume(0.3), .fade(.sleep, 4), .play(.left,0.3)])
        events.removeAll()
        pet.start(.sleep)
        audio.frame(pet, now: 5)
        audio.configure(enabled: false, volume: 0.3)
        audio.configure(enabled: true, volume: 0.3)
        audio.frame(pet, now: 6, style: .doubao)
        pet.start(.wake)
        audio.frame(pet, now: 7)
        pet.start(.sleep)
        audio.frame(pet, now: 8)
        audio.stop()
        audio.frame(pet, now: 9)
        precondition(events == [.loop(Loop(now: 5, rate: 1.06),0.3), .stop,
                                .loop(Loop(now: 8, rate: 1.06),0.3), .stop])
        print("PASS sleep ramp, 14s limit, exponential release, click, rate switch, mute, re-entry and stop")

        let dir = fixtures.appendingPathComponent("CatioSounds")
        let packaged = URL(fileURLWithPath: "macOS/Resources/Sleep.wav")
        let bundled = try Data(contentsOf: packaged)
        precondition(bundled.count == 168044 && bundled.dropFirst(44).contains(where: { $0 != 0 }))
        let url = dir.appendingPathComponent("sleep.wav")
        try CatioAudio.Cue.meow.wav().write(to: url)
        let absent = fixtures.appendingPathComponent("Missing")
        for directory in [absent, dir] {
            var library = CatioSoundLibrary(directory: directory, bundledSleep: packaged)
            for rate in [1.06, 0.88, 1.0] {
                guard let player = library.loopPlayer(Loop(now: 0, rate: rate)) else {
                    preconditionFailure("packaged sleep unavailable")
                }
                precondition(player.numberOfLoops == -1 && !player.isPlaying)
                precondition(player.data!.dropFirst(44).elementsEqual(bundled.dropFirst(44)))
                precondition(abs(player.duration - 3.5 / rate) < 0.00005)
            }
        }
        var missing = CatioSoundLibrary(directory: absent, bundledSleep: nil)
        precondition(missing.sleepPlayer(rate: 1) == nil)
        var bad = CatioSoundLibrary(directory: absent, bundledSleep: url)
        precondition(bad.sleepPlayer(rate: 1) == nil)
        let fake = CatioAudio.Cue.wav(pcm: Data(count: 257934*2), rate: 48000)
        try fake.write(to: url)
        var override = CatioSoundLibrary(directory: dir, bundledSleep: packaged)
        precondition(override.sleepPlayer(rate: 1)?.data == fake)
        print("PASS packaged sleep PCM, rates, missing/corrupt sidecar, local precedence and missing/corrupt bundle")

        guard CommandLine.arguments.count > 2 else { return }
        let directory = URL(fileURLWithPath: CommandLine.arguments[2])
        let source = try Data(contentsOf: directory.appendingPathComponent("sleep.wav"))
        var local = CatioSoundLibrary(directory: directory)
        for rate in [1.06, 0.88, 1.0] {
            guard let player = local.sleepPlayer(rate: rate) else { preconditionFailure("missing sleep loop") }
            precondition(!player.isPlaying && player.numberOfLoops == -1)
            precondition(player.data!.dropFirst(44).elementsEqual(source.dropFirst(44)))
            precondition(abs(player.duration-5.37363/rate) < 0.00005)
            print("PASS sleep matching PCM bytes, rate", rate, "loop duration", player.duration)
        }
    }

    private static func checkActions(in fixtures: URL) throws {
        typealias Cue = CatioAudio.Cue
        typealias Loop = CatioAudio.Loop
        typealias Command = CatioAudio.Command
        var events: [Command] = []
        let audio = CatioAudio(random: { 0.5 }) { events.append($0) }
        audio.configure(enabled: true, volume: 0.5)
        events.removeAll()
        var pet = PointerState()
        func action(_ act: Act, _ time: Double, preview: Bool = false) {
            pet.start(act, preview: preview)
            audio.frame(pet, now: time, preview: preview)
        }
        func contact(_ act: Act, _ time: Double) {
            action(act, time - 0.01)
            let count = events.count
            pet.age = act.duration * 0.41
            audio.frame(pet, now: time)
            precondition(events.count <= count + 1)
        }
        contact(.left, 1)
        contact(.right, 1.039)
        contact(.left, 1.040)
        contact(.both, 1.060)
        contact(.both, 1.099)
        precondition(events == [.play(.left,0.5), .play(.left,0.5), .play(.both,0.5)])
        for hz in [30,60,120] {
            events.removeAll()
            var now = Double(hz)
            func tick(_ buttons: Int, _ click: Int, _ dx: Double = 0) {
                let dt = 1/Double(hz)
                now += dt
                pet.update(delta: CGPoint(x: dx,y: 0), dt: dt, buttons: buttons, clicks: click, scroll: false, volume: false)
                audio.frame(pet, now: now)
            }
            tick(1,1)
            precondition(events.isEmpty)
            tick(3,2)
            precondition(events.isEmpty && pet.act == .both)
            for _ in 0..<hz { tick(0,0) }
            precondition(events == [.play(.both,0.5)])
            events.removeAll()
            tick(1,1)
            tick(1,0,10)
            tick(0,0)
            precondition(events == [.play(.rub,0.5), .play(.drop,0.5)])
            events.removeAll()
            tick(1,1)
            for _ in 0..<hz { tick(1,0) }
            tick(1,0,12)
            tick(0,0)
            precondition(events == [.play(.left,0.5), .play(.rub,0.5), .play(.drop,0.5)])
        }
        print("PASS contact-only taps, 40ms shared gate, chord upgrade, early drag and post-hit drag at 30/60/120 Hz")
        events.removeAll()
        action(.stretch, 130)
        action(.yarn, 131)
        action(.spin, 132)
        action(.walk, 132.5)
        precondition(events == [.play(.rub,0.5), .play(.fall,0.5), .stopFall])
        for (i, act) in [Act.stretch, .yarn, .spin, .roll, .purr, .sleep].enumerated() {
            events.removeAll()
            let t = 140 + Double(i)*5
            action(act, t, preview: true)
            audio.stop()
            precondition(events.count == 2 && events.last == .stop)
            events.removeAll()
            audio.frame(pet, now: t+1)
            precondition(events.isEmpty)
            action(act, t+2, preview: true)
            precondition(events.count == 1)
            audio.stop()
        }
        print("PASS spin cancels drop, leaving spin stops fall, only explicit re-preview restarts an interrupted action")
        for kind in [Loop.Kind.roll, .purr] {
            var loop = Loop(now: 1, rate: 1, kind: kind)
            let rise = kind == .roll ? 0.08 : 0.35
            let release = kind == .roll ? 0.12 : 0.6
            precondition(abs(loop.gain(at: 1+rise/2) - 0.50005)<0.0001 && loop.gain(at: 200)==1)
            loop.fade = 201
            precondition(abs(loop.gain(at: 201+release) - Float(exp(-3.0)))<0.0001)
            precondition(loop.gain(at: 201+2*release)==0)
        }
        for value in [0.0, 1.0] {
            events.removeAll()
            let varied = CatioAudio(random: { value }) { events.append($0) }
            varied.configure(enabled: true, volume: 0.5)
            for (i, act) in [Act.left, .right, .both, .stretch, .idle, .spin].enumerated() {
                pet.start(act)
                let t = Double(i)
                varied.frame(pet, now: t)
                if act.isTap {
                    pet.age = act.duration * 0.41
                    varied.frame(pet, now: t+0.1)
                }
            }
            let tap = value == 0 ? 0.92 : 1.08
            let grip = value == 0 ? 0.95 : 1.05
            precondition(events == [.prepareTaps(pat: tap,pats: tap), .play(.left,0.5,rate: tap),
                                    .play(.right,0.5,rate: tap), .play(.both,0.5,rate: tap),
                                    .play(.rub,0.5,rate: grip), .play(.drop,0.5,rate: grip), .play(.fall,0.5)])
        }
        print("PASS roll and purr envelopes, prewarmed or fresh taps ±8%, grip ±5%, fall 1x")
        var missing = CatioSoundLibrary(directory: fixtures.appendingPathComponent("Missing"))
        let files: [(Cue,String)] = [(.left,"pat"),(.right,"pat"),(.both,"pats"),(.rub,"rub"),
                                     (.drop,"drop"),(.fall,"fall"),(.roll,"roll"),(.purr,"purr")]
        for (cue, _) in files {
            precondition(missing.actionPlayer(for: cue, rate: 1)?.data == cue.wav())
        }
        let partial = fixtures.appendingPathComponent("Partial")
        try Data("bad WAV".utf8).write(to: partial.appendingPathComponent("web-pat.wav"))
        try Cue.wav(pcm: Data(count: 1000), rate: 48000).write(to: partial.appendingPathComponent("web-roll.wav"))
        var bad = CatioSoundLibrary(directory: partial)
        precondition(bad.actionPlayer(for: .right, rate: 1)?.data == Cue.left.wav())
        precondition(!bad.sharesSingleTap)
        precondition(bad.loopPlayer(Loop(now: 0, rate: 1, kind: .roll))?.data == Cue.roll.wav())
        print("PASS corrupt web tap and wrong loop length fall back independently")
        guard CommandLine.arguments.count > 2 else { return }
        let path = URL(fileURLWithPath: CommandLine.arguments[2])
        var local = CatioSoundLibrary(directory: path)
        for (cue, name) in files {
            let source = try Data(contentsOf: path.appendingPathComponent("web-" + name + ".wav"))
            let rates = cue.isTap ? [0.92, 1, 1.08] : cue == .purr ? [0.88, 1, 1.06]
                : cue == .rub || cue == .drop ? [0.95, 1, 1.05] : [1.0]
            for rate in rates {
                let loop = cue == .roll || cue == .purr
                let player = loop ? local.loopPlayer(Loop(now: 0, rate: rate, kind: cue == .roll ? .roll : .purr))
                                  : local.actionPlayer(for: cue, rate: rate)
                precondition(player?.isPlaying == false && player?.numberOfLoops == (loop ? -1 : 0))
                precondition(player!.data!.dropFirst(44).elementsEqual(source.dropFirst(44)))
                precondition(abs(player!.duration - Double(source.count-44)/96000/rate) < 0.0001)
                print("PASS",cue.rawValue,name,"web PCM",source.count-44,"rate",rate,"duration",player!.duration)
            }
        }
    }

    // Release mode takes a staged app bundle and checks the same resolution
    // path used by the live player, without access to any sidecar folder.
    static func verifyPack(_ app: URL) throws {
        guard let bundle = Bundle(url: app), let resources = bundle.resourceURL else {
            preconditionFailure("Missing application resources")
        }
        let dir = CatioSoundLibrary.defaultDirectory(in: bundle)
        precondition(dir.path == resources.appendingPathComponent("CatioSounds").path)
        let urls = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        precondition(urls.count == 14)
        var lib = CatioSoundLibrary(directory: dir, bundledSleep: nil)
        func check(_ player: AVAudioPlayer?, _ name: String, rate: Double) throws {
            let file = try Data(contentsOf: dir.appendingPathComponent(name + ".wav"))
            guard let player, let audio = player.data else { preconditionFailure("Missing " + name) }
            precondition(audio.dropFirst(44).elementsEqual(file.dropFirst(44)), "Fallback for " + name)
            precondition(abs(player.format.sampleRate - 48000 * rate) < 1)
        }
        for rate in [0.88, 1.0, 1.06] {
            for clip in CatioAudio.Voice.Clip.allCases {
                var voice: AVAudioPlayer?
                lib.startVoice(.init(clip: clip, rate: rate)) { voice = $0; return true }
                try check(voice, clip.rawValue, rate: rate)
            }
            for cue in CatioAudio.Cue.allCases where cue != .meow {
                try check(lib.actionPlayer(for: cue, rate: rate), "web-" + cue.webName, rate: rate)
            }
            try check(lib.sleepPlayer(rate: rate), "sleep", rate: rate)
        }
        print("PASS 14 packaged sounds, three pitch profiles, both paws, no fallback")
    }

    @MainActor static func main() throws {
        if CommandLine.arguments.count == 3 && CommandLine.arguments[2].hasSuffix(".app") {
            try verifyPack(URL(fileURLWithPath: CommandLine.arguments[2]))
            return
        }
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let fixtures = folder.deletingLastPathComponent().appendingPathComponent("AudioFixtures", isDirectory: true)
        try checkLocalSounds(in: fixtures)
        try checkVoices(in: fixtures)
        try checkSleep(in: fixtures)
        try checkActions(in: fixtures)
        checkRotation()
        // Original Mac Foley measurements, with tolerance for the independent
        // synthesis. Fall uses a non-musical tail and its own level target.
        let targets: [CatioAudio.Cue: (frames: Int, dB: Double)] = [
            .left: (1200, -19.27), .right: (1500, -20.33), .roll: (13200, -16.38),
            .meow: (16800, -12.13), .purr: (45600, -22.48), .fall: (45600, -19.0),
            .both: (5520, -22.66), .rub: (9600, -23.49), .drop: (5520, -29.30)
        ]
        precondition(targets.count == CatioAudio.Cue.allCases.count)
        for cue in CatioAudio.Cue.allCases {
            let url = folder.appendingPathComponent(cue.rawValue + ".wav")
            let wav = cue.wav()
            try wav.write(to: url)
            let file = try AVAudioFile(forReading: url)
            let pcm = cue.samples()
            precondition(file.length == pcm.count && file.processingFormat.sampleRate == 24000)
            precondition(file.processingFormat.channelCount == 1 && wav.count == pcm.count * 2 + 44)
            let peak = pcm.map { abs(Int($0)) }.max()!
            let rms = sqrt(pcm.reduce(0.0) { $0 + Double($1)*Double($1) } / Double(pcm.count))
            precondition(peak < 24000 && rms > 300 && pcm.first == 0 && pcm.last == 0)
            let target = targets[cue]!
            let level = 20 * log10(rms / 32768)
            precondition(pcm.count == target.frames && abs(level - target.dB) < 1)
            // Detect a return to the old noisy roll or high-frequency purr.
            if cue == .roll || cue == .purr {
                let steps = zip(pcm, pcm.dropFirst()).reduce(0.0) { sum, pair in
                    let difference = Double(pair.0) - Double(pair.1)
                    return sum + difference * difference
                }
                precondition(sqrt(steps / Double(pcm.count)) < rms * 0.18)
            }
            print("PASS", cue.rawValue, "frames", file.length, "peak", peak,
                  "dB RMS", String(format: "%.2f", level))
        }
        typealias Cue = CatioAudio.Cue
        typealias Command = CatioAudio.Command
        var events = [Command]()
        let audio = CatioAudio(random: { 0.5 }) { events.append($0) }
        var state = PointerState()
        var now = 0.0
        func expect(_ wanted: [Command], line: Int = #line) {
            precondition(events == wanted, "line \(line) expected \(wanted), got \(events)")
            events.removeAll()
        }
        func tick(_ count: Int = 1, x: Double = 0, buttons: Int = 0, clicks: Int = 0,
                  roll: Bool = false, volume: Bool = false) {
            for _ in 0..<count {
                now += 1.0/60
                state.update(delta: CGPoint(x: x, y: 0), dt: 1.0/60, buttons: buttons,
                             clicks: clicks, scroll: roll, volume: volume, wheelDelta: roll ? 12 : 0)
                audio.frame(state, now: now)
            }
        }
        func preview(_ act: Act) {
            state.start(act, preview: true)
            now += 0.1
            audio.frame(state, now: now, preview: true)
        }
        func enable(_ on: Bool) { audio.configure(enabled: on, volume: 0.5) }

        // A muted launch must not wake the audio device. Cancellation must
        // work even if no sound has played since the warmup was queued.
        let warmup = CatioAudio(random: { 0.5 }) { events.append($0) }
        warmup.configure(enabled: false, volume: 0.5)
        warmup.configure(enabled: true, volume: 0)
        expect([])
        warmup.configure(enabled: true, volume: 0.5)
        warmup.configure(enabled: true, volume: 0.8)
        expect([.prepareTaps(pat: 1, pats: 1)])
        warmup.configure(enabled: false, volume: 0.8)
        warmup.stop()
        expect([.stop])
        warmup.configure(enabled: true, volume: 0.8)
        expect([])
        print("PASS muted launch, one preload, cancellation before first play, no repeated warmups")

        enable(true)
        expect([.prepareTaps(pat: 1, pats: 1)])
        tick(1, buttons: 1, clicks: 1)
        tick(60, buttons: 1)
        tick()
        tick(1, clicks: 1)
        tick(15)
        tick(1, clicks: 2)
        tick(15)
        tick(1, clicks: 4)
        tick(45)
        expect([.play(.left,0.5),.play(.left,0.5),.play(.right,0.5),.play(.both,0.5)])
        tick(1, clicks: 1)
        tick(12)
        precondition(state.act == .left && state.age > state.act.duration*0.44)
        tick(1, buttons: 1)
        expect([.play(.left,0.5)])
        tick(1, buttons: 1, clicks: 1)
        tick(60)
        expect([.play(.left,0.5)])
        print("PASS press mask arriving a frame before the counter does not sound twice")
        tick(1, buttons: 1, clicks: 1)
        tick(30, x: 8, buttons: 1)
        tick(60, buttons: 1)
        tick(60)
        expect([.play(.rub,0.5), .play(.drop,0.5)])
        tick(1, roll: true)
        let rollingAt = now
        tick(239, roll: true)
        for _ in 0..<100 where state.act == .roll { tick() }
        expect([.loop(.init(now: rollingAt, rate: 1, kind: .roll),0.5), .fade(.roll, now)])
        print("PASS held, repeated, right and both paws, moving drag and held drag, release, continuous scroll")

        for action in [Act.stretch, .yarn] {
            preview(action)
            tick(50)
            preview(.idle)
            expect([.play(.rub,0.5), .play(.drop,0.5)])
        }
        for action in [Act.lie, .walk, .run, .sit, .wake, .load] {
            preview(action)
            tick(50)
            preview(.idle)
            expect([])
        }
        preview(.sleep)
        let previewStart = now
        tick(50)
        preview(.idle)
        expect([.loop(.init(now: previewStart, rate: 1.06),0.5), .fade(.sleep, now)])
        for _ in 0..<600 where state.act != .sleep { tick() }
        precondition(state.act == .sleep)
        let sleepStart = now
        tick(2000)
        tick(1, x: 12)
        precondition(state.act != .sleep)
        expect([.loop(.init(now: sleepStart, rate: 1.06),0.5)])
        print("PASS quiet lie, sleep preview, natural sleep without retrigger across 33s, wake")

        for (action, cue) in [(Act.roll, Cue.roll), (.purr,.purr), (.spin,.fall)] {
            preview(action)
            let began = now
            for i in 0..<180 {
                now += 1.0/60
                state.age = Double(i%30) / 60
                audio.frame(state, now: now)
            }
            enable(false)
            enable(true)
            tick(4)
            audio.stop()
            preview(.idle)
            if cue == .fall { expect([.play(.fall,0.5), .stop]) }
            else {
                let kind: CatioAudio.Loop.Kind = action == .roll ? .roll : .purr
                expect([.loop(.init(now: began, rate: kind == .roll ? 1 : 1.06, kind: kind),0.5), .stop])
            }
        }
        preview(.roll)
        let firstRoll = now
        preview(.idle)
        let stopRoll = now
        preview(.roll)
        let nextRoll = now
        tick(35)
        preview(.roll)
        expect([.loop(.init(now: firstRoll, rate: 1, kind: .roll),0.5), .fade(.roll,stopRoll),
                .loop(.init(now: nextRoll, rate: 1, kind: .roll),0.5)])
        print("PASS loops and fall, no replay on age wrap or resume, fast re-entry")
        // As in the Mac app, a volume key can interrupt the rolling animation.
        let volumeAt = now + 1.0/60
        for _ in 0..<4 {
            tick(1, volume: true)
            tick(14)
        }
        expect([.fade(.roll,volumeAt), .voice(.init(clip: .meow3, rate: 1.06),0.5), .voice(.init(clip: .meow1, rate: 1.06),0.5)])
        print("PASS volume key interrupts roll, louder autorepeat grouped at 700 ms")

        audio.stop()
        expect([.stop])
        state = PointerState()
        enable(false)
        tick(1, buttons: 1, clicks: 1)
        tick(10, x: 8, buttons: 1)
        precondition(state.isDragging)
        enable(true)
        tick(30, buttons: 1)
        tick(5)
        expect([])
        tick(1, buttons: 1, clicks: 1)
        tick(10, x: 8, buttons: 1)
        audio.stop()
        tick(45, buttons: 1)
        tick(10)
        expect([.play(.rub,0.5), .stop])
        print("PASS live drag begun muted or interrupted, no replay on resume or on release")
        let prefs = CursorSettings(defaults: nil)
        let controller = CursorDelegate(settings: prefs, pointer: SystemPointer(backend: TestPointer()), audio: audio)
        controller.configureMenu()
        preview(.purr)
        prefs.soundEnabled = false
        controller.menuWillOpen(controller.menu)
        prefs.soundEnabled = true
        expect([.loop(.init(now: now, rate: 1.06, kind: .purr),0.5), .stop])
        controller.menuDidClose(controller.menu)
        prefs.soundVolume = 0.76
        prefs.volumeEditingChanged(false)
        expect([.voice(.init(clip: .meow3, rate: 1.06),0.5), .volume(0.76)])
        controller.foregroundChanged()
        expect([.stop])
        prefs.volumeEditingChanged(false)
        prefs.enabled = false
        prefs.volumeEditingChanged(false)
        prefs.enabled = true
        expect([.voice(.init(clip: .meow1, rate: 1.06),0.76), .stop])
        prefs.style = .doubao
        prefs.soundVolume = 0.30
        prefs.soundVolume = 0.45
        prefs.volumeEditingChanged(false)
        expect([.voice(.init(clip: .mew2, rate: 0.88),0.45)])
        audio.stop()
        prefs.style = .tiaotiao
        prefs.soundVolume = 0.76
        prefs.volumeEditingChanged(false)
        audio.stop()
        expect([.stop, .voice(.init(clip: .meow3, rate: 1),0.76), .stop])
        preview(.purr)
        let purrAt = now
        controller.workspaceChanged(Notification(name: NSWorkspace.willSleepNotification))
        controller.workspaceChanged(Notification(name: NSWorkspace.screensDidSleepNotification))
        controller.workspaceChanged(Notification(name: NSWorkspace.didWakeNotification))
        prefs.volumeEditingChanged(false)
        controller.workspaceChanged(Notification(name: NSWorkspace.screensDidWakeNotification))
        tick(10)
        expect([.loop(.init(now: purrAt, rate: 1.06, kind: .purr),0.76), .stop])
        preview(.roll)
        controller.foregroundChanged()
        expect([.loop(.init(now: now, rate: 1, kind: .roll),0.76), .stop])
        preview(.sleep)
        let beforePause = now
        prefs.enabled = false
        prefs.enabled = true
        tick(3)
        expect([.loop(.init(now: beforePause, rate: 1.06),0.76), .stop])
        preview(.idle)
        preview(.sleep)
        let beforeExit = now
        controller.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        expect([.loop(.init(now: beforeExit, rate: 1.06),0.76), .stop])
        print("PASS menu, preview, gain, pause, switch, overlapping workspace sleep and display sleep, terminate")
        print("PASS mock backend only, no system playback")
    }
}
