import AppKit
import Metal
import simd

private extension InkFrame {
    init(withoutImpact frame: InkFrame) {
        var pose = frame.rows
        pose[4].w = -1 // No floor impression or rays. Keep the paw strike and all joints.
        rows = pose
    }
}

// Standalone offscreen regression. Build with the same core sources as
// macOS/build.sh test, substituting this file for macOS/Tests/*.swift.
@main struct RearView {
    // A white outline may run between the tail and the flank, but it
    // must not form an enclosed island during a near-north paw strike.
    static func hasIsland(_ bgra: [UInt8], side: Int) -> Bool {
        var open = (0..<(side * side)).map { i in
            bgra[4*i+3] < 240 || bgra[4*i+1] > 226
        }
        var stack = [Int]()
        func visit(_ i: Int) {
            if open[i] {
                open[i] = false
                stack.append(i)
            }
        }
        for i in 0..<side {
            visit(i)
            visit(side * (side-1) + i)
            visit(side * i)
            visit(side * i + side-1)
        }
        while let i = stack.popLast() {
            if i % side > 0 { visit(i-1) }
            if i % side < side-1 { visit(i+1) }
            if i >= side { visit(i-side) }
            if i < side * (side-1) { visit(i+side) }
        }
        return open.contains(true)
    }

    static func main() throws {
        let renderer = try InkRenderer()
        let side = 160
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .renderTarget
        let texture = renderer.device.makeTexture(descriptor: descriptor)!
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        var failures = 0
        for style in [CatioStyle.doubao, .tiaotiao] {
            var count = 0, gaps = 0, pillars = 0, worstStep = 0
            for degrees in 0..<360 {
                let angle = Double(degrees) * .pi / 180
                var cat = CatMotion()
                cat.heading = angle
                cat.tailHeading = angle
                cat.tailSide = sin(angle) > 0 ? -1 : 1
                func sample(_ action: Act, _ age: Double, _ pose: CatMotion) throws {
                    try autoreleasepool {
                        let frame = InkFrame(desktop: pose, action: action, age: age, time: age).styled(style)
                        let command = try renderer.encode(frame, target: texture, size: [160,160], origin: [80,126])
                        command.commit()
                        command.waitUntilCompleted()
                        precondition(command.error == nil)
                        texture.getBytes(&pixels, bytesPerRow: 4 * side,
                                         from: MTLRegionMake2D(0,0,side,side), mipmapLevel: 0)
                        let head = SIMD2(frame.rows[2].x, frame.rows[2].y)
                        let chest = SIMD2(frame.rows[1].x, frame.rows[1].y)
                        func offset(_ point: SIMD2<Float>) -> Int {
                            let x = Int(point.x + 80), y = Int(point.y + 126)
                            precondition((0..<side).contains(x) && (0..<side).contains(y))
                            return (y * side + x) * 4
                        }
                        // A narrow strip from the skull to the shoulder must
                        // contain coat, not transparent pixels or white edging.
                        var hole = false
                        for n in 0...60 {
                            let center = head + (chest - head) * (Float(n) / 60)
                            for dx in [-3, 0, 3] {
                                let i = offset(center + SIMD2(Float(dx), 0))
                                if pixels[i+3] < 250 || min(pixels[i], pixels[i+1], pixels[i+2]) >= 248 {
                                    hole = true
                                }
                            }
                        }
                        if hole {
                            if gaps < 3 { print("Gap", style, degrees, action, age) }
                            gaps += 1
                        }
                        // Away from eyes, ear roots and the loading spinner, a
                        // hard horizontal color step marks a neck or tail leak.
                        if cos(angle) < -0.80 {
                            var step = 0
                            for dy in [0, 3, 6] {
                                let start = offset(head + SIMD2(-18, Float(dy)))
                                for x in 1...36 {
                                    let i = start + 4*x
                                    for c in 0..<3 {
                                        step = max(step, abs(Int(pixels[i+c])-Int(pixels[i+c-4])))
                                    }
                                }
                            }
                            worstStep = max(worstStep, step)
                            if step > 30 {
                                if pillars < 3 { print("Hard edge", style, degrees, action, age, step) }
                                pillars += 1
                            }
                        }
                        count += 1
                    }
                }
                try sample(.idle, 0.2, cat)
                for t in [0.16, 0.26, 0.56] { try sample(.sit, t, cat) }
                try sample(.load, 0.84, cat)
                for t in [0.05, 0.11] {
                    var rise = cat
                    rise.seatTime = max(0, 0.56 - 3.5 * t)
                    rise.resting = SIMD2(ease(1 - 6.5 * t), 0)
                    try sample(.idle, t, rise)
                }
                var walk = cat
                walk.stride = 1
                walk.phase = 0.6
                try sample(.walk, 0.43, walk)
            }
            print(style, count, "frames, gaps", gaps, "hard edges", pillars, "max RGB step", worstStep)
            failures += gaps + pillars
        }
        func scanTap(_ frame: InkFrame) throws -> Bool {
            let command = try renderer.encode(frame, target: texture, size: [160,160], origin: [80,120])
            command.commit()
            command.waitUntilCompleted()
            precondition(command.error == nil)
            texture.getBytes(&pixels, bytesPerRow: 4 * side,
                             from: MTLRegionMake2D(0,0,side,side), mipmapLevel: 0)
            return hasIsland(pixels, side: side)
        }
        var taps = 0, islands = 0, impactOnly = 0
        for degrees in [140.0,-140.0,145.0,-145.0,149.0,-149.0,157.5,-157.5,165.0,-165.0] {
            var state = PointerState()
            state.cat.heading = degrees * .pi / 180
            state.cat.tailHeading = state.cat.heading
            state.cat.tailSide = -tanh(6 * sin(state.cat.heading))
            for tick in 0...64 {
                let button = tick == 8 ? 1 : (tick == 50 ? 2 : 0)
                state.update(delta: .zero, dt: 1.0/60, buttons: button, clicks: button,
                             scroll: false, volume: false)
                guard (8...22).contains(tick) || tick >= 50 else { continue }
                let frame = InkFrame(desktop: state.cat, action: state.act,
                                     age: state.age, time: Double(tick) / 60).styled(.doubao)
                let original = try scanTap(frame)
                var coat = original
                if frame.rows[4].w >= 0 {
                    // Rays can create or cover a hole. Always check the entire
                    // silhouette again, even if the original frame passed.
                    coat = try scanTap(InkFrame(withoutImpact: frame))
                    if original && !coat { impactOnly += 1 }
                }
                if coat {
                    if islands < 3 { print("White island", degrees, tick) }
                    islands += 1
                }
                taps += 1
            }
        }
        print("Doubao rear taps", taps, "frames, enclosed white islands", islands, "impact only", impactOnly)
        failures += islands
        if failures > 0 { exit(1) }
    }
}
