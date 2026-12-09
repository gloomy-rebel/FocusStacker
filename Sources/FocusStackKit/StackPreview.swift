import Metal

/// What a preview shows next to the frame being added.
public enum PreviewStyle: String, CaseIterable, Sendable {
    /// The sharpest frame of every pixel, as a gray shade.
    case depthMap
    /// The image being built.
    case composite
}

/// Thumbnails of a run, for showing it as it happens.
public struct StackPreview: Sendable {
    /// Longest side of the thumbnails.
    public static let maximumSide = 1600

    public let stage: StackProgress.Stage
    public let frameIndex: Int
    /// The frame being added, already aligned (as read from disk while aligning).
    public let frame: RasterImage
    /// The depth map or the result built so far, according to the style.
    /// `nil` while aligning.
    public let canvas: RasterImage?
}

/// Reduces an area of full size textures and accumulators to thumbnails on the GPU.
final class Previewer {
    private let metal: MetalContext
    private let info: ImageFile.Info
    private let target: MTLTexture
    /// Same size as `target`: the (depth, coverage) pairs that become its grays.
    private let depths: MTLTexture
    /// Same layout as `Reduction` in the shaders.
    private let reduction: (SIMD2<Float>, SIMD2<Float>)

    init(metal: MetalContext, info: ImageFile.Info, area: (x: Int, y: Int, width: Int, height: Int)) throws {
        self.metal = metal
        self.info = info
        let scale = max(1, Float(max(area.width, area.height)) / Float(StackPreview.maximumSide))
        target = try metal.makeTexture(
            .rgba8Unorm,
            width: max(1, Int(Float(area.width) / scale)),
            height: max(1, Int(Float(area.height) / scale)))
        depths = try metal.makeTexture(.rg32Float, width: target.width, height: target.height)
        reduction = (
            SIMD2(Float(area.x), Float(area.y)),
            SIMD2(Float(area.width) / Float(target.width), Float(area.height) / Float(target.height)))
    }

    func image(of source: MTLTexture) throws -> RasterImage {
        try metal.run { encoder in
            try encoder.dispatch(
                "previewTexture", width: target.width, height: target.height, textures: [source, target]
            ) { $0.setValue(reduction, index: 0) }
        }
        return readBack()
    }

    /// The weighted colors accumulated in `sums`. Pixels whose weight does not
    /// reach `minimumWeight` yet are taken from `fallback`.
    func image(ofSums sums: MTLBuffer, fallback: MTLTexture, minimumWeight: Float) throws -> RasterImage {
        try metal.run { encoder in
            try encoder.dispatch(
                "previewSums", width: target.width, height: target.height,
                textures: [fallback, target], buffers: [sums]
            ) { compute in
                compute.setValue(reduction, index: 1)
                compute.setValue(minimumWeight, index: 2)
            }
        }
        return readBack()
    }

    /// The depth map being found. `peaks` holds, every `floatsPerPixel` values,
    /// a pixel's best focus and the frame that reached it; pixels whose focus
    /// does not exceed `minimumFocus` are left black.
    func depthImage(ofPeaks peaks: MTLBuffer, floatsPerPixel: Int,
                    frameCount: Int, minimumFocus: Float) throws -> RasterImage {
        try metal.run { encoder in
            try encoder.dispatch(
                "previewPeaks", width: target.width, height: target.height,
                textures: [depths], buffers: [peaks]
            ) { compute in
                compute.setValue(reduction, index: 1)
                compute.setValue(SIMD2(UInt32(floatsPerPixel), UInt32(info.width)), index: 2)
                compute.setValue(minimumFocus, index: 3)
            }
        }
        return shadedDepths(frameCount: frameCount)
    }

    /// A finished depth map, with the same shades.
    func depthImage(of depth: MTLTexture, frameCount: Int) throws -> RasterImage {
        try metal.run { encoder in
            try encoder.dispatch(
                "previewDepth", width: target.width, height: target.height, textures: [depth, depths]
            ) { $0.setValue(reduction, index: 0) }
        }
        return shadedDepths(frameCount: frameCount)
    }

    /// The darkest gray of a depth, well apart from the black of "nothing found".
    private static let darkest: Float = 0.2

    /// Grays for (depth, coverage) samples. The depths present share the scale in
    /// proportion to the area they cover, so that even close ones can be told
    /// apart: the earliest is dark gray, the latest white. Coverage fades a pixel
    /// towards black.
    static func grays(of samples: [SIMD2<Float>], lastDepth: Float) -> [UInt8] {
        let bins = 1024
        let scale = Float(bins - 1) / max(lastDepth, 1)
        func bin(_ depth: Float) -> Int { min(max(Int((depth * scale).rounded()), 0), bins - 1) }
        var area = [Float](repeating: 0, count: bins)
        for sample in samples where sample.y > 0 { area[bin(sample.x)] += sample.y }

        // Where each depth falls among all of them, counting half of its own area.
        var position = [Float](repeating: 0, count: bins)
        var below: Float = 0
        for i in 0..<bins {
            position[i] = below + area[i] / 2
            below += area[i]
        }
        guard let first = area.firstIndex(where: { $0 > 0 }),
              let last = area.lastIndex(where: { $0 > 0 }) else {
            return [UInt8](repeating: 0, count: samples.count)
        }
        let span = position[last] - position[first]
        let shades = position.map { value in
            span > 0 ? darkest + (1 - darkest) * min(max((value - position[first]) / span, 0), 1) : 1
        }
        return samples.map { UInt8((shades[bin($0.x)] * min($0.y, 1) * 255).rounded()) }
    }

    private func shadedDepths(frameCount: Int) -> RasterImage {
        let width = depths.width, height = depths.height
        var samples = [SIMD2<Float>](repeating: .zero, count: width * height)
        samples.withUnsafeMutableBytes { bytes in
            depths.getBytes(bytes.baseAddress!, bytesPerRow: width * MemoryLayout<SIMD2<Float>>.stride,
                            from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        var data = Data(count: width * height * 4)
        data.withUnsafeMutableBytes { bytes in
            for (i, gray) in Self.grays(of: samples, lastDepth: Float(frameCount - 1)).enumerated() {
                bytes[4 * i] = gray
                bytes[4 * i + 1] = gray
                bytes[4 * i + 2] = gray
                bytes[4 * i + 3] = 255
            }
        }
        return RasterImage(width: width, height: height, bitsPerComponent: 8,
                           channels: 4, colorSpace: info.colorSpace, data: data)
    }

    private func readBack() -> RasterImage {
        let width = target.width, height = target.height
        var data = Data(count: width * height * 4)
        data.withUnsafeMutableBytes { bytes in
            target.getBytes(bytes.baseAddress!, bytesPerRow: width * 4,
                            from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        return RasterImage(width: width, height: height, bitsPerComponent: 8,
                           channels: 4, colorSpace: info.colorSpace, data: data)
    }
}
