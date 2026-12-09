import Foundation
import Metal

/// For every pixel of a result, the frame it mostly comes from, as an index into
/// the frames in the order they were stacked.
public struct SourceMap: Sendable {
    public let width: Int
    public let height: Int
    public let frameCount: Int
    /// One little-endian UInt16 per pixel.
    public let data: Data

    public init(width: Int, height: Int, frameCount: Int, data: Data) {
        precondition(data.count == width * height * 2)
        self.width = width
        self.height = height
        self.frameCount = frameCount
        self.data = data
    }

    public func index(x: Int, y: Int) -> Int {
        guard x >= 0, y >= 0, x < width, y < height else { return 0 }
        return data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: (y * width + x) * 2, as: UInt16.self)) }
    }

    func cropped(x: Int, y: Int, width newWidth: Int, height newHeight: Int) -> SourceMap {
        if x == 0 && y == 0 && newWidth == width && newHeight == height { return self }
        var output = Data(count: newWidth * newHeight * 2)
        output.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                for row in 0..<newHeight {
                    destination.baseAddress!.advanced(by: row * newWidth * 2).copyMemory(
                        from: source.baseAddress!.advanced(by: ((y + row) * width + x) * 2), byteCount: newWidth * 2)
                }
            }
        }
        return SourceMap(width: newWidth, height: newHeight, frameCount: frameCount, data: output)
    }
}

extension Session {
    private func read(_ texture: MTLTexture, frameCount: Int) -> SourceMap {
        let w = texture.width, h = texture.height
        var data = Data(count: w * h * 2)
        data.withUnsafeMutableBytes {
            texture.getBytes($0.baseAddress!, bytesPerRow: w * 2, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        }
        return SourceMap(width: w, height: h, frameCount: frameCount, data: data)
    }

    /// Methods A and B: the frame of the peak where the average rules, the one the
    /// depth map points at elsewhere.
    func sourceMap(depth: MTLTexture, coverage: MTLTexture, peaks: MTLBuffer, frameCount: Int) throws -> SourceMap {
        let output = try metal.makeTexture(.r16Uint, width: info.width, height: info.height)
        try metal.run { encoder in
            try encoder.dispatch(
                "sourceFromDepth", width: info.width, height: info.height,
                textures: [depth, coverage, output], buffers: [peaks]
            ) { $0.setValue(Int32(frameCount), index: 1) }
        }
        return read(output, frameCount: frameCount)
    }

    /// Method C: the frame with the most detail, smoothed with a median.
    func sourceMap(sharpest peaks: MTLBuffer, frameCount: Int) throws -> SourceMap {
        let output = try metal.makeTexture(.r16Uint, width: info.width, height: info.height)
        try metal.run { encoder in
            try encoder.dispatch(
                "sourceFromSharpest", width: info.width, height: info.height,
                textures: [output], buffers: [peaks])
        }
        return read(output, frameCount: frameCount)
    }
}
