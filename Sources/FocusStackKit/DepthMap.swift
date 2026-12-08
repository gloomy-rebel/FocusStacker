import CoreGraphics
import Foundation
import Metal

/// Turns the per-pixel focus peaks of method B into a dense, smooth depth map.
/// Depth values are frame indices (fractional between two frames).
enum DepthMap {
    /// Confidence at which a pixel's own depth is fully trusted over its surroundings.
    private static let trust: Float = 0.15
    /// Percentile, over the image, of each pixel's lowest focus value that is
    /// taken as the level noise alone produces.
    private static let noisePercentile = 0.1

    /// Estimates the focus value that noise alone produces, from a sparse sample.
    /// A pixel's lowest value comes from its most defocused (or flat) frame.
    static func noiseFloor(of peaks: MTLBuffer, pixels: Int) -> Float {
        let stride = 8  // floats per `Peak` in the shader
        let values = peaks.contents().bindMemory(to: Float.self, capacity: pixels * stride)
        var sample: [Float] = []
        sample.reserveCapacity(pixels / 97 + 1)
        for pixel in Swift.stride(from: 0, to: pixels, by: 97) {
            let lowest = values[pixel * stride + 7]
            if lowest.isFinite { sample.append(lowest) }
        }
        guard !sample.isEmpty else { return 1e-10 }
        sample.sort()
        return max(sample[Int(Double(sample.count - 1) * noisePercentile)], 1e-10)
    }

    static func build(
        metal: MetalContext, peaks: MTLBuffer, width: Int, height: Int,
        frameCount: Int, smoothing: Int, session: Session
    ) throws -> MTLTexture {
        let floor = noiseFloor(of: peaks, pixels: width * height)

        // Pull-push pyramid of (depth * confidence, confidence).
        var levels = [try metal.makeTexture(.rg32Float, width: width, height: height)]
        let raw = try metal.makeTexture(.rg32Float, width: width, height: height)
        while levels.last!.width > 1 || levels.last!.height > 1 {
            let last = levels.last!
            levels.append(try metal.makeTexture(
                .rg32Float, width: (last.width + 1) / 2, height: (last.height + 1) / 2))
        }
        let filled: [MTLTexture] = try levels.map {
            try metal.makeTexture(.r32Float, width: $0.width, height: $0.height)
        }

        try metal.run { encoder in
            try encoder.dispatch(
                "depthFromPeaks", width: width, height: height, textures: [raw], buffers: [peaks]
            ) { $0.setValue(floor, index: 1) }
            try encoder.dispatch("medianDepth", width: width, height: height, textures: [raw, levels[0]])

            for i in 1..<levels.count {
                try encoder.dispatch(
                    "pullDepth", width: levels[i].width, height: levels[i].height,
                    textures: [levels[i - 1], levels[i]])
            }
            let top = levels.count - 1
            try encoder.dispatch(
                "seedDepth", width: levels[top].width, height: levels[top].height,
                textures: [levels[top], filled[top]]
            ) { $0.setValue(Float(frameCount - 1) / 2, index: 0) }
            for i in Swift.stride(from: top - 1, through: 0, by: -1) {
                try encoder.dispatch(
                    "pushDepth", width: levels[i].width, height: levels[i].height,
                    textures: [levels[i], filled[i + 1], filled[i]]
                ) { $0.setValue(trust, index: 0) }
            }
            if smoothing > 0 {
                try session.filter(
                    filled[0], into: filled[0], weights: Session.gaussian(sigma: Float(smoothing)), encoder)
            }
        }
        return filled[0]
    }

    /// 16-bit grayscale rendering: black is the first frame, white the last.
    static func image(from depth: MTLTexture, frameCount: Int) -> RasterImage {
        let width = depth.width, height = depth.height
        var values = [Float](repeating: 0, count: width * height)
        values.withUnsafeMutableBytes { bytes in
            depth.getBytes(bytes.baseAddress!, bytesPerRow: width * MemoryLayout<Float>.stride,
                           from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        let scale = 65535 / Float(max(frameCount - 1, 1))
        let pixels = values.map { UInt16(min(max($0 * scale, 0), 65535).rounded()) }
        return RasterImage(
            width: width, height: height, bitsPerComponent: 16, channels: 1,
            colorSpace: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!,
            data: pixels.withUnsafeBytes { Data($0) })
    }
}
