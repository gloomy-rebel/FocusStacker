import Metal

/// Method C: every frame is split into a Laplacian pyramid, each band and the
/// low frequencies under them keep what the most active frames have there, and the
/// result is rebuilt from those. Frames are added one at a time, so memory does
/// not grow with their number and their order does not matter.
final class PyramidFusion {
    /// With fewer, the low frequencies are decided too locally and leave blotches.
    private static let maximumBands = 7
    /// Finer levels measure their own activity. Coarser ones inherit it, so that a
    /// frame only wins a wide band where it also has finer detail: the glow of a
    /// defocused subject would otherwise count as detail and leave halos.
    private static let measuredLevels = 3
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
    /// The coarsest level, below the last band: the low frequencies.
    private let residual: MTLTexture
    /// Activity of the residual and of ever smaller levels down to one pixel, so
    /// that detail reaches every part of the image.
    private var widest: [MTLTexture] = []
    private let residualSums: MTLBuffer
    private let residualBest: MTLBuffer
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
        residualBest = try metal.makeBuffer(length: width * height * float)
        widest = [try metal.makeTexture(.r32Float, width: width, height: height)]
        while width > 1 || height > 1 {
            width = (width + 1) / 2
            height = (height + 1) / 2
            widest.append(try metal.makeTexture(.r32Float, width: width, height: height))
        }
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
        try encoder.dispatch(
            "bandEnergy", width: band.activity.width, height: band.activity.height,
            textures: [band.color, coarser(than: level), band.activity])
        try session.filter(band.activity, into: band.activity, weights: window, scratch: band.scratch, encoder)
    }

    /// Measures the activity of every level and then, from the coarsest to the
    /// finest, adds to each the activity around it.
    private func spreadDetail(_ encoder: MetalContext.Encoder) throws {
        for level in noise.indices {
            try measureActivity(level: level, encoder)
        }
        for level in noise.indices {
            let activity = bands[level].activity
            // The coarsest measured level is reduced below, so threshold it first.
            try encoder.dispatch(
                "thresholdActivity", width: activity.width, height: activity.height, textures: [activity]
            ) { $0.setValue(Self.noiseMargin * noise[level], index: 0) }
        }
        let activities = bands.map(\.activity) + widest
        for level in noise.count..<activities.count {
            try reduce(activities[level - 1], into: activities[level], encoder)
        }
        for level in stride(from: activities.count - 2, through: 0, by: -1) {
            let activity = activities[level]
            try encoder.dispatch(
                "spreadActivity", width: activity.width, height: activity.height,
                textures: [activity, activities[level + 1]])
        }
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

        try spreadDetail(encoder)

        for (index, band) in bands.enumerated() {
            try encoder.dispatch(
                "accumulateBand", width: band.color.width, height: band.color.height,
                textures: [band.color, coarser(than: index), band.activity], buffers: [band.sums, band.best]
            ) { $0.setValue(Self.noiseWeight * noiseLevel(of: index), index: 2) }
        }
        try encoder.dispatch(
            "accumulateBase", width: residual.width, height: residual.height,
            textures: [residual, widest[0]], buffers: [residualSums, residualBest]
        ) { $0.setValue(Self.noiseWeight * noiseLevel(of: bands.count), index: 2) }
    }

    /// The noise of a level; those without their own take the coarsest measured.
    private func noiseLevel(of index: Int) -> Float {
        noise[min(index, noise.count - 1)]
    }

    /// For the depth map animation: records, in pairs of (activity, frame), the
    /// most active frame of every pixel. Call right after `add`.
    func trackSharpest(frame index: Int, peaks: MTLBuffer, _ encoder: MetalContext.Encoder) throws {
        try encoder.dispatch(
            "trackSharpest", width: output.width, height: output.height,
            textures: [bands[0].activity], buffers: [peaks]
        ) { $0.setValue(Int32(index), index: 1) }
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
