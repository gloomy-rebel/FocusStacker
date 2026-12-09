import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import FocusStackKit

// MARK: - A minimal DNG

/// An uncompressed DNG with an RGGB mosaic, enough for Apple's RAW decoder, which
/// refuses very small ones.
/// `neutral` is the white balance the camera recorded.
func dng(_ gray: [Float], width: Int, height: Int, neutral: [Double] = [0.5, 1, 0.65],
         orientation: Int = 1) -> Data {
    struct Entry {
        let tag: UInt16, type: UInt16, count: Int
        let bytes: [UInt8]
    }
    func little<T: FixedWidthInteger>(_ value: T) -> [UInt8] {
        withUnsafeBytes(of: value.littleEndian, Array.init)
    }
    func short(_ tag: UInt16, _ values: [Int]) -> Entry {
        Entry(tag: tag, type: 3, count: values.count, bytes: values.flatMap { little(UInt16($0)) })
    }
    func long(_ tag: UInt16, _ values: [Int]) -> Entry {
        Entry(tag: tag, type: 4, count: values.count, bytes: values.flatMap { little(UInt32($0)) })
    }
    func byte(_ tag: UInt16, _ values: [UInt8]) -> Entry {
        Entry(tag: tag, type: 1, count: values.count, bytes: values)
    }
    func ascii(_ tag: UInt16, _ text: String) -> Entry {
        Entry(tag: tag, type: 2, count: text.utf8.count + 1, bytes: Array(text.utf8) + [0])
    }
    func rational(_ tag: UInt16, _ values: [Double], signed: Bool) -> Entry {
        Entry(tag: tag, type: signed ? 10 : 5, count: values.count, bytes: values.flatMap {
            little(Int32(($0 * 10000).rounded())) + little(Int32(10000))
        })
    }

    // Red and blue come in dimmer than green, as behind a real color filter.
    var mosaic: [UInt8] = []
    for y in 0..<height {
        for x in 0..<width {
            let channel = y % 2 == 0 ? (x % 2 == 0 ? 0 : 1) : (x % 2 == 0 ? 1 : 2)
            mosaic += little(UInt16((Double(gray[y * width + x]) * [0.5, 1, 0.65][channel] * 65535).rounded()))
        }
    }

    var entries = [
        long(254, [0]), long(256, [width]), long(257, [height]), short(258, [16]), short(259, [1]),
        short(262, [32803]), ascii(271, "FocusStacker"), ascii(272, "Synthetic"), long(273, [0]),
        short(274, [orientation]), short(277, [1]), long(278, [height]), long(279, [mosaic.count]),
        short(284, [1]), short(33421, [2, 2]), byte(33422, [0, 1, 1, 2]),
        byte(50706, [1, 4, 0, 0]), byte(50707, [1, 1, 0, 0]), ascii(50708, "FocusStacker Synthetic"),
        byte(50710, [0, 1, 2]), short(50711, [1]), short(50714, [0]), long(50717, [65535]),
        long(50719, [0, 0]), long(50720, [width, height]),
        rational(50721, [3.2405, -1.5371, -0.4985, -0.9693, 1.8760, 0.0416, 0.0556, -0.2040, 1.0572], signed: true),
        rational(50728, neutral, signed: false), short(50778, [21]),
    ]
    // Values over four bytes follow the directory, and the mosaic follows them.
    let directoryEnd = 8 + 2 + entries.count * 12 + 4
    let overflow = entries.reduce(0) { $0 + ($1.bytes.count > 4 ? ($1.bytes.count + 1) / 2 * 2 : 0) }
    entries[8] = long(273, [directoryEnd + overflow])

    var file: [UInt8] = [0x49, 0x49] + little(UInt16(42)) + little(UInt32(8))
    var extra: [UInt8] = []
    file += little(UInt16(entries.count))
    for entry in entries {
        file += little(entry.tag) + little(entry.type) + little(UInt32(entry.count))
        if entry.bytes.count <= 4 {
            file += entry.bytes + [UInt8](repeating: 0, count: 4 - entry.bytes.count)
        } else {
            file += little(UInt32(directoryEnd + extra.count))
            extra += entry.bytes
            if extra.count % 2 == 1 { extra.append(0) }
        }
    }
    file += little(UInt32(0)) + extra + mosaic
    return Data(file)
}

private func writeDNG(_ gray: [Float], to directory: TemporaryDirectory, _ name: String,
                      width: Int = 640, height: Int = 480, neutral: [Double] = [0.5, 1, 0.65],
                      orientation: Int = 1) throws -> URL {
    let file = directory.url.appendingPathComponent(name)
    try dng(gray, width: width, height: height, neutral: neutral, orientation: orientation).write(to: file)
    return file
}

/// Light above, dark below, darker still on the right: shows any flip or turn.
private func corners(width: Int, height: Int) -> [Float] {
    (0..<width * height).map { i in
        let top = i / width < height / 2, left = i % width < width / 2
        return top ? (left ? 0.8 : 0.6) : (left ? 0.3 : 0.1)
    }
}

private func pixel(_ image: RasterImage, _ x: Int, _ y: Int) -> [Int] {
    let all = components(image)
    return Array(all[(y * image.width + x) * 3..<(y * image.width + x) * 3 + 3])
}

// MARK: - Tests

@Test func rawFilesAreDevelopedToSixteenBitAdobeRGB() throws {
    let directory = try TemporaryDirectory()
    let file = try writeDNG(corners(width: 640, height: 480), to: directory, "a.dng")

    #expect(ImageFile.isRAW(file))
    let info = try ImageFile.info(at: file)
    let image = try ImageFile.load(file)

    #expect(info.width == image.width && info.height == image.height)
    #expect(image.width == 640 && image.height == 480)
    #expect(image.bitsPerComponent == 16 && image.channels == 4)
    #expect(image.colorSpace.name == CGColorSpace.adobeRGB1998)
    // Rows run from the top, and the same file always develops the same.
    #expect(pixel(image, 100, 100)[1] > pixel(image, 500, 100)[1])
    #expect(pixel(image, 100, 100)[1] > pixel(image, 100, 380)[1])
    #expect(pixel(image, 100, 380)[1] > pixel(image, 500, 380)[1])
    #expect(try ImageFile.load(file).data == image.data)
}

@Test func rawFramesAreTurnedUpright() throws {
    let directory = try TemporaryDirectory()
    let file = try writeDNG(corners(width: 640, height: 480), to: directory, "a.dng", orientation: 6)

    let image = try ImageFile.load(file)

    #expect(image.width == 480 && image.height == 640)
    // Turned clockwise, the bright top left corner ends up top right.
    #expect(pixel(image, 380, 100)[1] > pixel(image, 100, 100)[1])
}

@Test func aRawSeriesSharesTheWhiteBalanceOfItsMiddleFrame() throws {
    let directory = try TemporaryDirectory()
    let gray = corners(width: 640, height: 480)
    let frames = [
        try writeDNG(gray, to: directory, "f0.dng", neutral: [0.8, 1, 0.4]),
        try writeDNG(gray, to: directory, "f1.dng"),
        try writeDNG(gray, to: directory, "f2.dng"),
    ]
    // On their own the first two look different...
    #expect(try difference(ImageFile.load(frames[0]), ImageFile.load(frames[1])) > 0.01)

    let series = try FrameSeries(frames)

    // ...and in a series they are developed alike, but for rounding.
    #expect(try difference(series.load(frames[0]), series.load(frames[1])) < 0.001)
}

@Test func rawCannotBeMixedWithOtherFormats() throws {
    let directory = try TemporaryDirectory()
    let raw = try writeDNG(corners(width: 640, height: 480), to: directory, "a.dng")
    let photo = try directory.write(ramp(width: 640, height: 480, bits: 16), "b.png")

    #expect(throws: StackError.self) { try FrameSeries([raw, photo]) }
}

@Test func aRawSeriesStacks() throws {
    let directory = try TemporaryDirectory()
    let sharp = texture(width: 640, height: 480)
    let soft = blur(sharp, width: 640, height: 480, radius: 3)
    let frames = try [0, 1].map { side in
        let pixels = sharp.indices.map { (($0 % 640 < 320) == (side == 0)) ? sharp[$0] : soft[$0] }
        return try writeDNG(pixels, to: directory, "f\(side).dng")
    }
    var options = StackOptions()
    options.align = false

    for method in StackMethod.allCases {
        options.method = method
        let result = try FocusStacker().stack(frames, options: options)

        #expect(result.image.bitsPerComponent == 16 && result.image.width == 640)
        #expect(result.image.colorSpace.name == CGColorSpace.adobeRGB1998)
    }
}

// MARK: - Real camera files

/// A folder of RAW files from a camera, to check them when there are some:
/// `FOCUSSTACK_RAW_SAMPLES=/path swift test --filter realCameraFiles`.
private let samples = ProcessInfo.processInfo.environment["FOCUSSTACK_RAW_SAMPLES"]

@Test(.enabled(if: samples != nil))
func realCameraFilesDevelop() throws {
    let folder = URL(fileURLWithPath: try #require(samples))
    let files = ImageFile.sorted(try FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]))
        .filter(ImageFile.isRAW)
    try #require(!files.isEmpty)

    for file in files {
        var start = Date()
        let info = try ImageFile.info(at: file)
        let headerTime = Date().timeIntervalSince(start)
        start = Date()
        let image = try ImageFile.load(file)
        let developTime = Date().timeIntervalSince(start)
        let values = components(image)
        let mean = Double(values.reduce(0, +)) / Double(values.count) / 65535

        print("\(file.lastPathComponent): \(image.width)×\(image.height), mean \(mean), "
              + "header \(headerTime) s, developed in \(developTime) s")
        #expect(info.width == image.width && info.height == image.height)
        #expect(mean > 0.02 && mean < 0.98)
        #expect(try ImageFile.load(file).data == image.data)
    }
}
