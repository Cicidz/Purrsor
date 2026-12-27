import Metal

final class InkRenderer {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    enum Failure: Error { case unavailable, encoding }
    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw Failure.unavailable
        }
        self.device = device
        self.queue = queue
        let library = try device.makeLibrary(source: inkSource, options: nil)
        let config = MTLRenderPipelineDescriptor()
        config.vertexFunction = library.makeFunction(name: "inkVertex")
        config.fragmentFunction = library.makeFunction(name: "inkFragment")
        config.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try device.makeRenderPipelineState(descriptor: config)
    }

    func encode(_ frame: InkFrame, target: MTLTexture, size: SIMD2<Float>,
                origin: SIMD2<Float>) throws -> MTLCommandBuffer {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let command = queue.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { throw Failure.encoding }
        let step = size / SIMD2(Float(target.width), Float(target.height))
        var view = SIMD4(step.x, step.y, origin.x, origin.y)
        encoder.setRenderPipelineState(pipeline)
        frame.rows.withUnsafeBytes { bytes in
            encoder.setFragmentBytes(bytes.baseAddress!, length: bytes.count, index: 0)
        }
        encoder.setFragmentBytes(&view, length: MemoryLayout.size(ofValue: view), index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return command
    }
}
