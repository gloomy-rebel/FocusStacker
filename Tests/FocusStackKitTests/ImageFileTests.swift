import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import FocusStackKit

// MARK: - Helpers

/// Writes with ImageIO directly, to read formats and tags the library does not write.
func save(_ image: CGImage, as type: String, to url: URL, properties: [CFString: Any] = [:]) throws {
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
}

/// Smooth horizontal and vertical ramps, which lossy formats keep closely.
func ramp(width: Int, height: Int, bits: Int = 8, space: CFString = CGColorSpace.adobeRGB1998) -> RasterImage {
    var values: [Float] = []
    for y in 0..<height {
        for x in 0..<width {
            values += [0.2 + 0.6 * Float(x) / Float(width), 0.2 + 0.6 * Float(y) / Float(height), 0.5, 1]
        }
    }
    let data: Data
    if bits == 8 {
        data = Data(values.map { UInt8(($0 * 255).rounded()) })
    } else {
        data = values.map { UInt16(($0 * 65535).rounded()) }.withUnsafeBufferPointer { Data(buffer: $0) }
    }
    return RasterImage(width: width, height: height, bitsPerComponent: bits, channels: 4,
                       colorSpace: CGColorSpace(name: space)!, data: data)
}

/// Mean difference of the color components of two images of the same size and depth, 0 to 1.
func difference(_ a: RasterImage, _ b: RasterImage) -> Float {
    let first = components(a), second = components(b)
    let total = zip(first, second).reduce(0) { $0 + abs($1.0 - $1.1) }
    let scale = a.bitsPerComponent == 8 ? 255 : 65535
    return Float(total) / Float(first.count * scale)
}

// MARK: - Reading

@Test(arguments: [
    ("public.png", "png"), ("public.tiff", "tif"), ("com.adobe.photoshop-image", "psd"),
])
func losslessFormatsAreReadExactly(type: String, suffix: String) throws {
    let directory = try TemporaryDirectory()
    for bits in [8, 16] {
        let image = ramp(width: 40, height: 24, bits: bits)
        let file = directory.url.appendingPathComponent("a\(bits).\(suffix)")
        try save(try #require(image.makeCGImage()), as: type, to: file)

        let info = try ImageFile.info(at: file)
        let loaded = try ImageFile.load(file)

        #expect(info.width == 40 && info.height == 24 && info.bitsPerComponent == bits)
        #expect(loaded.bitsPerComponent == bits)
        #expect(loaded.colorSpace.copyICCData() == info.colorSpace.copyICCData())
        #expect(difference(loaded, image) < (bits == 8 ? 0.001 : 0.0001))
    }
}

@Test(arguments: [
    ("public.jpeg", "jpg"), ("public.heic", "heic"), ("public.avif", "avif"),
    ("public.jpeg-2000", "jp2"), ("com.microsoft.bmp", "bmp"), ("com.truevision.tga-image", "tga"),
])
func otherPhotographicFormatsAreRead(type: String, suffix: String) throws {
    let directory = try TemporaryDirectory()
    let image = ramp(width: 128, height: 96, space: CGColorSpace.sRGB)
    let file = directory.url.appendingPathComponent("a.\(suffix)")
    try save(try #require(image.makeCGImage()), as: type, to: file)

    let loaded = try ImageFile.load(file)

    #expect(loaded.width == 128 && loaded.height == 96 && loaded.bitsPerComponent == 8)
    #expect(difference(loaded, image) < 0.02)
}

@Test func floatingPointImagesAreClippedIntoSixteenBits() throws {
    let directory = try TemporaryDirectory()
    let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    let context = try #require(CGContext(
        data: nil, width: 16, height: 8, bitsPerComponent: 32, bytesPerRow: 0, space: linear,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue))
    context.setFillColor(try #require(CGColor(colorSpace: linear, components: [4, 4, 4, 1])))
    context.fill(CGRect(x: 0, y: 0, width: 16, height: 8))
    let file = directory.url.appendingPathComponent("bright.exr")
    try save(try #require(context.makeImage()), as: "com.ilm.openexr-image", to: file)

    let loaded = try ImageFile.load(file)

    #expect(loaded.bitsPerComponent == 16)
    #expect(loaded.colorSpace.name == CGColorSpace.adobeRGB1998)
    #expect(components(loaded)[0] == 65535)
}

@Test func radianceHDRFilesAreRead() throws {
    let directory = try TemporaryDirectory()
    let file = directory.url.appendingPathComponent("a.hdr")
    var data = Data("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y 4 +X 6\n".utf8)
    // Uncompressed pixels: mantissas and a shared exponent, here white (1, 1, 1).
    for _ in 0..<24 { data.append(contentsOf: [128, 128, 128, 129]) }
    try data.write(to: file)

    let loaded = try ImageFile.load(file)

    #expect(loaded.width == 6 && loaded.height == 4 && loaded.bitsPerComponent == 16)
    #expect(components(loaded)[0] > 64000)
}

@Test func cmykImagesBecomeRGB() throws {
    let directory = try TemporaryDirectory()
    let cmyk = CGColorSpaceCreateDeviceCMYK()
    let context = try #require(CGContext(
        data: nil, width: 16, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: cmyk,
        bitmapInfo: CGImageAlphaInfo.none.rawValue))
    context.setFillColor(try #require(CGColor(colorSpace: cmyk, components: [0, 0, 0, 0, 1])))
    context.fill(CGRect(x: 0, y: 0, width: 16, height: 8))
    let file = directory.url.appendingPathComponent("paper.tif")
    try save(try #require(context.makeImage()), as: "public.tiff", to: file)

    let loaded = try ImageFile.load(file)

    #expect(loaded.colorSpace.name == CGColorSpace.adobeRGB1998 && loaded.channels == 4)
    #expect(components(loaded)[0] > 230)
}

@Test func formatsThatAreNotPhotographicAreRejected() throws {
    let directory = try TemporaryDirectory()
    let file = directory.url.appendingPathComponent("a.gif")
    try save(try #require(ramp(width: 8, height: 8).makeCGImage()), as: "com.compuserve.gif", to: file)

    #expect(throws: StackError.unsupportedFormat("a.gif")) { try ImageFile.load(file) }
}

// MARK: - Orientation

/// Where each upright pixel comes from in a stored image with this EXIF orientation.
private func stored(_ x: Int, _ y: Int, orientation: Int, width: Int, height: Int) -> (x: Int, y: Int) {
    switch orientation {
    case 2: (width - 1 - x, y)
    case 3: (width - 1 - x, height - 1 - y)
    case 4: (x, height - 1 - y)
    case 5: (y, x)
    case 6: (y, height - 1 - x)
    case 7: (width - 1 - y, height - 1 - x)
    case 8: (width - 1 - y, x)
    default: (x, y)
    }
}

@Test(arguments: 1...8, ["public.tiff", "public.png"])
func theCameraOrientationIsApplied(orientation: Int, type: String) throws {
    let directory = try TemporaryDirectory()
    let image = ramp(width: 7, height: 5)
    let file = directory.url.appendingPathComponent("a.\(type == "public.png" ? "png" : "tif")")
    try save(try #require(image.makeCGImage()), as: type, to: file,
             properties: [kCGImagePropertyOrientation: orientation])

    let loaded = try ImageFile.load(file)

    let sideways = orientation > 4
    #expect(loaded.width == (sideways ? 5 : 7) && loaded.height == (sideways ? 7 : 5))
    let original = components(image), result = components(loaded)
    for y in 0..<loaded.height {
        for x in 0..<loaded.width {
            let from = stored(x, y, orientation: orientation, width: 7, height: 5)
            for channel in 0..<3 {
                let got = result[(y * loaded.width + x) * 3 + channel]
                let expected = original[(from.y * 7 + from.x) * 3 + channel]
                #expect(abs(got - expected) <= 1)
            }
        }
    }
}

@Test(arguments: [("public.jpeg", "jpg"), ("public.heic", "heic")])
func compressedPhotosAreTurnedOnce(type: String, suffix: String) throws {
    let directory = try TemporaryDirectory()
    let image = ramp(width: 128, height: 96, space: CGColorSpace.sRGB)
    let file = directory.url.appendingPathComponent("a.\(suffix)")
    try save(try #require(image.makeCGImage()), as: type, to: file,
             properties: [kCGImagePropertyOrientation: 6])

    let loaded = try ImageFile.load(file)

    #expect(loaded.width == 96 && loaded.height == 128)
    // Turned clockwise, the top left corner holds what was at the bottom left.
    let top = components(loaded), source = components(image)
    let bottomLeft = (95 * 128) * 3
    #expect(abs(top[0] - source[bottomLeft]) < 12 && abs(top[1] - source[bottomLeft + 1]) < 12)
}

@Test func aSeriesIsTurnedLikeItsMiddleFrame() throws {
    let directory = try TemporaryDirectory()
    let image = try #require(ramp(width: 64, height: 40).makeCGImage())
    let frames = try [6, 6, 1].enumerated().map { index, orientation in
        let file = directory.url.appendingPathComponent("f\(index).tif")
        try save(image, as: "public.tiff", to: file, properties: [kCGImagePropertyOrientation: orientation])
        return file
    }

    // The middle frame by name decides, whatever order the frames come in.
    let series = try FrameSeries([frames[2], frames[0], frames[1]])

    #expect(series.info.width == 40 && series.info.height == 64)
    #expect(try series.load(frames[2]).width == 40)
}

// MARK: - Choosing the series

private func touch(_ names: [String], in directory: TemporaryDirectory) throws {
    for name in names { try Data().write(to: directory.url.appendingPathComponent(name)) }
}

@Test(arguments: [
    // The camera's JPEG next to each RAW stays out.
    (["a.NEF", "a.JPG", "b.NEF", "b.JPG", "c.jpg", "notes.txt", "a.xmp"], ["a.NEF", "b.NEF"], 3),
    // Without RAW, the most frequent format; saved results stay out.
    (["f2.jpg", "f1.jpg", "f10.jpg", "other.png", "stacked_a.jpg", "apilado_c 2.jpg"], ["f1.jpg", "f2.jpg", "f10.jpg"], 3),
    // With as many of each, the format that keeps the most.
    (["a.jpg", "b.jpg", "a.tif", "b.tif"], ["a.tif", "b.tif"], 2),
    // Both spellings of an extension are one format.
    (["a.jpg", "b.jpeg", "c.png"], ["a.jpg", "b.jpeg"], 1),
    (["a.orf", "b.orf", "a.jpg"], ["a.orf", "b.orf"], 1),
    (["a.gif", "b.gif"], [String](), 0),
])
func oneSeriesIsPickedOutOfAFolder(files: [String], frames: [String], skipped: Int) throws {
    let directory = try TemporaryDirectory()
    try touch(files, in: directory)

    let selection = try ImageFile.selection(from: [directory.url])

    #expect(selection.frames.map(\.lastPathComponent) == frames)
    #expect(selection.skipped.count == skipped)
}

@Test func filesChosenByHandKeepResultsNames() throws {
    let directory = try TemporaryDirectory()
    try touch(["stacked_a.png", "stacked_b.png"], in: directory)
    let files = ["stacked_a.png", "stacked_b.png"].map { directory.url.appendingPathComponent($0) }

    #expect(try ImageFile.selection(from: files).frames.count == 2)
}

// MARK: - Writing

@Test(arguments: OutputFormat.available, [8, 16])
func everyOutputFormatRoundTrips(format: OutputFormat, bits: Int) throws {
    let directory = try TemporaryDirectory()
    let image = ramp(width: 128, height: 96, bits: bits)
    let file = directory.url.appendingPathComponent("a.\(format.fileExtensions[0])")

    try ImageFile.write(image, to: file, quality: 1)
    let loaded = try ImageFile.load(file)

    #expect(loaded.width == 128 && loaded.height == 96)
    let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
    #expect(CGImageSourceGetType(source) as String? == format.type.identifier)
    let written = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    // No transparency is added, except the opaque channel OpenEXR always has.
    #expect(format == .openEXR || [.none, .noneSkipLast, .noneSkipFirst].contains(written.alphaInfo))
    if format.keepsSixteenBits {
        #expect(loaded.bitsPerComponent == bits)
        #expect(difference(loaded, image) < 0.0001 + (bits == 8 ? 0.001 : 0))
    } else if loaded.bitsPerComponent == bits {
        #expect(difference(loaded, image) < 0.02)
    }
}

@Test func openEXRKeepsColorsOutsideSRGB() throws {
    let directory = try TemporaryDirectory()
    let space = CGColorSpace(name: CGColorSpace.adobeRGB1998)!
    let pixels: [UInt16] = (0..<64).flatMap { _ in [0, 60000, 0, 65535] }
    let image = RasterImage(width: 8, height: 8, bitsPerComponent: 16, channels: 4, colorSpace: space,
                            data: pixels.withUnsafeBytes { Data($0) })
    let file = directory.url.appendingPathComponent("green.exr")

    try ImageFile.write(image, to: file)

    #expect(try difference(ImageFile.load(file), image) < 0.005)
}

@Test func theExtensionChoosesTheFormat() throws {
    let directory = try TemporaryDirectory()
    #expect(OutputFormat(for: URL(fileURLWithPath: "/a.TIFF")) == .tiff)
    #expect(OutputFormat(for: URL(fileURLWithPath: "/a.jpeg")) == .jpeg)
    #expect(OutputFormat(for: URL(fileURLWithPath: "/a.webp")) == nil)
    #expect(throws: StackError.self) {
        try ImageFile.write(ramp(width: 8, height: 8), to: directory.url.appendingPathComponent("a.nef"))
    }
}

@Test func lowerQualityMakesSmallerFiles() throws {
    let directory = try TemporaryDirectory()
    let image = raster(texture(width: 256, height: 256), width: 256, height: 256)
    for format in OutputFormat.available where format.isLossy {
        let sizes = try [0.3, 1.0].map { quality in
            let file = directory.url.appendingPathComponent("q\(Int(quality * 10)).\(format.fileExtensions[0])")
            try ImageFile.write(image, to: file, quality: quality)
            return try Data(contentsOf: file).count
        }
        #expect(sizes[0] < sizes[1], "\(format.name)")
    }
}
