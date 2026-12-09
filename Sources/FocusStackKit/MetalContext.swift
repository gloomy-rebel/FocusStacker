import Foundation
import Metal

/// Device, command queue and compiled kernels.
final class MetalContext {
    let device: MTLDevice
    let queue: MTLCommandQueue
    private let library: MTLLibrary
    private var pipelines: [String: MTLComputePipelineState] = [:]
    private let lock = NSLock()

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw StackError.metal(localized("no GPU is available", "no hay una GPU disponible"))
        }
        self.device = device
        self.queue = queue
        do {
            library = try device.makeLibrary(source: metalSource + retouchSource, options: nil)
        } catch {
            throw StackError.metal(error.localizedDescription)
        }
    }

    func pipeline(_ name: String) throws -> MTLComputePipelineState {
        lock.lock()
        defer { lock.unlock() }
        if let existing = pipelines[name] { return existing }
        guard let function = library.makeFunction(name: name) else {
            throw StackError.metal(localized("missing kernel \(name)", "falta el kernel \(name)"))
        }
        let state = try device.makeComputePipelineState(function: function)
        pipelines[name] = state
        return state
    }

    func makeTexture(_ format: MTLPixelFormat, width: Int, height: Int) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: width, height: height, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw StackError.metal(localized("not enough GPU memory", "memoria de GPU insuficiente"))
        }
        return texture
    }

    /// A zero-filled buffer.
    func makeBuffer(length: Int) throws -> MTLBuffer {
        guard let buffer = device.makeBuffer(length: length, options: .storageModeShared) else {
            throw StackError.metal(localized("not enough GPU memory", "memoria de GPU insuficiente"))
        }
        memset(buffer.contents(), 0, length)
        return buffer
    }

    /// Encodes the kernels issued by `body` into one command buffer and waits for it.
    func run(_ body: (Encoder) throws -> Void) throws {
        try autoreleasepool {
            guard let commands = queue.makeCommandBuffer(),
                  let encoder = commands.makeComputeCommandEncoder() else {
                throw StackError.metal(localized("could not create the command buffer", "no se pudo crear el búfer de comandos"))
            }
            do {
                try body(Encoder(context: self, encoder: encoder))
            } catch {
                encoder.endEncoding()
                throw error
            }
            encoder.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            if let error = commands.error { throw StackError.metal(error.localizedDescription) }
        }
    }

    struct Encoder {
        let context: MetalContext
        let encoder: MTLComputeCommandEncoder

        /// Runs `kernel` once per pixel of a `width`×`height` grid.
        func dispatch(
            _ kernel: String, width: Int, height: Int,
            textures: [MTLTexture] = [], buffers: [MTLBuffer] = [],
            bytes: (MTLComputeCommandEncoder) -> Void = { _ in }
        ) throws {
            let pipeline = try context.pipeline(kernel)
            encoder.setComputePipelineState(pipeline)
            for (index, texture) in textures.enumerated() { encoder.setTexture(texture, index: index) }
            for (index, buffer) in buffers.enumerated() { encoder.setBuffer(buffer, offset: 0, index: index) }
            bytes(encoder)
            let w = pipeline.threadExecutionWidth
            let h = max(1, pipeline.maxTotalThreadsPerThreadgroup / w)
            encoder.dispatchThreads(
                MTLSize(width: width, height: height, depth: 1),
                threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
        }
    }
}

extension MTLComputeCommandEncoder {
    func setValue<T: BitwiseCopyable>(_ value: T, index: Int) {
        var copy = value
        setBytes(&copy, length: MemoryLayout<T>.stride, index: index)
    }
}
