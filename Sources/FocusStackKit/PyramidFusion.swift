import Metal

/// Method C: every frame is split into a Laplacian pyramid, each band keeps the
/// detail of the frames that are most active there, and the result is rebuilt
/// from those bands. Frames are added one at a time, so memory does not grow with
/// their number and their order does not matter.
final class PyramidFusion {
    private static let maximumBands = 5
    /// Finer levels measure their own activity. Coarser ones inherit it, so that a
    /// frame only wins a wide band where it also has finer detail: the glow of a
    /// defocused subject would otherwise count as detail and leave halos.
    private static let measuredLevels = 3
    /// How strongly the weights favor the most active frame.
    private static let weightExponent: Float = 4
    /// Activity below this many times the noise counts as none.
    private static let noiseMargin: Float = 2
    /// Weight, relative to the noise, that every frame keeps. Where nothing stands
    /// out, the frames are averaged instead of picking the noisiest.
    private static let noiseWeight: Float = 0.5

    /// One band of the pyramid, finest first.
    private struct Band {
        /// The frame reduced to this level. While rebuilding, the result at it.
        let color: MTLTexture
        let activity: MTLTexture
        /// For smoothing the activity; `nil` uses the session's, which is full size.
        let scratch: MTLTexture?
        let sums: MTLBuffer
        let best: MTLBuffer
    }

    private let session: Session
    private var bands: [Band] = []
    /// The coarsest level, below the last band: the low frequencies, averaged.
    private let residual: MTLTexture
    private let residualSums: MTLBuffer
    /// Darkest and brightest luma of every pixel among the frames.
    private let envelope: MTLBuffer
    /// The fused image, written by `collapse`.
    let output: MTLTexture
    /// What sensor noise alone measures at each of the measured levels.
    private var noise: [Float]
    private let window: [Float]

    init(session: Session, smoothing: Int) throws {
        self.session = session
        let metal = session.metal
        var width = session.info.width, height = session.info.height
        let count = max(1, min(Self.maximumBands, Int(log2(Double(max(min(width, height), 8)) / 8))))
        let float = MemoryLayout<Float>.stride
        output = try metal.makeTexture(session.source.pixelFormat, width: width, height: height)
        envelope = try metal.makeBuffer(length: width * height * 2 * float)

        var color = session.warped
        for level in 0..<count {
            let pixels = width * height
            let isMeasured = level < Self.measuredLevels
            bands.append(Band(
                color: color,
                activity: level == 0 ? session.focus : try metal.makeTexture(.r32Float, width: width, height: height),
                scratch: level > 0 && isMeasured ? try metal.makeTexture(.r32Float, width: width, height: height) : nil,
                sums: try metal.makeBuffer(length: pixels * MemoryLayout<SIMD4<Float>>.stride),
                best: try metal.makeBuffer(length: pixels * float)))
            width = (width + 1) / 2
            height = (height + 1) / 2
            // Floats: bands are differences, and 16-bit input must survive them.
            color = try metal.makeTexture(.rgba32Float, width: width, height: height)
        }
        residual = color
        residualSums = try metal.makeBuffer(length: width * height * MemoryLayout<SIMD4<Float>>.stride)
        noise = Array(repeating: 0, count: min(count, Self.measuredLevels))
        window = Session.gaussian(sigma: 0.5 + Float(smoothing) / 8)
    }

    /// The level that follows `level`.
    private func coarser(than level: Int) -> MTLTexture {
        level + 1 < bands.count ? bands[level + 1].color : residual
    }

    private func reduce(_ fine: MTLTexture, into coarse: MTLTexture, _ encoder: MetalContext.Encoder) throws {
        try encoder.dispatch("pyramidReduce", width: coarse.width, height: coarse.height, textures: [fine, coarse])
    }

    private func buildLevels(_ encoder: MetalContext.Encoder) throws {
        for level in bands.indices {
            try reduce(bands[level].color, into: coarser(than: level), encoder)
        }
    }

    private func measureActivity(level: Int, _ encoder: MetalContext.Encoder) throws {
        let band = bands[level]
        let width = band.activity.width, height = band.activity.height
        guard level < Self.measuredLevels else {
            try reduce(bands[level - 1].activity, into: band.activity, encoder)
            return
        }
        try encoder.dispatch(
            "bandEnergy", width: width, height: height,
            textures: [band.color, coarser(than: level), band.activity])
        try session.filter(band.activity, into: band.activity, weights: window, scratch: band.scratch, encoder)
    }

    /// Samples the noise of one frame, keeping the highest seen at each level.
    func measureNoise(of frame: RasterImage) throws {
        session.upload(frame)
        try session.metal.run { encoder in
            try session.warp(.identity, encoder)
            try buildLevels(encoder)
            for level in noise.indices { try measureActivity(level: level, encoder) }
        }
        for level in noise.indices {
            noise[level] = max(noise[level], Session.floorValue(of: bands[level].activity))
        }
    }

    /// Fuses the frame that is in the session's `warped` texture.
    func add(frame index: Int, _ encoder: MetalContext.Encoder) throws {
        try buildLevels(encoder)
        try encoder.dispatch(
            "accumulateEnvelope", width: output.width, height: output.height,
            textures: [session.warped], buffers: [envelope]
        ) { $0.setValue(Int32(index), index: 1) }

        for (level, band) in bands.enumerated() {
            try measureActivity(level: level, encoder)
            let floor = noise[min(level, noise.count - 1)]
            try encoder.dispatch(
                "accumulateBand", width: band.color.width, height: band.color.height,
                textures: [band.color, coarser(than: level), band.activity], buffers: [band.sums, band.best]
            ) { compute in
                compute.setValue(SIMD2(Self.noiseMargin * floor, Self.noiseWeight * floor), index: 2)
                compute.setValue(Self.weightExponent, index: 3)
            }
        }
        try encoder.dispatch(
            "accumulateBase", width: residual.width, height: residual.height,
            textures: [residual], buffers: [residualSums])
    }

    /// For the depth map animation: records, in pairs of (activity, frame), the
    /// most active frame of every pixel. Call right after `add`.
    func trackSharpest(frame index: Int, peaks: MTLBuffer, _ encoder: MetalContext.Encoder) throws {
        // Levels that a tiny image does not have contribute nothing.
        func activity(_ level: Int) -> MTLTexture { bands[min(level, bands.count - 1)].activity }
        func threshold(_ level: Int) -> Float {
            level < noise.count ? Self.noiseMargin * noise[level] : .greatestFiniteMagnitude
        }
        try encoder.dispatch(
            "trackSharpest", width: output.width, height: output.height,
            textures: [activity(0), activity(1), activity(2)], buffers: [peaks]
        ) { compute in
            compute.setValue(SIMD3(threshold(0), threshold(1), threshold(2)), index: 1)
            compute.setValue(Int32(index), index: 2)
        }
    }

    /// Activity of the finest level below which the animation shows nothing.
    var minimumFocus: Float { 0.25 * noise[0] }

    /// Rebuilds the image of the frames added so far into `output`. It only reads
    /// what has been accumulated, so more frames can be added afterwards.
    func collapse(_ encoder: MetalContext.Encoder) throws {
        try encoder.dispatch(
            "resolveSums", width: residual.width, height: residual.height,
            textures: [residual], buffers: [residualSums])
        // `resolveSums` clamps to 0...1, which an average of frames already is.
        for level in stride(from: bands.count - 1, through: 1, by: -1) {
            let target = bands[level].color
            try encoder.dispatch(
                "collapseBand", width: target.width, height: target.height,
                textures: [coarser(than: level), target], buffers: [bands[level].sums])
        }
        try encoder.dispatch(
            "collapseFinest", width: output.width, height: output.height,
            textures: [coarser(than: 0), output], buffers: [bands[0].sums, envelope])
    }
}
