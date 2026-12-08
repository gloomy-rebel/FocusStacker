import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Decoded pixels in the image's own color space (no color conversion).
///
/// Color images are stored as RGBX (the fourth channel is ignored) and
/// grayscale images as a single channel, with 8 or 16 bits per component
/// in host byte order.
public struct RasterImage: @unchecked Sendable {
    public let width: Int
    public let height: Int
    public let bitsPerComponent: Int
    public let channels: Int
    public let colorSpace: CGColorSpace
    public var data: Data

    public var bytesPerPixel: Int { channels * bitsPerComponent / 8 }
    public var bytesPerRow: Int { width * bytesPerPixel }

    public init(width: Int, height: Int, bitsPerComponent: Int, channels: Int, colorSpace: CGColorSpace, data: Data) {
        precondition(bitsPerComponent == 8 || bitsPerComponent == 16)
        precondition(channels == 1 || channels == 4)
        precondition(data.count == width * height * channels * bitsPerComponent / 8)
        self.width = width
        self.height = height
        self.bitsPerComponent = bitsPerComponent
        self.channels = channels
        self.colorSpace = colorSpace
        self.data = data
    }

    private var bitmapInfo: CGBitmapInfo {
        var raw = (channels == 4 ? CGImageAlphaInfo.noneSkipLast : CGImageAlphaInfo.none).rawValue
        if bitsPerComponent == 16 { raw |= CGBitmapInfo.byteOrder16Little.rawValue }
        return CGBitmapInfo(rawValue: raw)
    }

    public func makeCGImage() -> CGImage? {
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: width, height: height,
            bitsPerComponent: bitsPerComponent, bitsPerPixel: bitsPerComponent * channels,
            bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: bitmapInfo,
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    public func cropped(x: Int, y: Int, width newWidth: Int, height newHeight: Int) -> RasterImage {
        precondition(x >= 0 && y >= 0 && x + newWidth <= width && y + newHeight <= height)
        if x == 0 && y == 0 && newWidth == width && newHeight == height { return self }
        let rowBytes = newWidth * bytesPerPixel
        var output = Data(count: rowBytes * newHeight)
        output.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                for row in 0..<newHeight {
                    let from = (y + row) * bytesPerRow + x * bytesPerPixel
                    destination.baseAddress!.advanced(by: row * rowBytes)
                        .copyMemory(from: source.baseAddress!.advanced(by: from), byteCount: rowBytes)
                }
            }
        }
        return RasterImage(
            width: newWidth, height: newHeight, bitsPerComponent: bitsPerComponent,
            channels: channels, colorSpace: colorSpace, data: output)
    }
}

/// PNG-only reading and writing through ImageIO.
public enum PNG {
    public struct Info {
        public let width: Int
        public let height: Int
        public let bitsPerComponent: Int
        public let colorSpace: CGColorSpace
    }

    private static func open(_ url: URL) throws -> (CGImageSource, CGImage) {
        let name = url.lastPathComponent
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source) else {
            throw StackError.cannotRead(name)
        }
        guard type as String == UTType.png.identifier else { throw StackError.notPNG(name) }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, options) else {
            throw StackError.cannotRead(name)
        }
        return (source, image)
    }

    /// The color space pixels are decoded into: the file's own RGB profile,
    /// or sRGB for grayscale, indexed and other non-RGB files.
    private static func workingColorSpace(for image: CGImage) -> CGColorSpace {
        if let space = image.colorSpace, space.model == .rgb, space.supportsOutput { return space }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }

    private static func info(for image: CGImage) -> Info {
        Info(
            width: image.width, height: image.height,
            bitsPerComponent: image.bitsPerComponent > 8 ? 16 : 8,
            colorSpace: workingColorSpace(for: image))
    }

    public static func info(at url: URL) throws -> Info {
        info(for: try open(url).1)
    }

    /// Loads a PNG as RGBX in its own color space. Transparency is composited over black.
    public static func load(_ url: URL) throws -> RasterImage {
        try autoreleasepool {
            let image = try open(url).1
            let info = info(for: image)
            let bytesPerRow = info.width * 4 * info.bitsPerComponent / 8
            var data = Data(count: bytesPerRow * info.height)
            var bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
            if info.bitsPerComponent == 16 { bitmapInfo |= CGBitmapInfo.byteOrder16Little.rawValue }

            let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(
                    data: buffer.baseAddress, width: info.width, height: info.height,
                    bitsPerComponent: info.bitsPerComponent, bytesPerRow: bytesPerRow,
                    space: info.colorSpace, bitmapInfo: bitmapInfo) else { return false }
                context.setBlendMode(.copy)
                if image.alphaInfo != .none && image.alphaInfo != .noneSkipLast && image.alphaInfo != .noneSkipFirst {
                    context.setBlendMode(.normal)
                }
                context.interpolationQuality = .none
                context.draw(image, in: CGRect(x: 0, y: 0, width: info.width, height: info.height))
                return true
            }
            guard drawn else { throw StackError.cannotRead(url.lastPathComponent) }
            return RasterImage(
                width: info.width, height: info.height, bitsPerComponent: info.bitsPerComponent,
                channels: 4, colorSpace: info.colorSpace, data: data)
        }
    }

    public static func write(_ image: RasterImage, to url: URL) throws {
        let name = url.lastPathComponent
        guard url.pathExtension.lowercased() == "png" else {
            throw StackError.invalidOption("La salida debe terminar en .png: \(name)")
        }
        guard let cgImage = image.makeCGImage(),
              let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StackError.cannotWrite(name)
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { throw StackError.cannotWrite(name) }
    }

    /// PNG files of a directory in natural name order (IMG_9 before IMG_10).
    public static func files(in directory: URL) throws -> [URL] {
        let contents = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        return sorted(contents.filter { $0.pathExtension.lowercased() == "png" })
    }

    public static func sorted(_ urls: [URL]) -> [URL] {
        urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}
