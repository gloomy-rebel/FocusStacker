import Foundation
import Metal

public enum StackMethod: String, CaseIterable, Sendable {
    /// Method A: every pixel is a contrast-weighted average of all frames.
    case weightedAverage = "a"
    /// Method B: a map of the sharpest frame per pixel drives the composition.
    /// Frames must be given in focus order.
    case depthMap = "b"
}

public struct StackOptions: Equatable, Sendable {
    public static let radiusRange = 1...64
    public static let smoothingRange = 0...32

    public var method: StackMethod
    /// Half size, in pixels, of the window used to measure sharpness.
    public var radius: Int
    /// How much the transitions between frames are softened.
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
            throw StackError.invalidOption("El radio debe estar entre \(Self.radiusRange.lowerBound) y \(Self.radiusRange.upperBound).")
        }
        guard Self.smoothingRange.contains(smoothing) else {
            throw StackError.invalidOption("El suavizado debe estar entre \(Self.smoothingRange.lowerBound) y \(Self.smoothingRange.upperBound).")
        }
    }
}

public struct StackProgress: Sendable {
    public enum Stage: String, Sendable {
        case aligning = "Alineando"
        case stacking = "Apilando"
    }

    public let stage: Stage
    public let completed: Int
    public let total: Int
}

public struct StackResult: Sendable {
    public let image: RasterImage
    /// Grayscale depth map (method B only): black is the first frame, white the last.
    public let depthMap: RasterImage?
    /// Reference-to-frame transforms that were applied.
    public let transforms: [SimilarityTransform]
}

public final class FocusStacker {
    public typealias ProgressHandler = (StackProgress) -> Void
    public typealias CancellationCheck = () -> Bool

    /// Exponent applied to the focus measure by method A.
    private static let weightExponent: Float = 4

    private let metal: MetalContext

    public init() throws {
        metal = try MetalContext()
    }

    // MARK: - Alignment

    /// Estimates, for every frame, the transform from the middle frame to it.
    public func alignment(
        of frames: [URL],
        progress: ProgressHandler = { _ in },
        isCancelled: CancellationCheck = { false }
    ) throws -> [SimilarityTransform] {
        try validate(frames)
        var steps: [SimilarityTransform] = []
        var previous: Pyramid?
        try forEachFrame(frames, isCancelled: isCancelled) { index, image in
            let pyramid = Pyramid(image)
            if let previous { steps.append(Registration.estimate(reference: previous, moving: pyramid)) }
            previous = pyramid
            progress(StackProgress(stage: .aligning, completed: index + 1, total: frames.count))
        }
        return Registration.chain(steps, reference: frames.count / 2)
    }

    // MARK: - Stacking

    /// Combines `frames`, given in focus order, into one image.
    ///
    /// Pass `transforms` from an earlier `alignment(of:)` call to skip that step.
    public func stack(
        _ frames: [URL],
        options: StackOptions = StackOptions(),
        transforms: [SimilarityTransform]? = nil,
        progress: ProgressHandler = { _ in },
        isCancelled: CancellationCheck = { false }
    ) throws -> StackResult {
        try options.validate()
        let info = try validate(frames)

        let applied: [SimilarityTransform]
        if !options.align {
            applied = Array(repeating: .identity, count: frames.count)
        } else if let transforms, transforms.count == frames.count {
            applied = transforms
        } else {
            applied = try alignment(of: frames, progress: progress, isCancelled: isCancelled)
        }

        let session = try Session(metal: metal, info: info, options: options)
        let total = options.method == .depthMap ? 2 * frames.count : frames.count
        var done = 0
        func advance() {
            done += 1
            progress(StackProgress(stage: .stacking, completed: done, total: total))
        }

        let image: RasterImage
        var depthImage: RasterImage?
        switch options.method {
        case .weightedAverage:
            let sums = try metal.makeBuffer(length: info.width * info.height * MemoryLayout<SIMD4<Float>>.stride)
            let best = try metal.makeBuffer(length: info.width * info.height * MemoryLayout<Float>.stride)
            try forEachFrame(frames, isCancelled: isCancelled) { index, frame in
                try session.upload(frame)
                try metal.run { encoder in
                    try session.warp(applied[index], encoder)
                    try session.measureFocus(smoothing: options.smoothing, encoder)
                    try encoder.dispatch(
                        "accumulateByFocus", width: info.width, height: info.height,
                        textures: [session.warped, session.focus], buffers: [sums, best]
                    ) { $0.setValue(Self.weightExponent, index: 2) }
                }
                advance()
            }
            image = try session.resolve(sums)

        case .depthMap:
            let pixels = info.width * info.height
            let depth: MTLTexture
            do {
                // First pass: find the sharpest frame of every pixel.
                let peaks = try metal.makeBuffer(length: pixels * 8 * MemoryLayout<Float>.stride)
                try forEachFrame(frames, isCancelled: isCancelled) { index, frame in
                    try session.upload(frame)
                    try metal.run { encoder in
                        try session.warp(applied[index], encoder)
                        try session.measureFocus(smoothing: 0, encoder)
                        try encoder.dispatch(
                            "trackPeak", width: info.width, height: info.height,
                            textures: [session.warped, session.focus], buffers: [peaks]
                        ) { $0.setValue(Int32(index), index: 1) }
                    }
                    advance()
                }
                depth = try DepthMap.build(
                    metal: metal, peaks: peaks, width: info.width, height: info.height,
                    frameCount: frames.count, smoothing: options.smoothing, session: session)
            }

            // Second pass: compose from the frames the map points at.
            let sums = try metal.makeBuffer(length: pixels * MemoryLayout<SIMD4<Float>>.stride)
            try forEachFrame(frames, isCancelled: isCancelled) { index, frame in
                try session.upload(frame)
                try metal.run { encoder in
                    try session.warp(applied[index], encoder)
                    try encoder.dispatch(
                        "accumulateByDepth", width: info.width, height: info.height,
                        textures: [session.warped, depth], buffers: [sums]
                    ) { $0.setValue(Int32(index), index: 1) }
                }
                advance()
            }
            image = try session.resolve(sums)
            depthImage = DepthMap.image(from: depth, frameCount: frames.count)
        }

        var result = image
        if options.crop {
            let area = Self.commonArea(width: info.width, height: info.height, transforms: applied)
            result = image.cropped(x: area.x, y: area.y, width: area.width, height: area.height)
            depthImage = depthImage?.cropped(x: area.x, y: area.y, width: area.width, height: area.height)
        }
        return StackResult(image: result, depthMap: depthImage, transforms: applied)
    }

    // MARK: - Input

    /// Checks that all frames are PNG files with matching size, depth and profile.
    @discardableResult
    private func validate(_ frames: [URL]) throws -> PNG.Info {
        guard frames.count >= 2 else { throw StackError.notEnoughFrames }
        let first = try PNG.info(at: frames[0])
        guard first.width <= 16384, first.height <= 16384 else {
            throw StackError.invalidOption("Las imágenes superan los 16384 píxeles por lado que admite la GPU.")
        }
        for url in frames.dropFirst() {
            let info = try PNG.info(at: url)
            let name = url.lastPathComponent
            if info.width != first.width || info.height != first.height {
                throw StackError.mismatchedFrame(name, reason: "tamaño \(info.width)×\(info.height)")
            }
            if info.bitsPerComponent != first.bitsPerComponent {
                throw StackError.mismatchedFrame(name, reason: "\(info.bitsPerComponent) bits por canal")
            }
            if info.colorSpace.copyICCData() != first.colorSpace.copyICCData() {
                throw StackError.mismatchedFrame(name, reason: "perfil de color distinto")
            }
        }
        return first
    }

    /// Decodes frames in order, reading one ahead while `body` works.
    private func forEachFrame(
        _ frames: [URL], isCancelled: CancellationCheck,
        _ body: (Int, RasterImage) throws -> Void
    ) throws {
        var next = PendingFrame(frames[0])
        for index in frames.indices {
            if isCancelled() { throw StackError.cancelled }
            let current = next
            if index + 1 < frames.count { next = PendingFrame(frames[index + 1]) }
            try body(index, try current.wait())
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

    init(_ url: URL) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            result = Result { try PNG.load(url) }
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
    let info: PNG.Info
    let source: MTLTexture
    let warped: MTLTexture
    let focus: MTLTexture
    private let luma: MTLTexture
    private let scratch: MTLTexture
    private let window: [Float]

    init(metal: MetalContext, info: PNG.Info, options: StackOptions) throws {
        self.metal = metal
        self.info = info
        let w = info.width, h = info.height
        let colorFormat: MTLPixelFormat = info.bitsPerComponent == 8 ? .rgba8Unorm : .rgba16Unorm
        source = try metal.makeTexture(colorFormat, width: w, height: h)
        warped = try metal.makeTexture(.rgba16Unorm, width: w, height: h)
        focus = try metal.makeTexture(.r32Float, width: w, height: h)
        luma = try metal.makeTexture(.r32Float, width: w, height: h)
        scratch = try metal.makeTexture(.r32Float, width: w, height: h)
        window = Array(repeating: 1 / Float(2 * options.radius + 1), count: 2 * options.radius + 1)
    }

    func upload(_ frame: RasterImage) throws {
        frame.data.withUnsafeBytes { bytes in
            source.replace(
                region: MTLRegionMake2D(0, 0, frame.width, frame.height), mipmapLevel: 0,
                withBytes: bytes.baseAddress!, bytesPerRow: frame.bytesPerRow)
        }
    }

    func warp(_ transform: SimilarityTransform, _ encoder: MetalContext.Encoder) throws {
        let values = SIMD4<Float>(Float(transform.a), Float(transform.b), Float(transform.tx), Float(transform.ty))
        try encoder.dispatch(
            "warpFrame", width: info.width, height: info.height, textures: [source, warped]
        ) { $0.setValue(values, index: 0) }
    }

    /// Leaves the sharpness of `warped` in `focus`.
    func measureFocus(smoothing: Int, _ encoder: MetalContext.Encoder) throws {
        let w = info.width, h = info.height
        try encoder.dispatch("smoothedLuma", width: w, height: h, textures: [warped, scratch])
        try encoder.dispatch("laplacianEnergy", width: w, height: h, textures: [scratch, warped, luma])
        try filter(luma, into: focus, weights: window, encoder)
        if smoothing > 0 {
            try filter(focus, into: focus, weights: Self.gaussian(sigma: Float(smoothing)), encoder)
        }
    }

    /// Separable filter; `input` and `output` may be the same texture.
    func filter(_ input: MTLTexture, into output: MTLTexture, weights: [Float],
                _ encoder: MetalContext.Encoder) throws {
        let radius = Int32(weights.count / 2)
        for (from, to, direction) in [(input, scratch, SIMD2<Int32>(1, 0)), (scratch, output, SIMD2<Int32>(0, 1))] {
            try encoder.dispatch("separableFilter", width: info.width, height: info.height, textures: [from, to]) { compute in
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
