import CoreGraphics
import Foundation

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
