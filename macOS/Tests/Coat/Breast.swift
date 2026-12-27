import AppKit
import Metal
import simd

// Run independently using the same sources as RearView.swift.
@main struct Breast {
    static func main() throws {
        let renderer = try InkRenderer()
        let side = 160
        let spec = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
        spec.usage = .renderTarget
        spec.storageMode = .shared
        let texture = renderer.device.makeTexture(descriptor: spec)!
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        var count = 0, leaks = 0, rear = 0, seated = 0, lowering = 0
        let stages: [(Act, Int)] = [(.sit, 12), (.lie, 31), (.sleep, 6), (.wake, 41)]
        for deg in stride(from: -180, to: 180, by: 15) {
            var cat = CatMotion()
            cat.heading = Double(deg) * .pi / 180
            cat.tailHeading = cat.heading
            cat.tailSide = -tanh(6 * sin(cat.heading))
            for (act, last) in stages {
                for tick in 0...last {
                    try autoreleasepool {
                        let age = act.duration * Double(tick) / Double(last)
                        let frame = InkFrame(desktop: cat, action: act, age: age, time: age).styled(.doubao)
                        let head = frame.rows[2], face = frame.rows[3]
                        let low = max(0, -frame.rows[4].z)
                        let command = try renderer.encode(frame, target: texture, size: [160,160], origin: [80,122])
                        command.commit()
                        command.waitUntilCompleted()
                        precondition(command.error == nil)
                        texture.getBytes(&pixels, bytesPerRow: 4*side, from: MTLRegionMake2D(0,0,side,side), mipmapLevel: 0)
                        var bib = 0, cheek = 0
                        for y in max(1, Int(head.y+122)-3)...min(side-2, Int(head.y+122)+35) {
                            for x in max(1, Int(head.x+80)-29)...min(side-2, Int(head.x+80)+29) {
                                let i = (y*side + x)*4
                                let b = pixels[i], g = pixels[i+1], r = pixels[i+2]
                                // Distinguish cream fur from the gold eyes, white outline and cinnamon coat.
                                guard r > 216, g > 150, b > 90, Int(r)-Int(b) > 38 else { continue }
                                // An antialiased boundary against the white outline can
                                // have the same RGB as cream. Sample only the interior.
                                if [-4,4,-4*side,4*side].contains(where: {
                                    pixels[i+$0] > 205 || pixels[i+$0+3] < 245
                                }) { continue }
                                let dx = Float(x)-79.5-head.x, dy = Float(y)-121.5-head.y
                                let u = (dx*face.w + dy*face.z)/0.93
                                let v = (dy*face.w - dx*face.z)/0.93
                                guard v > 10 else { continue }
                                bib += 1
                                // Stay inside the rounded lower cheek. The standing profile
                                // has a distinct cream chin of its own.
                                if abs(face.x) < 0.84 && u*u/400 + (v-1.7)*(v-1.7)/289 < 1 {
                                    cheek += 1
                                }
                            }
                        }
                        if low >= 0.5 && cheek > 0 {
                            if leaks < 3 { print("Cheek", deg, act, tick, cheek) }
                            leaks += 1
                        }
                        if abs(deg) >= 135 && head.w+low >= 0.5 && bib > 0 {
                            if rear < 3 { print("Rear", deg, act, tick, bib) }
                            rear += 1
                        }
                        if deg == 0 && act == .sit && tick == last { seated = bib }
                        if deg == 0 && act == .lie && tick == 16 { lowering = bib }
                        count += 1
                    }
                }
            }
        }
        print("Doubao", count, "frames, cream on lower cheek", leaks, "on back", rear,
              "visible chest pixels sitting", seated, "lowering", lowering)
        if leaks + rear != 0 || seated < 12 || lowering < 8 { exit(1) }
    }
}
