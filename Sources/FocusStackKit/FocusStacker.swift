import Foundation
import Metal
import simd

public enum StackMethod: String, CaseIterable, Sendable {
    /// Method A: every pixel is a contrast-weighted average of all frames. Where
    /// no frame has detail, it follows the depth map instead.
    case weightedAverage = "a"
    /// Method B: a map of the sharpest frame per pixel drives the composition.
    case depthMap = "b"
    /// Method C: the frames are fused band by band in a Laplacian pyramid.
    case pyramid = "c"
}

public struct StackOptions: Equatable, Sendable {
    public static let radiusRange = 1...64
    public static let smoothingRange = 0...32

    public var method: StackMethod
    /// Half size, in pixels, of the window used to measure sharpness.
    /// Method C does not use it.
    public var radius: Int
    /// How much the transitions between frames are softened. In method C, the
    /// width of the window over which detail is compared.
    public var smoothing: Int
    public var align: Bool
    /// Crop to the area covered by every aligned frame.
    public var crop: Bool

    public init(method: StackMethod = .weightedAverage, radius: Int = 8, smoothing: Int = 4,
                align: Bool = true, crop: Bool = true) {
        self.method = method
        self.radius = radius
        self.smoothing = smoothing
        self.align = align
        self.crop = crop
    }

    func validate() throws {
        guard Self.radiusRange.contains(radius) else {
            throw StackError.invalidOption(localized(
                "The radius must be between \(Self.radiusRange.lowerBound) and \(Self.radiusRange.upperBound).",
                "El radio debe estar entre \(Self.radiusRange.lowerBound) y \(Self.radiusRange.upperBound)."))
        }
        guard Self.smoothingRange.contains(smoothing) else {
            throw StackError.invalidOption(localized(
                "The smoothing must be between \(Self.smoothingRange.lowerBound) and \(Self.smoothingRange.upperBound).",
                "El suavizado debe estar entre \(Self.smoothingRange.lowerBound) y \(Self.smoothingRange.upperBound)."))
        }
    }
}

public struct StackProgress: Sendable {
    public enum Stage: Sendable {
        case sorting
        case aligning
        case stacking

        public var name: String {
            switch self {
            case .sorting: localized("Sorting", "Ordenando")
            case .aligning: localized("Aligning", "Alineando")
            case .stacking: localized("Stacking", "Apilando")
            }
        }
    }

    public let stage: Stage
    public let completed: Int
    public let total: Int
}

public struct StackResult: Sendable {
    public let image: RasterImage
    /// Grayscale depth map (method B only): black is the first frame, white the last.
    public let depthMap: RasterImage?
    /// Per-frame alignment that was applied.
    public let alignments: [FrameAlignment]
    /// Which frame each pixel of `image` mostly comes from.
    public let sourceMap: SourceMap?
    /// The part of the aligned frames that `image` shows.
    public let area: PixelArea
}

/// A rectangle of pixels.
public struct PixelArea: Equatable, Codable, Sendable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public final class FocusStacker {
    public typealias ProgressHandler = (StackProgress) -> Void
    public typealias CancellationCheck = () -> Bool
    public typealias PreviewHandler = (StackPreview) -> Void

    /// Exponent applied to the focus measure by method A.
    private static let weightExponent: Float = 4

    let metal: MetalContext

    public init() throws {
        metal = try MetalContext()
    }

    // MARK: - Focus order

    /// The same frames arranged by focus distance, for when the order they come
    /// in is not that one. `stack` and `alignment(of:)` need focus order.
    public func focusOrder(
        of frames: [URL],
        progress: ProgressHandler = { _ in },
        isCancelled: CancellationCheck = { false }
    ) throws -> [URL] {
        let series = try FrameSeries(frames)
        var signatures: [[Float]] = []
        // A few photos at a time: decoding is what takes long, and each one is large.
        let atOnce = series.readAhead > 1 ? series.readAhead : 4
        for first in stride(from: 0, to: frames.count, by: atOnce) {
            if isCancelled() { throw StackError.cancelled }
            let batch = frames[first..<min(first + atOnce, frames.count)].map { PendingFrame($0, of: series) }
            signatures += try batch.map { FocusOrder.signature(of: try $0.wait()) }
            progress(StackProgress(stage: .sorting, completed: signatures.count, total: frames.count))
        }
        return FocusOrder.order(of: signatures).map { frames[$0] }
    }

    // MARK: - Alignment

    /// Estimates, for every frame, its position and exposure relative to the middle one.
    public func alignment(
        of frames: [URL],
        progress: ProgressHandler = { _ in },
        isCancelled: CancellationCheck = { false },
        preview: PreviewHandler? = nil
    ) throws -> [FrameAlignment] {
        let series = try FrameSeries(frames)
        let info = series.info
        let thumbnails = try preview.map { _ in
            (source: try metal.makeTexture(info.colorFormat, width: info.width, height: info.height),
             previewer: try Previewer(metal: metal, info: info, area: (0, 0, info.width, info.height)))
        }
        var steps: [FrameAlignment] = []
        var previous: Pyramid?
        try forEachFrame(frames, of: series, isCancelled: isCancelled) { index, image in
            let pyramid = Pyramid(image)
            if let previous { steps.append(Registration.estimate(reference: previous, moving: pyramid)) }
            previous = pyramid
            if let preview, let thumbnails {
                thumbnails.source.upload(image)
                preview(StackPreview(stage: .aligning, frameIndex: index,
                                     frame: try thumbnails.previewer.image(of: thumbnails.source), canvas: nil))
            }
            progress(StackProgress(stage: .aligning, completed: index + 1, total: frames.count))
        }
        return Registration.normalizingExposure(Registration.chain(steps, reference: frames.count / 2))
    }

    // MARK: - Stacking

    /// Combines `frames`, given in focus order (see `focusOrder`), into one image.
    ///
    /// Pass `alignments` from an earlier `alignment(of:)` call to skip that step.
    /// With `preview`, thumbnails in the given style are delivered after every
    /// frame; the result is the same with or without them.
    public func stack(
        _ frames: [URL],
        options: StackOptions = StackOptions(),
        alignments: [FrameAlignment]? = nil,
        progress: ProgressHandler = { _ in },
        isCancelled: CancellationCheck = { false },
        previewStyle: PreviewStyle = .composite,
        preview: PreviewHandler? = nil
    ) throws -> StackResult {
        try options.validate()
        let series = try FrameSeries(frames)
        let info = series.info

        let applied: [FrameAlignment]
        if !options.align {
            applied = Array(repeating: .identity, count: frames.count)
        } else if let alignments, alignments.count == frames.count {
            applied = alignments
        } else {
            applied = try alignment(of: frames, progress: progress, isCancelled: isCancelled, preview: preview)
        }
        let area = options.crop
            ? Self.commonArea(width: info.width, height: info.height, transforms: applied.map(\.transform))
            : (x: 0, y: 0, width: info.width, height: info.height)
        let previewer = try preview.map { _ in try Previewer(metal: metal, info: info, area: area) }
        if options.method == .pyramid {
            return try stackByPyramid(
                frames, of: series, options: options, alignments: applied, area: area,
                progress: progress, isCancelled: isCancelled,
                previewer: previewer, previewStyle: previewStyle, preview: preview)
        }

        let session = try Session(metal: metal, info: info, options: options)
        // Noise is sampled at both ends and the middle of the stack; keep the noisiest.
        for url in [frames[0], frames[frames.count / 2], frames[frames.count - 1]] {
            session.noise = simd_max(session.noise, try session.noiseLevel(of: series.load(url)))
        }
        let total = 2 * frames.count
        var done = 0
        func advance() {
            done += 1
            progress(StackProgress(stage: .stacking, completed: done, total: total))
        }
        func show(_ index: Int, _ canvas: (Previewer) throws -> RasterImage) throws {
            guard let preview, let previewer else { return }
            preview(StackPreview(
                stage: .stacking, frameIndex: index,
                frame: try previewer.image(of: session.warped), canvas: try canvas(previewer)))
        }
        let showsDepth = preview != nil && previewStyle == .depthMap
        let showsComposite = preview != nil && previewStyle == .composite

        let averaging = options.method == .weightedAverage
        let pixels = info.width * info.height
        let sums = try metal.makeBuffer(length: pixels * MemoryLayout<SIMD4<Float>>.stride)
        // The colors a composite preview shows until the second pass replaces them.
        let provisional = showsComposite
            ? try metal.makeTexture(info.colorFormat, width: info.width, height: info.height)
            : nil
        let depth: MTLTexture
        let sourceMap: SourceMap
        // Where the result keeps method A's average instead of following the map.
        let coverage: MTLTexture
        do {
            // First pass: find the sharpest frame of every pixel and, for method A,
            // average the frames by their sharpness.
            let peaks = try metal.makeBuffer(length: pixels * 8 * MemoryLayout<Float>.stride)
            let best = averaging ? try metal.makeBuffer(length: pixels * MemoryLayout<Float>.stride) : nil
            try forEachFrame(frames, of: series, isCancelled: isCancelled) { index, frame in
                session.upload(frame)
                try metal.run { encoder in
                    try session.warp(applied[index], encoder)
                    try session.measureFocus(smoothing: 0, encoder)
                    try encoder.dispatch(
                        "trackPeak", width: info.width, height: info.height,
                        textures: [session.warped, session.focus, session.fine], buffers: [peaks]
                    ) { $0.setValue(Int32(index), index: 1) }
                    if let best {
                        try session.soften(options.smoothing, encoder)
                        try encoder.dispatch(
                            "accumulateByFocus", width: info.width, height: info.height,
                            textures: [session.warped, session.focus], buffers: [sums, best]
                        ) { $0.setValue(Self.weightExponent, index: 2) }
                    } else if let provisional {
                        try encoder.dispatch(
                            "keepSharpest", width: info.width, height: info.height,
                            textures: [session.warped, provisional], buffers: [peaks]
                        ) { $0.setValue(Int32(index), index: 1) }
                    }
                }
                try show(index) { previewer in
                    if showsDepth {
                        return try previewer.depthImage(
                            ofPeaks: peaks, floatsPerPixel: 8, frameCount: frames.count,
                            minimumFocus: 0.15 * session.noise.x)
                    }
                    if averaging {
                        return try previewer.image(ofSums: sums, fallback: session.warped, minimumWeight: 0)
                    }
                    return try previewer.image(of: provisional!)
                }
                advance()
            }
            depth = try DepthMap.build(
                metal: metal, peaks: peaks, width: info.width, height: info.height,
                frameCount: frames.count, smoothing: options.smoothing, session: session)
            coverage = averaging ? try session.detailCoverage(of: peaks) : try session.noCoverage()
            sourceMap = try session.sourceMap(depth: depth, coverage: coverage, peaks: peaks, frameCount: frames.count)
        }
        if averaging {
            try metal.run { encoder in
                if let provisional {
                    try encoder.dispatch(
                        "resolveSums", width: info.width, height: info.height,
                        textures: [provisional], buffers: [sums])
                }
                try encoder.dispatch(
                    "seedBlend", width: info.width, height: info.height,
                    textures: [coverage], buffers: [sums])
            }
        }

        // Second pass: compose from the frames the map points at.
        let finishedDepth = showsDepth
            ? try previewer?.depthImage(of: depth, frameCount: frames.count)
            : nil
        try forEachFrame(frames, of: series, isCancelled: isCancelled) { index, frame in
            session.upload(frame)
            try metal.run { encoder in
                try session.warp(applied[index], encoder)
                try encoder.dispatch(
                    "accumulateByDepth", width: info.width, height: info.height,
                    textures: [session.warped, depth, coverage], buffers: [sums]
                ) { $0.setValue(Int32(index), index: 1) }
            }
            try show(index) { previewer in
                if let finishedDepth { return finishedDepth }
                // The final composition replaces the provisional one as it grows. Until
                // the last frame, nearly weightless pixels still show the provisional one.
                let minimumWeight: Float = index == frames.count - 1 ? 0 : 0.001
                return try previewer.image(ofSums: sums, fallback: provisional!, minimumWeight: minimumWeight)
            }
            advance()
        }
        let image = try session.resolve(sums)
        var depthImage = averaging ? nil : DepthMap.image(from: depth, frameCount: frames.count)

        var result = image
        var origins = sourceMap
        if options.crop {
            result = image.cropped(x: area.x, y: area.y, width: area.width, height: area.height)
            origins = sourceMap.cropped(x: area.x, y: area.y, width: area.width, height: area.height)
            depthImage = depthImage?.cropped(x: area.x, y: area.y, width: area.width, height: area.height)
        }
        return StackResult(image: result, depthMap: depthImage, alignments: applied, sourceMap: origins,
                           area: PixelArea(x: area.x, y: area.y, width: area.width, height: area.height))
    }

    /// Method C, which needs a single pass over the frames.
    private func stackByPyramid(
        _ frames: [URL], of series: FrameSeries, options: StackOptions, alignments: [FrameAlignment],
        area: (x: Int, y: Int, width: Int, height: Int),
        progress: ProgressHandler, isCancelled: CancellationCheck,
        previewer: Previewer?, previewStyle: PreviewStyle, preview: PreviewHandler?
    ) throws -> StackResult {
        // The depth map animation uses the sharpness measure of A and B. The fusion
        // does not, so the radius is not taken from the options.
        let info = series.info
        var measuring = options
        measuring.radius = StackOptions().radius
        let session = try Session(metal: metal, info: info, options: measuring)
        let fusion = try PyramidFusion(session: session, smoothing: options.smoothing)
        // For every pixel, the best sharpness so far and the frame that has it: the
        // source map is made from it, and so is the depth map animation.
        let peaks = try metal.makeBuffer(length: info.width * info.height * MemoryLayout<SIMD2<Float>>.stride)
        let showsDepth = preview != nil && previewStyle == .depthMap
        // Noise is sampled at both ends and the middle of the stack, as in A and B.
        for url in [frames[0], frames[frames.count / 2], frames[frames.count - 1]] {
            let sample = try series.load(url)
            try fusion.measureNoise(of: sample)
            session.noise = simd_max(session.noise, try session.noiseLevel(of: sample))
        }

        try forEachFrame(frames, of: series, isCancelled: isCancelled) { index, frame in
            session.upload(frame)
            try metal.run { encoder in
                try session.warp(alignments[index], encoder)
                // Before the fusion, which reuses the textures of the measure.
                try session.measureFocus(smoothing: 0, encoder)
                try encoder.dispatch(
                    "trackSharpest", width: info.width, height: info.height,
                    textures: [session.focus], buffers: [peaks]
                ) { $0.setValue(Int32(index), index: 1) }
                try fusion.add(frame: index, encoder)
            }
            if let preview, let previewer {
                let canvas: RasterImage
                if showsDepth {
                    canvas = try previewer.depthImage(
                        ofPeaks: peaks, floatsPerPixel: 2, frameCount: frames.count,
                        minimumFocus: 0.15 * session.noise.x)
                } else {
                    try metal.run { try fusion.collapse($0) }
                    canvas = try previewer.image(of: fusion.output)
                }
                preview(StackPreview(
                    stage: .stacking, frameIndex: index,
                    frame: try previewer.image(of: session.warped), canvas: canvas))
            }
            progress(StackProgress(stage: .stacking, completed: index + 1, total: frames.count))
        }

        try metal.run { try fusion.collapse($0) }
        let image = session.image(from: fusion.output)
        let origins = try session.sourceMap(sharpest: peaks, frameCount: frames.count)
        return StackResult(
            image: image.cropped(x: area.x, y: area.y, width: area.width, height: area.height),
            depthMap: nil, alignments: alignments,
            sourceMap: origins.cropped(x: area.x, y: area.y, width: area.width, height: area.height),
            area: PixelArea(x: area.x, y: area.y, width: area.width, height: area.height))
    }

    // MARK: - Input

    /// Decodes frames in order, reading ahead while `body` works.
    private func forEachFrame(
        _ frames: [URL], of series: FrameSeries, isCancelled: CancellationCheck,
        _ body: (Int, RasterImage) throws -> Void
    ) throws {
        var upcoming = frames.makeIterator()
        var pending: [PendingFrame] = []
        for index in frames.indices {
            if isCancelled() { throw StackError.cancelled }
            // The frame needed now and the ones to have ready after it.
            while pending.count <= series.readAhead, let url = upcoming.next() {
                pending.append(PendingFrame(url, of: series))
            }
            try body(index, try pending.removeFirst().wait())
        }
    }

    // MARK: - Cropping

    /// The largest centered-ish rectangle of the reference frame that every
    /// transformed frame covers.
    static func commonArea(width: Int, height: Int, transforms: [SimilarityTransform])
        -> (x: Int, y: Int, width: Int, height: Int) {
        let cx = Double(width - 1) / 2, cy = Double(height - 1) / 2
        var left = -cx, right = cx, top = -cy, bottom = cy

        for _ in 0..<64 {
            var changed = false
            for transform in transforms {
                for corner in 0..<4 {
                    let isLeft = corner & 1 == 0, isTop = corner & 2 == 0
                    let p = transform.apply(isLeft ? left : right, isTop ? top : bottom)
                    let excessX = max(0, abs(p.x) - cx) / transform.scale
                    let excessY = max(0, abs(p.y) - cy) / transform.scale
                    if excessX > 0.01 {
                        if isLeft { left += excessX } else { right -= excessX }
                        changed = true
                    }
                    if excessY > 0.01 {
                        if isTop { top += excessY } else { bottom -= excessY }
                        changed = true
                    }
                }
            }
            if !changed { break }
        }

        let x0 = max(0, Int((left + cx - 0.02).rounded(.up)))
        let y0 = max(0, Int((top + cy - 0.02).rounded(.up)))
        let x1 = min(width - 1, Int((right + cx + 0.02).rounded(.down)))
        let y1 = min(height - 1, Int((bottom + cy + 0.02).rounded(.down)))
        // Frames that barely overlap cannot be cropped meaningfully.
        guard x1 - x0 >= width / 4, y1 - y0 >= height / 4 else { return (0, 0, width, height) }
        return (x0, y0, x1 - x0 + 1, y1 - y0 + 1)
    }
}

/// A frame being decoded on a background thread.
private final class PendingFrame: @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)
    private var result: Result<RasterImage, Error>?

    init(_ url: URL, of series: FrameSeries) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            result = Result { try series.load(url) }
            done.signal()
        }
    }

    func wait() throws -> RasterImage {
        done.wait()
        return try result!.get()
    }
}

/// GPU resources reused by every frame of one stacking run.
final class Session {
    let metal: MetalContext
    let info: ImageFile.Info
    let source: MTLTexture
    let warped: MTLTexture
    let focus: MTLTexture
    /// What sensor noise alone measures at full, quarter and sixteenth size.
    var noise = SIMD3<Float>(repeating: 0)
    /// Noise is multiplied by this before being subtracted from the measure.
    private static let noiseMargin: Float = 3
    private let energy: MTLTexture
    /// Full size detail of the last measured frame.
    let fine: MTLTexture
    private let scratch: MTLTexture
    /// Reduced copies of the frame, at quarter and sixteenth size.
    private let medium: Level
    private let coarse: Level

    private struct Level {
        let luma: MTLTexture
        let energy: MTLTexture
        let scratch: MTLTexture
    }
    private let window: [Float]
    private let radius: Int

    init(metal: MetalContext, info: ImageFile.Info, options: StackOptions) throws {
        self.metal = metal
        self.info = info
        let w = info.width, h = info.height
        source = try metal.makeTexture(info.colorFormat, width: w, height: h)
        warped = try metal.makeTexture(.rgba16Unorm, width: w, height: h)
        focus = try metal.makeTexture(.r32Float, width: w, height: h)
        energy = try metal.makeTexture(.r32Float, width: w, height: h)
        fine = try metal.makeTexture(.r32Float, width: w, height: h)
        scratch = try metal.makeTexture(.r32Float, width: w, height: h)
        func level(_ divisor: Int) throws -> Level {
            let sw = (w + divisor - 1) / divisor, sh = (h + divisor - 1) / divisor
            let make = { try metal.makeTexture(.r32Float, width: sw, height: sh) }
            return Level(luma: try make(), energy: try make(), scratch: try make())
        }
        medium = try level(4)
        coarse = try level(16)
        window = Array(repeating: 1 / Float(2 * options.radius + 1), count: 2 * options.radius + 1)
        radius = options.radius
    }

    func upload(_ frame: RasterImage) {
        source.upload(frame)
    }

    func warp(_ alignment: FrameAlignment, _ encoder: MetalContext.Encoder) throws {
        let t = alignment.transform
        // Same layout as `Warp` in the shader.
        let values = (Float(t.a), Float(t.b), Float(t.tx), Float(t.ty), Float(alignment.gain))
        try encoder.dispatch(
            "warpFrame", width: info.width, height: info.height, textures: [source, warped]
        ) { compute in
            withUnsafeBytes(of: values) { compute.setBytes($0.baseAddress!, length: $0.count, index: 0) }
        }
    }

    /// Detail energy of `warped` at three sizes, each averaged over the window.
    /// Results are left in `fine`, `medium.energy` and `coarse.energy`.
    private func measureLevels(_ encoder: MetalContext.Encoder) throws {
        let w = info.width, h = info.height
        try encoder.dispatch("smoothedLuma", width: w, height: h, textures: [warped, scratch])
        try encoder.dispatch("laplacianEnergy", width: w, height: h, textures: [scratch, warped, energy])
        var finer = scratch
        for level in [medium, coarse] {
            let lw = level.luma.width, lh = level.luma.height
            try encoder.dispatch("shrinkByFour", width: lw, height: lh, textures: [finer, level.luma])
            try encoder.dispatch("reducedEnergy", width: lw, height: lh, textures: [level.luma, level.energy])
            try filter(level.energy, into: level.energy, weights: window, scratch: level.scratch, encoder)
            finer = level.luma
        }
        // Last, because it reuses `scratch`, which held the luma until here.
        try filter(energy, into: fine, weights: window, encoder)
    }

    /// A low percentile of each level's measure: the value of featureless areas.
    func noiseLevel(of frame: RasterImage) throws -> SIMD3<Float> {
        upload(frame)
        try metal.run { encoder in
            try warp(.identity, encoder)
            try measureLevels(encoder)
        }
        return SIMD3(Self.floorValue(of: fine), Self.floorValue(of: medium.energy), Self.floorValue(of: coarse.energy))
    }

    /// A low percentile of a single channel float texture: what its featureless
    /// areas measure.
    static func floorValue(of texture: MTLTexture) -> Float {
        let width = texture.width, height = texture.height
        var values = [Float](repeating: 0, count: width * height)
        values.withUnsafeMutableBytes { bytes in
            texture.getBytes(bytes.baseAddress!, bytesPerRow: width * MemoryLayout<Float>.stride,
                             from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        var sample = stride(from: 0, to: values.count, by: max(1, values.count / 200_000)).map { values[$0] }
        sample.sort()
        return max(sample[sample.count / 5], 1e-9)
    }

    /// Leaves the sharpness of `warped` in `focus`.
    func measureFocus(smoothing: Int, _ encoder: MetalContext.Encoder) throws {
        try measureLevels(encoder)
        let threshold = Self.noiseMargin * noise
        try encoder.dispatch(
            "combineScales", width: info.width, height: info.height,
            textures: [fine, medium.energy, coarse.energy, focus]
        ) { $0.setValue(threshold, index: 0) }
        try soften(smoothing, encoder)
    }

    /// Smooths the measure left in `focus`.
    func soften(_ smoothing: Int, _ encoder: MetalContext.Encoder) throws {
        if smoothing > 0 {
            try filter(focus, into: focus, weights: Self.gaussian(sigma: Float(smoothing)), encoder)
        }
    }

    /// For every pixel, the part of its surroundings where some frame has real detail.
    func detailCoverage(of peaks: MTLBuffer) throws -> MTLTexture {
        let coverage = try metal.makeTexture(.r32Float, width: info.width, height: info.height)
        // Wide enough to dilute a speck the size of the sharpness window.
        let sigma = min(1.5 * Float(radius), 32)
        try metal.run { encoder in
            try encoder.dispatch(
                "detailMask", width: info.width, height: info.height,
                textures: [coverage], buffers: [peaks]
            ) { $0.setValue(noise.x, index: 1) }
            try filter(coverage, into: coverage, weights: Self.gaussian(sigma: sigma), encoder)
        }
        return coverage
    }

    /// The coverage that leaves every pixel to the depth map.
    func noCoverage() throws -> MTLTexture {
        let coverage = try metal.makeTexture(.r32Float, width: 1, height: 1)
        var none: Float = 0
        coverage.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0,
                         withBytes: &none, bytesPerRow: MemoryLayout<Float>.stride)
        return coverage
    }

    /// Separable filter; `input` and `output` may be the same texture.
    func filter(_ input: MTLTexture, into output: MTLTexture, weights: [Float],
                scratch: MTLTexture? = nil, _ encoder: MetalContext.Encoder) throws {
        let radius = Int32(weights.count / 2)
        let middle = scratch ?? self.scratch
        for (from, to, direction) in [(input, middle, SIMD2<Int32>(1, 0)), (middle, output, SIMD2<Int32>(0, 1))] {
            try encoder.dispatch("separableFilter", width: output.width, height: output.height, textures: [from, to]) { compute in
                weights.withUnsafeBytes { bytes in
                    compute.setBytes(bytes.baseAddress!, length: bytes.count, index: 0)
                }
                compute.setValue(radius, index: 1)
                compute.setValue(direction, index: 2)
            }
        }
    }

    static func gaussian(sigma: Float) -> [Float] {
        let radius = max(1, Int((2.5 * sigma).rounded(.up)))
        let raw = (-radius...radius).map { exp(-Float($0 * $0) / (2 * sigma * sigma)) }
        let sum = raw.reduce(0, +)
        return raw.map { $0 / sum }
    }

    /// Divides the accumulated colors by their weights and reads the image back.
    func resolve(_ sums: MTLBuffer) throws -> RasterImage {
        let w = info.width, h = info.height
        let output = try metal.makeTexture(source.pixelFormat, width: w, height: h)
        try metal.run { encoder in
            try encoder.dispatch("resolveSums", width: w, height: h, textures: [output], buffers: [sums])
        }
        return image(from: output)
    }

    /// Reads back a full size texture of the same format as the frames.
    func image(from output: MTLTexture) -> RasterImage {
        let w = info.width, h = info.height
        let bytesPerRow = w * 4 * info.bitsPerComponent / 8
        var data = Data(count: bytesPerRow * h)
        data.withUnsafeMutableBytes { bytes in
            output.getBytes(bytes.baseAddress!, bytesPerRow: bytesPerRow,
                            from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        }
        return RasterImage(width: w, height: h, bitsPerComponent: info.bitsPerComponent,
                           channels: 4, colorSpace: info.colorSpace, data: data)
    }
}

private extension ImageFile.Info {
    /// Pixel format of textures holding frames as they are on disk.
    var colorFormat: MTLPixelFormat { bitsPerComponent == 8 ? .rgba8Unorm : .rgba16Unorm }
}

private extension MTLTexture {
    func upload(_ frame: RasterImage) {
        frame.data.withUnsafeBytes { bytes in
            replace(region: MTLRegionMake2D(0, 0, frame.width, frame.height), mipmapLevel: 0,
                    withBytes: bytes.baseAddress!, bytesPerRow: frame.bytesPerRow)
        }
    }
}
