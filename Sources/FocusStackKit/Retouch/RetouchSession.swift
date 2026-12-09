import CoreGraphics
import Foundation
import Metal
import simd

/// Retouching of a stacked result: brush strokes that copy from the aligned
/// source frames, clone from the result itself, or bring the stack back, with
/// undo, redo and a history that can be replayed.
///
/// Every method may be called from any thread; calls are serialized.
public final class RetouchSession: @unchecked Sendable {
    /// Pixels around a dab that the texture-only brush reads.
    private static let margin = 7
    private static let tile = 256
    /// Memory for undoing strokes without replaying them.
    private static let undoBudget = 1 << 30

    public let width: Int
    public let height: Int
    public let frameCount: Int
    public var frameURLs: [URL] { frames }

    private let metal: MetalContext
    private let series: FrameSeries
    private let frames: [URL]
    private let alignments: [FrameAlignment]
    private let area: PixelArea
    private let bits: Int
    private let colorSpace: CGColorSpace
    private let lock = NSRecursiveLock()

    /// What is shown and saved.
    public let canvas: MTLTexture
    /// What the stack made.
    private let base: MTLTexture
    /// The frame each pixel comes from, as it is now and as the stack made it.
    public let sourceMap: MTLTexture
    private let baseMap: MTLTexture
    private let targetCopy: MTLTexture
    private let sourceCopy: MTLTexture
    private let decoded: MTLTexture
    private var aligned: [Int: MTLTexture] = [:]
    private var recent: [Int] = []

    public private(set) var history = RetouchHistory()
    /// The frame copy strokes take from, once loaded.
    public private(set) var currentFrame: Int?
    private var tiles: [Int: [Int: TileSnapshot]] = [:]
    private var tileBytes = 0
    private var cloneSource: SIMD2<Int32>?
    private var cloneShift: SIMD2<Int32>?
    private var active: ActiveStroke?

    private struct TileSnapshot {
        var canvas: Data
        var map: Data
    }

    private struct ActiveStroke {
        var stroke: Stroke
        var position: SIMD2<Float>
        /// Distance still to travel before the next dab.
        var carry: Float
        var tiles: [Int: TileSnapshot]
    }

    init(metal: MetalContext, frames: [URL], result: StackResult) throws {
        guard metal.device.readWriteTextureSupport == .tier2 else {
            throw StackError.metal(localized(
                "this GPU cannot retouch", "esta GPU no puede retocar"))
        }
        self.metal = metal
        self.frames = frames
        series = try FrameSeries(frames)
        alignments = result.alignments
        area = result.area
        let image = result.image
        let width = image.width, height = image.height
        self.width = width
        self.height = height
        bits = image.bitsPerComponent
        colorSpace = image.colorSpace
        frameCount = frames.count
        precondition(image.channels == 4 && frames.count == result.alignments.count)
        let format: MTLPixelFormat = bits == 8 ? .rgba8Unorm : .rgba16Unorm
        canvas = try metal.makeTexture(format, width: width, height: height)
        base = try metal.makeTexture(format, width: width, height: height)
        for texture in [canvas, base] {
            image.data.withUnsafeBytes {
                texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                                withBytes: $0.baseAddress!, bytesPerRow: image.bytesPerRow)
            }
        }
        sourceMap = try metal.makeTexture(.r16Uint, width: width, height: height)
        baseMap = try metal.makeTexture(.r16Uint, width: width, height: height)
        if let map = result.sourceMap, map.width == width, map.height == height {
            for texture in [sourceMap, baseMap] {
                map.data.withUnsafeBytes {
                    texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                                    withBytes: $0.baseAddress!, bytesPerRow: width * 2)
                }
            }
        }
        let side = Brush.sizeRange.upperBound.rounded(.up) + 4 + Double(2 * Self.margin)
        let copyWidth = min(width, Int(side)), copyHeight = min(height, Int(side))
        targetCopy = try metal.makeTexture(format, width: copyWidth, height: copyHeight)
        sourceCopy = try metal.makeTexture(format, width: copyWidth, height: copyHeight)
        decoded = try metal.makeTexture(series.info.bitsPerComponent == 8 ? .rgba8Unorm : .rgba16Unorm,
                                        width: series.info.width, height: series.info.height)
    }

    public var device: MTLDevice { metal.device }
    /// The image as the stack made it, for comparing.
    public var baseTexture: MTLTexture { base }
    public var imageColorSpace: CGColorSpace { colorSpace }

    /// Where a clone stroke would take from while the brush is at `cursor`.
    public func cloneMarker(cursor: SIMD2<Float>) -> SIMD2<Float>? {
        lock.withLock {
            guard let spot = cloneSource else { return nil }
            if let shift = cloneShift { return cursor + SIMD2(Float(shift.x), Float(shift.y)) }
            return SIMD2(Float(spot.x), Float(spot.y))
        }
    }

    public var isEdited: Bool { lock.withLock { history.applied > 0 } }
    public var canUndo: Bool { lock.withLock { active == nil && history.applied > 0 } }
    public var canRedo: Bool { lock.withLock { active == nil && history.applied < history.strokes.count } }

    // MARK: - Source frames

    /// Makes `index`, in the order the frames were stacked, the frame that copy
    /// strokes take from. Decoding takes a moment, so call it off the main thread.
    public func loadSource(_ index: Int) throws {
        precondition(frames.indices.contains(index))
        if lock.withLock({ touch(index) }) { return }
        let image = try series.load(frames[index])
        try lock.withLock { try place(image, as: index) }
    }

    /// The aligned frame, in the geometry of the stack before cropping.
    public var sourceTexture: MTLTexture? {
        lock.withLock { currentFrame.flatMap { aligned[$0] } }
    }

    /// Where the result starts inside the aligned frames.
    public var sourceOrigin: (x: Int, y: Int) { (area.x, area.y) }

    private func touch(_ index: Int) -> Bool {
        guard aligned[index] != nil else { return false }
        recent.removeAll { $0 == index }
        recent.append(index)
        currentFrame = index
        return true
    }

    private func place(_ image: RasterImage, as index: Int) throws {
        guard !touch(index) else { return }
        image.data.withUnsafeBytes {
            decoded.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0,
                            withBytes: $0.baseAddress!, bytesPerRow: image.bytesPerRow)
        }
        let target = try metal.makeTexture(canvas.pixelFormat, width: decoded.width, height: decoded.height)
        let t = alignments[index].transform
        let values = (Float(t.a), Float(t.b), Float(t.tx), Float(t.ty), Float(alignments[index].gain))
        try metal.run { encoder in
            try encoder.dispatch("warpFrame", width: decoded.width, height: decoded.height,
                                 textures: [decoded, target]) { compute in
                withUnsafeBytes(of: values) { compute.setBytes($0.baseAddress!, length: $0.count, index: 0) }
            }
        }
        aligned[index] = target
        recent.append(index)
        while recent.count > 3 { aligned[recent.removeFirst()] = nil }
        currentFrame = index
    }

    private func ensureLoaded(_ index: Int) throws {
        if touch(index) { return }
        try place(try series.load(frames[index]), as: index)
    }

    // MARK: - Painting

    /// Sets where clone strokes take from: the spot the next stroke starts at is
    /// painted with it, and a pattern copies it.
    public func setCloneSource(x: Double, y: Double) {
        lock.withLock {
            cloneSource = SIMD2(Int32(x.rounded()), Int32(y.rounded()))
            cloneShift = nil
        }
    }

    public var hasCloneSource: Bool { lock.withLock { cloneSource != nil } }

    public func beginStroke(_ brush: Brush, at point: SIMD2<Float>) throws {
        try lock.withLock {
            guard active == nil else { return }
            var brush = brush
            brush.size = min(max(brush.size, Brush.sizeRange.lowerBound), Brush.sizeRange.upperBound)
            let start = SIMD2(Int32(point.x.rounded()), Int32(point.y.rounded()))
            var frame = 0
            var source = SIMD2<Int32>(0, 0)
            switch brush.kind {
            case .copy:
                guard let current = currentFrame else { throw StackError.invalidOption(localized(
                    "Choose a source photo first.", "Elige antes una foto de origen.")) }
                frame = current
            case .clone:
                guard let spot = cloneSource else { throw StackError.invalidOption(localized(
                    "Set the clone source with Option-click first.",
                    "Fija antes el origen del clon con ⌥ clic.")) }
                if brush.cloneMode == .area {
                    if cloneShift == nil { cloneShift = spot &- start }
                    source = cloneShift!
                } else {
                    source = spot
                }
            case .erase:
                break
            }
            // Painting after an undo discards what could have been redone.
            discard(from: history.applied)
            let previous = history.strokes.last
            let same = previous.map {
                $0.brush.kind == brush.kind && $0.brush.cloneMode == brush.cloneMode && $0.frame == frame
            } ?? false
            let operation = (previous?.operation ?? 0) + (same || previous == nil ? 0 : 1)
            let stroke = Stroke(brush: brush, frame: frame, source: source, dabs: [], operation: operation)
            active = ActiveStroke(stroke: stroke, position: point, carry: 0, tiles: [:])
            try emit([point])
        }
    }

    /// Continues the stroke to `point`, leaving a dab every tenth of the brush
    /// size (at least a pixel) along the way.
    public func addPoint(_ point: SIMD2<Float>) throws {
        try lock.withLock {
            guard var current = active else { return }
            let spacing = Float(max(1, 0.1 * current.stroke.brush.size))
            let step = point - current.position
            let length = simd_length(step)
            var dabs: [SIMD2<Float>] = []
            var traveled = spacing - current.carry
            while traveled <= length {
                dabs.append(current.position + step * (traveled / length))
                traveled += spacing
            }
            current.carry = length - (traveled - spacing)
            current.position = point
            active = current
            try emit(dabs)
        }
    }

    public func endStroke() {
        lock.withLock {
            guard let finished = active else { return }
            active = nil
            let index = history.applied
            history.strokes.append(finished.stroke)
            history.applied += 1
            tiles[index] = finished.tiles
            tileBytes += finished.tiles.values.reduce(0) { $0 + $1.canvas.count + $1.map.count }
            enforceBudget()
        }
    }

    private func emit(_ dabs: [SIMD2<Float>]) throws {
        guard !dabs.isEmpty, var current = active else { return }
        current.stroke.dabs += dabs
        try paint(current.stroke, dabs: dabs, saving: &current.tiles)
        active = current
    }

    // MARK: - History

    public func undo(_ step: UndoStep = .stroke) throws {
        try lock.withLock {
            guard active == nil, history.applied > 0 else { return }
            var target = history.applied - 1
            if step == .operation {
                let operation = history.strokes[target].operation
                while target > 0 && history.strokes[target - 1].operation == operation { target -= 1 }
            }
            let restorable = (target..<history.applied).allSatisfy { tiles[$0] != nil }
            if restorable {
                for index in (target..<history.applied).reversed() { restore(tiles[index]!) }
                history.applied = target
            } else {
                try rebuild(to: target)
            }
        }
    }

    public func redo(_ step: UndoStep = .stroke) throws {
        try lock.withLock {
            guard active == nil, history.applied < history.strokes.count else { return }
            var target = history.applied + 1
            if step == .operation {
                let operation = history.strokes[history.applied].operation
                while target < history.strokes.count && history.strokes[target].operation == operation { target += 1 }
            }
            for index in history.applied..<target {
                var none: [Int: TileSnapshot] = [:]
                try apply(history.strokes[index], saving: &none)
            }
            history.applied = target
        }
    }

    /// Starts over from the stack and repeats `history`, as when a project is opened.
    public func replay(_ history: RetouchHistory) throws {
        try lock.withLock {
            self.history = history
            tiles = [:]
            tileBytes = 0
            try rebuild(to: min(history.applied, history.strokes.count))
        }
    }

    private func discard(from index: Int) {
        guard history.strokes.count > index else { return }
        for key in tiles.keys where key >= index {
            tileBytes -= tiles[key]!.values.reduce(0) { $0 + $1.canvas.count + $1.map.count }
            tiles[key] = nil
        }
        history.strokes.removeSubrange(index...)
    }

    private func enforceBudget() {
        guard tileBytes > Self.undoBudget else { return }
        for index in tiles.keys.sorted() where tileBytes > Self.undoBudget {
            tileBytes -= tiles[index]!.values.reduce(0) { $0 + $1.canvas.count + $1.map.count }
            tiles[index] = nil
        }
    }

    /// The first `count` strokes of the history applied to the stack, from scratch.
    private func rebuild(to count: Int) throws {
        guard let commands = metal.queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else {
            throw StackError.metal(localized("could not create the command buffer", "no se pudo crear el búfer de comandos"))
        }
        for (from, to) in [(base, canvas), (baseMap, sourceMap)] {
            blit.copy(from: from, to: to)
        }
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        for index in 0..<count {
            var none: [Int: TileSnapshot] = [:]
            try apply(history.strokes[index], saving: &none)
        }
        history.applied = count
    }

    // MARK: - Dabs

    private func apply(_ stroke: Stroke, saving tiles: inout [Int: TileSnapshot]) throws {
        if stroke.brush.kind == .copy { try ensureLoaded(stroke.frame) }
        try paint(stroke, dabs: stroke.dabs, saving: &tiles)
    }

    private struct Parameters {
        var center: SIMD2<Float>
        var radius: Float
        var hardness: Float
        var tolerance: Float
        var gain: Float
        var mode: Int32
        var textureOnly: Int32
        var box: SIMD2<Int32>
        var shift: SIMD2<Int32>
        var frameOrigin: SIMD2<Int32>
        var targetOrigin: SIMD2<Int32>
        var sourceOrigin: SIMD2<Int32>
        var frame: Int32
        var editsMap: Int32
    }

    /// Dabs one batch of centers in a single command buffer.
    private func paint(_ stroke: Stroke, dabs: [SIMD2<Float>], saving saved: inout [Int: TileSnapshot]) throws {
        let brush = stroke.brush
        let radius = Float(brush.size / 2)
        let margin = Self.margin
        let frameTexture = brush.kind == .copy ? aligned[stroke.frame] : nil
        guard brush.kind != .copy || frameTexture != nil else { throw StackError.cannotRead("") }
        let pipeline = try metal.pipeline("stampBrush")

        guard let commands = metal.queue.makeCommandBuffer() else {
            throw StackError.metal(localized("could not create the command buffer", "no se pudo crear el búfer de comandos"))
        }
        for dab in dabs {
            let x0 = max(0, Int((dab.x - radius - 1).rounded(.down))), x1 = min(width, Int((dab.x + radius + 1).rounded(.up)))
            let y0 = max(0, Int((dab.y - radius - 1).rounded(.down))), y1 = min(height, Int((dab.y + radius + 1).rounded(.up)))
            guard x1 > x0, y1 > y0 else { continue }
            save(x0..<x1, y0..<y1, into: &saved)

            let target = (x: max(0, x0 - margin), y: max(0, y0 - margin),
                          x1: min(width, x1 + margin), y1: min(height, y1 + margin))
            var parameters = Parameters(
                center: dab, radius: radius, hardness: Float(brush.hardness), tolerance: Float(brush.tolerance),
                gain: brush.kind == .erase ? 1 : Float(pow(2, brush.brightness / 100)),
                mode: brush.kind == .copy ? 0 : brush.kind == .clone ? 1 : 2,
                textureOnly: brush.textureOnly && brush.kind != .erase ? 1 : 0,
                box: SIMD2(Int32(x0), Int32(y0)), shift: .zero,
                frameOrigin: SIMD2(Int32(area.x), Int32(area.y)),
                targetOrigin: SIMD2(Int32(target.x), Int32(target.y)), sourceOrigin: .zero,
                frame: Int32(stroke.frame), editsMap: brush.kind == .clone ? 0 : 1)

            guard let blit = commands.makeBlitCommandEncoder() else { continue }
            blit.copy(from: canvas, sourceSlice: 0, sourceLevel: 0,
                      sourceOrigin: MTLOrigin(x: target.x, y: target.y, z: 0),
                      sourceSize: MTLSize(width: target.x1 - target.x, height: target.y1 - target.y, depth: 1),
                      to: targetCopy, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
            if brush.kind == .clone {
                let shift = brush.cloneMode == .area
                    ? stroke.source
                    : SIMD2(Int32((Float(stroke.source.x) - dab.x).rounded()), Int32((Float(stroke.source.y) - dab.y).rounded()))
                parameters.shift = shift
                let sx0 = max(0, target.x + Int(shift.x)), sy0 = max(0, target.y + Int(shift.y))
                let sx1 = min(width, target.x1 + Int(shift.x)), sy1 = min(height, target.y1 + Int(shift.y))
                guard sx1 > sx0, sy1 > sy0 else { blit.endEncoding(); continue }
                parameters.sourceOrigin = SIMD2(Int32(sx0), Int32(sy0))
                blit.copy(from: canvas, sourceSlice: 0, sourceLevel: 0,
                          sourceOrigin: MTLOrigin(x: sx0, y: sy0, z: 0),
                          sourceSize: MTLSize(width: sx1 - sx0, height: sy1 - sy0, depth: 1),
                          to: sourceCopy, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
            }
            blit.endEncoding()

            guard let encoder = commands.makeComputeCommandEncoder() else { continue }
            encoder.setComputePipelineState(pipeline)
            let textures: [MTLTexture] = [canvas, targetCopy, sourceCopy, frameTexture ?? targetCopy, base, sourceMap, baseMap]
            for (index, texture) in textures.enumerated() { encoder.setTexture(texture, index: index) }
            encoder.setBytes(&parameters, length: MemoryLayout<Parameters>.stride, index: 0)
            let w = pipeline.threadExecutionWidth
            let h = max(1, pipeline.maxTotalThreadsPerThreadgroup / w)
            encoder.dispatchThreads(MTLSize(width: x1 - x0, height: y1 - y0, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
            encoder.endEncoding()
        }
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw StackError.metal(error.localizedDescription) }
    }

    // MARK: - Undo tiles

    private var bytesPerPixel: Int { bits == 8 ? 4 : 8 }

    private func tileRegion(_ key: Int) -> MTLRegion {
        let perRow = (width + Self.tile - 1) / Self.tile
        let x = (key % perRow) * Self.tile, y = (key / perRow) * Self.tile
        return MTLRegionMake2D(x, y, min(Self.tile, width - x), min(Self.tile, height - y))
    }

    /// Keeps the tiles a dab is about to change, the first time a stroke touches them.
    private func save(_ xs: Range<Int>, _ ys: Range<Int>, into saved: inout [Int: TileSnapshot]) {
        let perRow = (width + Self.tile - 1) / Self.tile
        for ty in ys.lowerBound / Self.tile...(ys.upperBound - 1) / Self.tile {
            for tx in xs.lowerBound / Self.tile...(xs.upperBound - 1) / Self.tile {
                let key = ty * perRow + tx
                guard saved[key] == nil else { continue }
                let region = tileRegion(key)
                var colors = Data(count: region.size.width * region.size.height * bytesPerPixel)
                var map = Data(count: region.size.width * region.size.height * 2)
                colors.withUnsafeMutableBytes {
                    canvas.getBytes($0.baseAddress!, bytesPerRow: region.size.width * bytesPerPixel, from: region, mipmapLevel: 0)
                }
                map.withUnsafeMutableBytes {
                    sourceMap.getBytes($0.baseAddress!, bytesPerRow: region.size.width * 2, from: region, mipmapLevel: 0)
                }
                saved[key] = TileSnapshot(canvas: colors, map: map)
            }
        }
    }

    private func restore(_ snapshots: [Int: TileSnapshot]) {
        for (key, snapshot) in snapshots {
            let region = tileRegion(key)
            snapshot.canvas.withUnsafeBytes {
                canvas.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!,
                               bytesPerRow: region.size.width * bytesPerPixel)
            }
            snapshot.map.withUnsafeBytes {
                sourceMap.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!,
                                  bytesPerRow: region.size.width * 2)
            }
        }
    }

    // MARK: - Reading back

    /// The frame the pixel comes from now.
    public func sourceIndex(x: Int, y: Int) -> Int {
        guard x >= 0, y >= 0, x < width, y < height else { return 0 }
        return lock.withLock {
            var value: UInt16 = 0
            sourceMap.getBytes(&value, bytesPerRow: 2, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
            return Int(value)
        }
    }

    /// The retouched image.
    public func exportImage() -> RasterImage {
        lock.withLock {
            var data = Data(count: width * height * bytesPerPixel)
            data.withUnsafeMutableBytes {
                canvas.getBytes($0.baseAddress!, bytesPerRow: width * bytesPerPixel,
                                from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
            return RasterImage(width: width, height: height, bitsPerComponent: bits, channels: 4,
                               colorSpace: colorSpace, data: data)
        }
    }

    /// The image the stack made, before any stroke.
    public func baseImage() -> RasterImage {
        lock.withLock {
            var data = Data(count: width * height * bytesPerPixel)
            data.withUnsafeMutableBytes {
                base.getBytes($0.baseAddress!, bytesPerRow: width * bytesPerPixel,
                              from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
            return RasterImage(width: width, height: height, bitsPerComponent: bits, channels: 4,
                               colorSpace: colorSpace, data: data)
        }
    }
}

extension FocusStacker {
    /// A retouching session for the result of `stack(frames, ...)`, with the same
    /// frames in the same order.
    public func makeRetouchSession(frames: [URL], result: StackResult) throws -> RetouchSession {
        try RetouchSession(metal: metal, frames: frames, result: result)
    }
}
