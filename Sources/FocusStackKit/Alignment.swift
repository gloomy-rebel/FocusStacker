import Foundation

/// Single-channel float image used for registration.
struct GrayImage: Sendable {
    let width: Int
    let height: Int
    var pixels: [Float]

    init(width: Int, height: Int, pixels: [Float]) {
        precondition(pixels.count == width * height)
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Luma of `image`, box-averaged over `factor`×`factor` blocks. Values in 0...1.
    init(_ image: RasterImage, factor: Int) {
        let width = image.width / factor
        let height = image.height / factor
        var pixels = [Float](repeating: 0, count: width * height)
        let sourceWidth = image.width
        let channels = image.channels

        func fill<T: FixedWidthInteger & UnsignedInteger>(_ type: T.Type) {
            let norm = 1 / (Float(T.max) * Float(factor * factor))
            image.data.withUnsafeBytes { raw in
                let source = raw.bindMemory(to: T.self)
                pixels.withUnsafeMutableBufferPointer { out in
                    for y in 0..<height {
                        for x in 0..<width {
                            var sum: Float = 0
                            for dy in 0..<factor {
                                var i = ((y * factor + dy) * sourceWidth + x * factor) * channels
                                for _ in 0..<factor {
                                    if channels == 4 {
                                        sum += 0.25 * Float(source[i]) + 0.65 * Float(source[i + 1])
                                            + 0.1 * Float(source[i + 2])
                                    } else {
                                        sum += Float(source[i])
                                    }
                                    i += channels
                                }
                            }
                            out[y * width + x] = sum * norm
                        }
                    }
                }
            }
        }
        if image.bitsPerComponent == 8 { fill(UInt8.self) } else { fill(UInt16.self) }
        self.init(width: width, height: height, pixels: pixels)
    }

    /// How much each pixel should count when registering: close to 1 on crisp
    /// detail and close to 0 on flat or defocused areas.
    func sharpnessWeights() -> [Float] {
        var out = [Float](repeating: 0.01, count: width * height)
        guard width > 2, height > 2 else { return out }
        let knee: Float = 0.03 * 0.03
        for y in 1..<height - 1 {
            for x in 1..<width - 1 {
                let i = y * width + x
                let h = 2 * pixels[i] - pixels[i - 1] - pixels[i + 1]
                let v = 2 * pixels[i] - pixels[i - width] - pixels[i + width]
                let energy = h * h + v * v
                out[i] += energy / (energy + knee)
            }
        }
        return out
    }

    func halved() -> GrayImage {
        let w = width / 2, h = height / 2
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let i = 2 * y * width + 2 * x
                out[y * w + x] = 0.25 * (pixels[i] + pixels[i + 1] + pixels[i + width] + pixels[i + width + 1])
            }
        }
        return GrayImage(width: w, height: h, pixels: out)
    }
}

/// Multi-resolution copies of a frame, finest first.
struct Pyramid: Sendable {
    let levels: [GrayImage]
    /// `sharpnessWeights()` of every level.
    let weights: [[Float]]
    /// Size of one pixel of the finest level in full-resolution pixels.
    let factor: Int

    /// Registration runs on images no wider or taller than this.
    private static let workingSize = 1600
    private static let minimumSize = 48

    init(_ image: RasterImage) {
        let longest = max(image.width, image.height)
        factor = max(1, (longest + Self.workingSize - 1) / Self.workingSize)
        var levels = [GrayImage(image, factor: factor)]
        while min(levels.last!.width, levels.last!.height) >= 2 * Self.minimumSize {
            levels.append(levels.last!.halved())
        }
        self.levels = levels
        weights = levels.map { $0.sharpnessWeights() }
    }
}

/// Direct (intensity based) registration: Gauss-Newton over a pyramid, solving
/// for a similarity transform. A gain and offset are fitted along with it so
/// that brightness changes do not pull the geometry.
///
/// Pixels count in proportion to their sharpness, so that two consecutive
/// frames are matched on the plane they have in focus, which is what ends up in
/// the stack. This matters with handheld shots, where parallax makes near and
/// far objects move differently. Residuals are also Huber-weighted.
enum Registration {
    private static let parameters = 6
    private static let huber: Float = 0.08
    private static let maximumIterations = 40

    private struct NormalEquations {
        var h = [Double](repeating: 0, count: 36)
        var g = [Double](repeating: 0, count: 6)
        var count = 0

        mutating func add(_ other: NormalEquations) {
            for i in 0..<36 { h[i] += other.h[i] }
            for i in 0..<6 { g[i] += other.g[i] }
            count += other.count
        }
    }

    /// Finds `T` such that `moving(T(q))` matches `reference(q)`, with `q`
    /// measured in full-resolution pixels from the image center, and the
    /// brightness ratio between both.
    static func estimate(reference: Pyramid, moving: Pyramid) -> FrameAlignment {
        var transform = SimilarityTransform.identity  // translation in finest-level pixels
        var gain = 1.0, offset = 0.0

        for level in stride(from: reference.levels.count - 1, through: 0, by: -1) {
            let r = reference.levels[level]
            let m = moving.levels[level]
            let levelScale = Double(1 << level)

            for _ in 0..<maximumIterations {
                var local = transform
                local.tx /= levelScale
                local.ty /= levelScale
                let equations = accumulate(r, m, reference.weights[level], local, Float(gain), Float(offset))
                guard equations.count > parameters * 10,
                      let delta = solve(equations.h, equations.g) else { break }

                transform.a -= delta[0]
                transform.b -= delta[1]
                transform.tx -= delta[2] * levelScale
                transform.ty -= delta[3] * levelScale
                gain -= delta[4]
                offset -= delta[5]

                // Largest displacement this step caused, in pixels of this level.
                let radius = Double(max(r.width, r.height)) / 2
                let motion = (abs(delta[0]) + abs(delta[1])) * radius + abs(delta[2]) + abs(delta[3])
                if motion < 0.005 { break }
            }
        }

        let ratio = brightnessRatio(reference.levels[0], moving.levels[0], transform)
        transform.tx *= Double(reference.factor)
        transform.ty *= Double(reference.factor)
        return FrameAlignment(transform: transform, gain: ratio)
    }

    /// Ratio of mean brightness over the overlap. Unlike the fitted gain, it is
    /// not biased by differences in blur, which change contrast but not the mean.
    private static func brightnessRatio(
        _ reference: GrayImage, _ moving: GrayImage, _ transform: SimilarityTransform
    ) -> Double {
        let width = reference.width, height = reference.height
        let cx = Double(width - 1) / 2, cy = Double(height - 1) / 2
        let usable: ClosedRange<Float> = 0.01...0.97  // skip crushed and clipped pixels
        var referenceSum = 0.0, movingSum = 0.0
        for y in stride(from: 0, to: height, by: 3) {
            for x in stride(from: 0, to: width, by: 3) {
                let p = transform.apply(Double(x) - cx, Double(y) - cy)
                let u = Int((p.x + cx).rounded()), v = Int((p.y + cy).rounded())
                guard u >= 0, v >= 0, u < width, v < height else { continue }
                let a = reference.pixels[y * width + x], b = moving.pixels[v * width + u]
                guard usable.contains(a), usable.contains(b) else { continue }
                referenceSum += Double(a)
                movingSum += Double(b)
            }
        }
        return referenceSum > 0 && movingSum > 0 ? movingSum / referenceSum : 1
    }

    private static func accumulate(
        _ reference: GrayImage, _ moving: GrayImage, _ weights: [Float],
        _ transform: SimilarityTransform, _ gain: Float, _ offset: Float
    ) -> NormalEquations {
        let bands = 24
        let results = UnsafeMutablePointer<NormalEquations>.allocate(capacity: bands)
        results.initialize(repeating: NormalEquations(), count: bands)
        defer {
            results.deinitialize(count: bands)
            results.deallocate()
        }
        nonisolated(unsafe) let output = results

        DispatchQueue.concurrentPerform(iterations: bands) { band in
            let first = reference.height * band / bands
            let last = reference.height * (band + 1) / bands
            output[band] = accumulate(reference, moving, weights, transform, gain, offset, rows: first..<last)
        }

        var total = NormalEquations()
        for band in 0..<bands { total.add(results[band]) }
        return total
    }

    private static func accumulate(
        _ reference: GrayImage, _ moving: GrayImage, _ weights: [Float],
        _ transform: SimilarityTransform, _ gain: Float, _ offset: Float, rows: Range<Int>
    ) -> NormalEquations {
        var result = NormalEquations()
        let width = reference.width, height = reference.height
        let cx = Float(width - 1) / 2, cy = Float(height - 1) / 2
        let a = Float(transform.a), b = Float(transform.b)
        let tx = Float(transform.tx), ty = Float(transform.ty)
        let maxU = Float(width - 3), maxV = Float(height - 3)

        reference.pixels.withUnsafeBufferPointer { ref in
            moving.pixels.withUnsafeBufferPointer { mov in
                @inline(__always) func sample(_ x0: Int, _ y0: Int, _ fx: Float, _ fy: Float) -> Float {
                    let i = y0 * width + x0
                    let top = mov[i] + (mov[i + 1] - mov[i]) * fx
                    let bottom = mov[i + width] + (mov[i + width + 1] - mov[i + width]) * fx
                    return top + (bottom - top) * fy
                }

                for y in rows {
                    // Per-row accumulation in Float, then folded into Double totals.
                    var h = [Float](repeating: 0, count: 36)
                    var g = [Float](repeating: 0, count: 6)
                    let qy = Float(y) - cy
                    for x in 0..<width {
                        let qx = Float(x) - cx
                        let u = a * qx - b * qy + tx + cx
                        let v = b * qx + a * qy + ty + cy
                        if !(u >= 1 && v >= 1 && u < maxU && v < maxV) { continue }
                        let x0 = Int(u), y0 = Int(v)
                        let fx = u - Float(x0), fy = v - Float(y0)
                        let ix = 0.5 * (sample(x0 + 1, y0, fx, fy) - sample(x0 - 1, y0, fx, fy))
                        let iy = 0.5 * (sample(x0, y0 + 1, fx, fy) - sample(x0, y0 - 1, fx, fy))
                        let value = ref[y * width + x]
                        let error = sample(x0, y0, fx, fy) - (gain * value + offset)
                        let robust = abs(error) <= huber ? 1 : huber / abs(error)
                        let weight = robust * weights[y * width + x]
                        let j: (Float, Float, Float, Float, Float, Float) = (
                            ix * qx + iy * qy, iy * qx - ix * qy, ix, iy, -value, -1)
                        withUnsafeBytes(of: j) { raw in
                            let jacobian = raw.bindMemory(to: Float.self)
                            for row in 0..<6 {
                                let weighted = weight * jacobian[row]
                                g[row] += weighted * error
                                for column in row..<6 { h[row * 6 + column] += weighted * jacobian[column] }
                            }
                        }
                        result.count += 1
                    }
                    for row in 0..<6 {
                        result.g[row] += Double(g[row])
                        for column in row..<6 { result.h[row * 6 + column] += Double(h[row * 6 + column]) }
                    }
                }
            }
        }
        for row in 1..<6 {
            for column in 0..<row { result.h[row * 6 + column] = result.h[column * 6 + row] }
        }
        return result
    }

    /// Gaussian elimination with partial pivoting and a touch of damping.
    private static func solve(_ h: [Double], _ g: [Double]) -> [Double]? {
        var m = (0..<parameters).map { row in Array(h[row * 6..<row * 6 + 6]) + [g[row]] }
        for i in 0..<parameters { m[i][i] *= 1 + 1e-6 }
        for column in 0..<parameters {
            let pivot = (column..<parameters).max { abs(m[$0][column]) < abs(m[$1][column]) }!
            guard abs(m[pivot][column]) > 1e-12 else { return nil }
            m.swapAt(column, pivot)
            for row in column + 1..<parameters {
                let factor = m[row][column] / m[column][column]
                for k in column...parameters { m[row][k] -= factor * m[column][k] }
            }
        }
        var x = [Double](repeating: 0, count: parameters)
        for row in stride(from: parameters - 1, through: 0, by: -1) {
            var sum = m[row][parameters]
            for k in row + 1..<parameters { sum -= m[row][k] * x[k] }
            x[row] = sum / m[row][row]
        }
        return x
    }

    /// Turns frame-to-next-frame estimates into reference-to-frame alignments.
    /// `steps[i]` relates frame `i` to frame `i + 1`.
    static func chain(_ steps: [FrameAlignment], reference: Int) -> [FrameAlignment] {
        var result = [FrameAlignment](repeating: .identity, count: steps.count + 1)
        for i in stride(from: reference + 1, through: steps.count, by: 1) {
            result[i] = steps[i - 1].composed(with: result[i - 1])
        }
        for i in stride(from: reference - 1, through: 0, by: -1) {
            result[i] = steps[i].inverse.composed(with: result[i + 1])
        }
        return result
    }

    /// Re-expresses exposures relative to a typical frame instead of the
    /// reference, which may happen to be unusually bright or dark.
    static func normalizingExposure(_ alignments: [FrameAlignment]) -> [FrameAlignment] {
        guard !alignments.isEmpty else { return alignments }
        let gain = alignments.map(\.gain).sorted()[alignments.count / 2]
        return alignments.map { FrameAlignment(transform: $0.transform, gain: $0.gain / gain) }
    }
}
