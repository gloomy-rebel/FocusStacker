import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import FocusStackKit

// MARK: - Synthetic images

/// Deterministic noise so that failures are reproducible.
struct Generator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Random 3×3 blocks: detail everywhere.
func texture(width: Int, height: Int, seed: UInt64 = 7) -> [Float] {
    var generator = Generator(state: seed)
    let cells = (0..<((width / 3 + 1) * (height / 3 + 1))).map { _ in Float.random(in: 0.1...0.9, using: &generator) }
    return (0..<width * height).map { i in cells[(i / width / 3) * (width / 3 + 1) + (i % width) / 3] }
}

func blur(_ pixels: [Float], width: Int, height: Int, radius: Int) -> [Float] {
    var current = pixels
    for horizontal in [true, false] {
        var next = current
        for y in 0..<height {
            for x in 0..<width {
                var sum: Float = 0
                for d in -radius...radius {
                    let sx = horizontal ? min(max(x + d, 0), width - 1) : x
                    let sy = horizontal ? y : min(max(y + d, 0), height - 1)
                    sum += current[sy * width + sx]
                }
                next[y * width + x] = sum / Float(2 * radius + 1)
            }
        }
        current = next
    }
    return current
}

func raster(_ gray: [Float], width: Int, height: Int, bits: Int = 8,
            space: CFString = CGColorSpace.sRGB) -> RasterImage {
    let data: Data
    if bits == 8 {
        data = Data(gray.flatMap { value -> [UInt8] in
            let v = UInt8((value * 255).rounded())
            return [v, v, v, 255]
        })
    } else {
        let words = gray.flatMap { value -> [UInt16] in
            let v = UInt16((value * 65535).rounded())
            return [v, v, v, 65535]
        }
        data = words.withUnsafeBytes { Data($0) }
    }
    return RasterImage(width: width, height: height, bitsPerComponent: bits, channels: 4,
                       colorSpace: CGColorSpace(name: space)!, data: data)
}

final class TemporaryDirectory {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("focusstack-\(UUID().uuidString)")
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }

    func write(_ image: RasterImage, _ name: String) throws -> URL {
        let file = url.appendingPathComponent(name)
        try ImageFile.write(image, to: file)
        return file
    }
}

/// Mean absolute error of the red channel, ignoring a margin around the borders.
func meanError(_ image: RasterImage, _ expected: [Float], margin: Int, columns: Range<Int>? = nil) -> Float {
    var sum: Float = 0
    var count = 0
    for y in margin..<image.height - margin {
        for x in columns ?? margin..<image.width - margin {
            let value = Float(image.data[(y * image.width + x) * 4]) / 255
            sum += abs(value - expected[y * image.width + x])
            count += 1
        }
    }
    return sum / Float(count)
}

// MARK: - Tests

@Test(arguments: [8, 16])
func pngRoundTripKeepsPixelsDepthAndProfile(bits: Int) throws {
    let directory = try TemporaryDirectory()
    let image = raster(texture(width: 32, height: 24), width: 32, height: 24,
                       bits: bits, space: CGColorSpace.adobeRGB1998)
    let loaded = try ImageFile.load(directory.write(image, "a.png"))

    #expect(loaded.width == 32 && loaded.height == 24)
    #expect(loaded.bitsPerComponent == bits)
    // ImageIO re-serializes the ICC profile, so compare what it means, not its bytes.
    let xyz = CGColorSpace(name: CGColorSpace.genericXYZ)!
    for color in [[1.0, 0, 0, 1], [0, 1, 0, 1], [0, 0, 1, 1], [0.5, 0.25, 0.75, 1]] {
        let convert = { (space: CGColorSpace) in
            CGColor(colorSpace: space, components: color.map { CGFloat($0) })!
                .converted(to: xyz, intent: .relativeColorimetric, options: nil)!.components!
        }
        for (a, b) in zip(convert(loaded.colorSpace), convert(image.colorSpace)) {
            #expect(abs(a - b) < 0.001)
        }
    }
    // The fourth channel is padding, so compare color only.
    let step = bits / 8
    let differences = loaded.data.indices.filter { $0 % (4 * step) < 3 * step && loaded.data[$0] != image.data[$0] }
    #expect(differences.isEmpty)
}

@Test func rejectsFilesThatAreNotPNG() throws {
    let directory = try TemporaryDirectory()
    let file = directory.url.appendingPathComponent("fake.png")
    let image = raster(texture(width: 16, height: 16), width: 16, height: 16).makeCGImage()!
    let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))

    #expect(throws: StackError.notPNG("fake.png")) { try ImageFile.load(file) }
}

@Test func rejectsFramesOfDifferentSize() throws {
    let directory = try TemporaryDirectory()
    let a = try directory.write(raster(texture(width: 64, height: 48), width: 64, height: 48), "a.png")
    let b = try directory.write(raster(texture(width: 64, height: 40), width: 64, height: 40), "b.png")
    #expect(throws: StackError.self) { try FocusStacker().stack([a, b]) }
}

@Test func sortsNamesNaturally() {
    let urls = ["f10.png", "f9.png", "f1.png"].map { URL(fileURLWithPath: "/tmp/\($0)") }
    #expect(ImageFile.sorted(urls).map(\.lastPathComponent) == ["f1.png", "f9.png", "f10.png"])
}

@Test func transformsComposeAndInvert() {
    let t = SimilarityTransform(a: 1.01, b: 0.02, tx: 5, ty: -3)
    let identity = t.composed(with: t.inverse)
    #expect(abs(identity.a - 1) < 1e-9 && abs(identity.b) < 1e-9)
    #expect(abs(identity.tx) < 1e-9 && abs(identity.ty) < 1e-9)
}

@Test func registrationRecoversAKnownTransform() {
    let width = 320, height = 240
    let scene = blur(texture(width: width, height: height, seed: 3), width: width, height: height, radius: 3)
    let truth = SimilarityTransform(a: 1.012, b: 0.006, tx: 7.5, ty: -4.25)

    // moving(truth(q)) == scene(q), so moving(p) == scene(truth⁻¹(p)).
    let inverse = truth.inverse
    let cx = Double(width - 1) / 2, cy = Double(height - 1) / 2
    var moved = [Float](repeating: 0.5, count: width * height)
    for y in 0..<height {
        for x in 0..<width {
            let q = inverse.apply(Double(x) - cx, Double(y) - cy)
            let u = q.x + cx, v = q.y + cy
            guard u >= 0, v >= 0, u < Double(width - 1), v < Double(height - 1) else { continue }
            let x0 = Int(u), y0 = Int(v)
            let fx = Float(u) - Float(x0), fy = Float(v) - Float(y0)
            let i = y0 * width + x0
            moved[y * width + x] = (scene[i] * (1 - fx) + scene[i + 1] * fx) * (1 - fy)
                + (scene[i + width] * (1 - fx) + scene[i + width + 1] * fx) * fy
        }
    }

    let estimate = Registration.estimate(
        reference: Pyramid(raster(scene, width: width, height: height)),
        moving: Pyramid(raster(moved.map { 0.9 * $0 }, width: width, height: height)))
    #expect(abs(estimate.transform.a - truth.a) < 0.001)
    #expect(abs(estimate.transform.b - truth.b) < 0.001)
    #expect(abs(estimate.transform.tx - truth.tx) < 0.15)
    #expect(abs(estimate.transform.ty - truth.ty) < 0.15)
    #expect(abs(estimate.gain - 0.9) < 0.01)
}

@Test func chainingStartsAtTheReferenceFrame() {
    let step = FrameAlignment(transform: SimilarityTransform(tx: 2, ty: 1), gain: 2)
    let chain = Registration.chain([step, step, step], reference: 2)
    #expect(chain.map(\.transform.tx) == [-4, -2, 0, 2])
    #expect(chain.map(\.gain) == [0.25, 0.5, 1, 2])
}

@Test func commonAreaExcludesPixelsWithoutData() {
    let area = FocusStacker.commonArea(
        width: 100, height: 80,
        transforms: [.identity, SimilarityTransform(tx: 10, ty: 0), SimilarityTransform(tx: -4, ty: -6)])
    #expect(area.x == 4 && area.width == 86)
    #expect(area.y == 6 && area.height == 74)
}

/// Three frames, each sharp in one vertical third and blurred elsewhere.
@Test(arguments: StackMethod.allCases)
func everyMethodRecoversASharpImage(method: StackMethod) throws {
    let width = 240, height = 160
    let sharp = texture(width: width, height: height)
    let soft = blur(sharp, width: width, height: height, radius: 4)
    let directory = try TemporaryDirectory()
    let frames = try (0..<3).map { band in
        let pixels = sharp.indices.map { ($0 % width) / (width / 3) == band ? sharp[$0] : soft[$0] }
        return try directory.write(raster(pixels, width: width, height: height), "\(band).png")
    }

    let result = try FocusStacker().stack(
        frames, options: StackOptions(method: method, radius: 4, smoothing: 2, align: false))

    #expect(result.image.width == width && result.image.height == height)
    // Well inside each third, away from the seams, the output matches the sharp scene.
    for band in 0..<3 {
        let columns = band * 80 + 20..<band * 80 + 60
        #expect(meanError(result.image, sharp, margin: 8, columns: columns) < 0.02, "band \(band)")
    }
    // A single input frame is much further from the truth.
    #expect(meanError(try ImageFile.load(frames[0]), sharp, margin: 8) > 0.08)

    if method == .depthMap {
        let depth = try #require(result.depthMap)
        let values = depth.data.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }
        for (band, expected) in [0.0, 0.5, 1.0].enumerated() {
            let value = Double(values[80 * width + band * 80 + 40]) / 65535
            #expect(abs(value - expected) < 0.1, "band \(band): \(value)")
        }
    } else {
        #expect(result.depthMap == nil)
    }
}

/// A textured square in front of a plain, noisy background whose brightness is
/// different in every frame, as defocused surroundings are. No frame has detail
/// there, so no part of it may look as if it came from somewhere else: a halo
/// around the square or a blotch in the distance.
@Test(arguments: StackMethod.allCases)
func plainBackgroundHasNoHaloAroundTheSubject(method: StackMethod) throws {
    let width = 800, height = 600
    let inside = { (x: Int, y: Int, margin: Int) in
        (300 - margin..<500 + margin).contains(x) && (200 - margin..<400 + margin).contains(y)
    }
    let side = 200
    let sharp = texture(width: side, height: side)
    let directory = try TemporaryDirectory()
    var generator = Generator(state: 11)
    // The square is sharp in the last frame only.
    let frames = try (0..<5).map { index in
        let radius = (4 - index) * 2
        let subject = radius == 0 ? sharp : blur(sharp, width: side, height: side, radius: radius)
        let pixels = (0..<width * height).map { i in
            inside(i % width, i / width, 0)
                ? subject[(i / width - 200) * side + i % width - 300]
                : 0.4 + 0.05 * Float(index) + Float.random(in: -0.008...0.008, using: &generator)
        }
        return try directory.write(raster(pixels, width: width, height: height), "\(index).png")
    }

    let result = try FocusStacker().stack(frames, options: StackOptions(method: method, align: false))

    // Mean of every block of the background, away from the edges of the square.
    var means: [Float] = []
    for top in stride(from: 0, to: height, by: 40) {
        for left in stride(from: 0, to: width, by: 40) {
            let corners = [(left, top), (left + 39, top), (left, top + 39), (left + 39, top + 39)]
            if corners.contains(where: { inside($0.0, $0.1, 24) }) { continue }
            var sum = 0
            for y in top..<top + 40 {
                for x in left..<left + 40 { sum += Int(result.image.data[(y * width + x) * 4]) }
            }
            means.append(Float(sum) / 1600 / 255)
        }
    }
    #expect(means.max()! - means.min()! < 0.02)

    // The square is still taken from the frame where it is sharp.
    var error: Float = 0
    for y in 220..<380 {
        for x in 320..<480 {
            error += abs(Float(result.image.data[(y * width + x) * 4]) / 255 - sharp[(y - 200) * side + x - 300])
        }
    }
    #expect(error / (160 * 160) < 0.02)
}

@Test(arguments: StackMethod.allCases)
func previewsFollowTheStackWithoutChangingIt(method: StackMethod) throws {
    let width = 240, height = 160
    let sharp = texture(width: width, height: height)
    let soft = blur(sharp, width: width, height: height, radius: 4)
    let directory = try TemporaryDirectory()
    let frames = try (0..<3).map { band in
        let pixels = sharp.indices.map { ($0 % width) / (width / 3) == band ? sharp[$0] : soft[$0] }
        return try directory.write(raster(pixels, width: width, height: height), "\(band).png")
    }
    let options = StackOptions(method: method, radius: 4, smoothing: 2, crop: false)
    let plain = try FocusStacker().stack(frames, options: options)
    var previews: [StackPreview] = []
    let watched = try FocusStacker().stack(frames, options: options, preview: { previews.append($0) })

    #expect(watched.image.data == plain.image.data)
    // One preview per frame and pass: alignment, then the stacking passes.
    let passes = method == .pyramid ? 2 : 3
    #expect(previews.map(\.frameIndex) == Array(repeating: [0, 1, 2], count: passes).flatMap { $0 })
    #expect(previews.prefix(3).allSatisfy { $0.stage == .aligning && $0.canvas == nil })
    // Images this small are not reduced, so the last composite is the result.
    let last = try #require(previews.last?.canvas)
    #expect(last.width == width && last.height == height)
    let difference = zip(last.data, watched.image.data).map { abs(Int($0) - Int($1)) }.max() ?? 255
    #expect(difference <= 1)
}

@Test(arguments: [
    (["es-MX"], Language.spanish),
    (["es-ES", "en-US"], .spanish),
    (["en-MX", "es-MX"], .english),
    (["fr-FR"], .english),
    (["ca-ES"], .english),
    (["zh-Hans-CN", "ja-JP"], .english),
    (["fr-FR", "es-ES"], .spanish),
    ([], .english),
])
func languageFollowsTheSystemAndDefaultsToEnglish(preferences: [String], expected: Language) {
    #expect(Language.preferred(from: preferences) == expected)
}

@Test(arguments: StackMethod.allCases)
func depthPreviewShadesFollowTheFocusOrder(method: StackMethod) throws {
    let width = 240, height = 160
    let sharp = texture(width: width, height: height)
    let soft = blur(sharp, width: width, height: height, radius: 4)
    let directory = try TemporaryDirectory()
    let frames = try (0..<3).map { band in
        let pixels = sharp.indices.map { ($0 % width) / (width / 3) == band ? sharp[$0] : soft[$0] }
        return try directory.write(raster(pixels, width: width, height: height), "\(band).png")
    }
    let options = StackOptions(method: method, radius: 4, smoothing: 2, align: false)
    let plain = try FocusStacker().stack(frames, options: options)
    var canvases: [RasterImage] = []
    let watched = try FocusStacker().stack(
        frames, options: options, previewStyle: .depthMap,
        preview: { if let canvas = $0.canvas { canvases.append(canvas) } })

    #expect(watched.image.data == plain.image.data)
    #expect(canvases.count == (method == .pyramid ? 3 : 6))
    /// Mean gray, from 0 to 1, well inside one third of a canvas.
    func shade(_ canvas: RasterImage, band: Int) -> Double {
        var sum = 0, count = 0
        for y in 20..<height - 20 {
            for x in band * 80 + 20..<band * 80 + 60 {
                sum += Int(canvas.data[(y * width + x) * 4])
                count += 1
            }
        }
        return Double(sum) / Double(count) / 255
    }
    // Once all frames are in, each third has the shade of its own frame.
    let found = canvases[2]
    for (band, expected) in [0.2, 0.6, 1.0].enumerated() {
        #expect(abs(shade(found, band: band) - expected) < 0.1, "band \(band): \(shade(found, band: band))")
    }
    // The first canvas knows only about the first frame, so nothing is later than it.
    #expect(shade(canvases[0], band: 0) > 0.9)
}

@Test func depthGraysSpreadOverTheDepthsPresent() {
    // Three neighboring frames near the end of a long series, and a pixel without detail.
    let samples: [SIMD2<Float>] = [[40, 1], [41, 1], [42, 1], [0, 0]]
    #expect(Previewer.grays(of: samples, lastDepth: 51) == [51, 153, 255, 0])
    // The depth that covers more area gets more of the scale around it.
    let uneven = Previewer.grays(of: [[10, 1], [20, 1], [30, 1], [30, 1], [30, 1], [30, 1]], lastDepth: 51)
    #expect(uneven[1] - uneven[0] < uneven[2] - uneven[1])
    // Partly covered pixels fade towards black, and no detail at all is black.
    #expect(Previewer.grays(of: [[5, 0.5], [6, 1]], lastDepth: 51) == [26, 255])
    #expect(Previewer.grays(of: [[0, 0]], lastDepth: 51) == [0])
}

@Test func focusOrderIsFoundForShuffledFrames() throws {
    // A tilted scene: eight stripes, each farther than the one before, so that a
    // frame focused on one of them blurs the others more the farther they are.
    let width = 320, height = 160, count = 8
    let sharp = texture(width: width, height: height)
    let blurred = (0..<count).map { $0 == 0 ? sharp : blur(sharp, width: width, height: height, radius: $0) }
    let directory = try TemporaryDirectory()
    // The name of the frame focused on each stripe, in focus order.
    let names = [3, 7, 1, 5, 0, 6, 2, 4]
    let inFocusOrder = try (0..<count).map { focused in
        let pixels = sharp.indices.map { i in blurred[abs((i % width) * count / width - focused)][i] }
        return try directory.write(raster(pixels, width: width, height: height), "\(names[focused]).png")
    }

    let stacker = try FocusStacker()
    var steps = 0
    let found = try stacker.focusOrder(of: ImageFile.sorted(inFocusOrder), progress: { _ in steps += 1 })
    #expect(found.map(\.lastPathComponent) == inFocusOrder.map(\.lastPathComponent)
            || found.map(\.lastPathComponent) == inFocusOrder.reversed().map(\.lastPathComponent))
    #expect(steps == 2)
    // Frames already in focus order are left as they are.
    #expect(try stacker.focusOrder(of: inFocusOrder) == inFocusOrder)
    #expect(try stacker.focusOrder(of: inFocusOrder.reversed()) == inFocusOrder.reversed())
}

@Test func focusOrderKeepsFramesItCannotTellApart() {
    let blank = [[Float]](repeating: [Float](repeating: 0, count: 12), count: 5)
    #expect(FocusOrder.order(of: blank) == [0, 1, 2, 3, 4])
    #expect(FocusOrder.order(of: [[1, 2], [3, 4]]) == [0, 1])
}

@Test func languageCanBeChangedWhileRunning() {
    let original = Language.current
    defer { Language.current = original }
    Language.current = .spanish
    #expect(localized("Open", "Abrir") == "Abrir")
    #expect(StackError.cancelled.errorDescription == "Proceso cancelado.")
    Language.current = .english
    #expect(StackError.cancelled.errorDescription == "Processing cancelled.")
}

@Test(arguments: StackMethod.allCases)
func stackingCanBeCancelled(method: StackMethod) throws {
    let directory = try TemporaryDirectory()
    let image = raster(texture(width: 64, height: 48), width: 64, height: 48)
    let frames = [try directory.write(image, "a.png"), try directory.write(image, "b.png")]
    #expect(throws: StackError.cancelled) {
        try FocusStacker().stack(frames, options: StackOptions(method: method, align: false), isCancelled: { true })
    }
}

// MARK: - Method C

/// Colored detail, so that mixing up channels would show.
func colorRaster(width: Int, height: Int, bits: Int, space: CFString) -> RasterImage {
    let channels = [1, 2, 3].map { texture(width: width, height: height, seed: UInt64($0)) }
    let values: [Float] = (0..<width * height).flatMap { i -> [Float] in
        [channels[0][i], channels[1][i], channels[2][i], 1]
    }
    let data = bits == 8
        ? Data(values.map { UInt8(($0 * 255).rounded()) })
        : values.map { UInt16(($0 * 65535).rounded()) }.withUnsafeBytes { Data($0) }
    return RasterImage(width: width, height: height, bitsPerComponent: bits, channels: 4,
                       colorSpace: CGColorSpace(name: space)!, data: data)
}

/// The color components of an image, ignoring the padding channel.
func components(_ image: RasterImage) -> [Int] {
    let values: [Int] = image.bitsPerComponent == 8
        ? image.data.map(Int.init)
        : image.data.withUnsafeBytes { $0.bindMemory(to: UInt16.self).map(Int.init) }
    return values.indices.filter { $0 % 4 != 3 }.map { values[$0] }
}

/// Splitting into bands and adding them back must not change anything.
@Test(arguments: [(8, 131, 97), (16, 131, 97), (8, 17, 11)])
func pyramidOfIdenticalFramesReturnsThem(bits: Int, width: Int, height: Int) throws {
    let directory = try TemporaryDirectory()
    let image = colorRaster(width: width, height: height, bits: bits, space: CGColorSpace.adobeRGB1998)
    let frames = try (0..<3).map { try directory.write(image, "\($0).png") }
    let original = components(try ImageFile.load(frames[0]))

    for smoothing in [0, 32] {
        let result = try FocusStacker().stack(
            frames, options: StackOptions(method: .pyramid, smoothing: smoothing, align: false))
        #expect(result.image.width == width && result.image.height == height)
        #expect(result.image.bitsPerComponent == bits)
        let difference = zip(components(result.image), original).map { abs($0 - $1) }.max() ?? .max
        #expect(difference <= 1, "smoothing \(smoothing): \(difference)")
    }
}

@Test func pyramidIgnoresTheRadiusAndTheFrameOrder() throws {
    let width = 240, height = 160
    let sharp = texture(width: width, height: height)
    let soft = blur(sharp, width: width, height: height, radius: 4)
    let directory = try TemporaryDirectory()
    let frames = try (0..<3).map { band in
        let pixels = sharp.indices.map { ($0 % width) / (width / 3) == band ? sharp[$0] : soft[$0] }
        return try directory.write(raster(pixels, width: width, height: height), "\(band).png")
    }
    func fuse(_ frames: [URL], radius: Int) throws -> RasterImage {
        try FocusStacker().stack(frames, options: StackOptions(method: .pyramid, radius: radius, align: false)).image
    }

    let reference = try fuse(frames, radius: 1)
    #expect(try fuse(frames, radius: 64).data == reference.data)
    // The noise is sampled from both ends and the middle, which are the same
    // frames in any order here.
    let shuffled = try fuse([frames[2], frames[0], frames[1]], radius: 1)
    let difference = zip(components(shuffled), components(reference)).map { abs($0 - $1) }.max() ?? .max
    #expect(difference <= 1)
}

/// With nothing to choose between, the frames are averaged rather than the
/// noisiest value taken, which would add grain.
@Test func pyramidReducesNoiseInPlainAreas() throws {
    let width = 320, height = 240
    let directory = try TemporaryDirectory()
    var generator = Generator(state: 5)
    let frames = try (0..<8).map { index in
        let pixels = (0..<width * height).map { _ in 0.5 + Float.random(in: -0.04...0.04, using: &generator) }
        return try directory.write(raster(pixels, width: width, height: height), "\(index).png")
    }
    func deviation(_ image: RasterImage) -> Double {
        let values = components(image).map(Double.init)
        let mean = values.reduce(0, +) / Double(values.count)
        return (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)).squareRoot()
    }

    let result = try FocusStacker().stack(frames, options: StackOptions(method: .pyramid, align: false))
    #expect(deviation(result.image) < 0.7 * deviation(try ImageFile.load(frames[0])))
}

/// A shifted frame has no data along one side, where alignment repeats its edge
/// pixels as streaks. They must not be taken as detail.
@Test func pyramidIgnoresPixelsWithoutData() throws {
    let width = 320, height = 240, margin = 48
    let wide = width + 2 * margin
    let scene = texture(width: wide, height: height + 2 * margin)
    // The part of the scene seen by a frame shifted by (dx, dy).
    func view(_ dx: Int, _ dy: Int) -> [Float] {
        (0..<width * height).map { i in
            scene[(i / width + margin - dy) * wide + i % width + margin - dx]
        }
    }
    let shifts = [(37, 0), (0, 0), (0, -23)]
    let directory = try TemporaryDirectory()
    let frames = try shifts.enumerated().map { index, shift in
        try directory.write(raster(view(shift.0, shift.1), width: width, height: height), "\(index).png")
    }
    let alignments = shifts.map {
        FrameAlignment(transform: SimilarityTransform(tx: Double($0.0), ty: Double($0.1)))
    }

    let result = try FocusStacker().stack(
        frames, options: StackOptions(method: .pyramid, crop: false), alignments: alignments)
    #expect(meanError(result.image, view(0, 0), margin: 0) < 0.005)
}
