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
    private let info: PNG.Info
    private let target: MTLTexture
    /// Same layout as `Reduction` in the shaders.
    private let reduction: (SIMD2<Float>, SIMD2<Float>)

    init(metal: MetalContext, info: PNG.Info, area: (x: Int, y: Int, width: Int, height: Int)) throws {
        self.metal = metal
        self.info = info
        let scale = max(1, Float(max(area.width, area.height)) / Float(StackPreview.maximumSide))
        target = try metal.makeTexture(
            .rgba8Unorm,
            width: max(1, Int(Float(area.width) / scale)),
            height: max(1, Int(Float(area.height) / scale)))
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
                textures: [target], buffers: [peaks]
            ) { compute in
                compute.setValue(reduction, index: 1)
                compute.setValue(SIMD2(UInt32(floatsPerPixel), UInt32(info.width)), index: 2)
                compute.setValue(SIMD2(minimumFocus, Float(frameCount - 1)), index: 3)
            }
        }
        return readBack()
    }

    /// A finished depth map, with the same shades.
    func depthImage(of depth: MTLTexture, frameCount: Int) throws -> RasterImage {
        try metal.run { encoder in
            try encoder.dispatch(
                "previewDepth", width: target.width, height: target.height, textures: [depth, target]
            ) { compute in
                compute.setValue(reduction, index: 0)
                compute.setValue(Float(frameCount - 1), index: 1)
            }
        }
        return readBack()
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
