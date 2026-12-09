import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Reading and writing image files.
public enum ImageFile {
    /// Size, depth and profile of a frame once decoded.
    public struct Info: Sendable {
        public let width: Int
        public let height: Int
        public let bitsPerComponent: Int
        public let colorSpace: CGColorSpace
    }

    /// The stored size and EXIF orientation of one frame. Frames of the same
    /// stored size are all turned like it, because a camera pointing straight
    /// down can change the orientation it records from one shot to the next.
    struct Turn: Sendable {
        let width: Int
        let height: Int
        let orientation: Int
    }

    private static let photographicIdentifiers = [
        "public.jpeg", "public.png", "public.tiff", "public.heic", "public.heif", "public.avif",
        "public.jpeg-xl", "public.jpeg-2000", "org.webmproject.webp", "com.adobe.photoshop-image",
        "com.microsoft.bmp", "com.truevision.tga-image", "com.ilm.openexr-image", "public.radiance",
    ]

    /// The formats frames can be read from, as far as this system decodes them:
    /// photographic ones and every camera RAW.
    public static let readableTypes: [UTType] = {
        let system = (CGImageSourceCopyTypeIdentifiers() as? [String] ?? []).compactMap { UTType($0) }
        return system.filter { $0.conforms(to: .rawImage) || photographicIdentifiers.contains($0.identifier) }
    }()

    /// Whether the file is a camera RAW, which is developed rather than decoded.
    public static func isRAW(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String) else { return false }
        if type.conforms(to: .rawImage) { return true }
        // Several RAW formats are TIFF files underneath.
        return type == .tiff && UTType(filenameExtension: url.pathExtension)?.conforms(to: .rawImage) == true
    }

    private static func open(_ url: URL) throws -> (image: CGImage, orientation: Int) {
        let name = url.lastPathComponent
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source) else {
            throw StackError.cannotRead(name)
        }
        guard readableTypes.contains(where: { $0.identifier == type as String }) else {
            throw StackError.unsupportedFormat(name)
        }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        var options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard var image = CGImageSourceCreateImageAtIndex(source, index, options as CFDictionary) else {
            throw StackError.cannotRead(name)
        }
        if let space = image.colorSpace, CGColorSpaceUsesITUR_2100TF(space) {
            // PQ and HLG files are taken in their standard range version.
            options[kCGImageSourceDecodeRequest] = kCGImageSourceDecodeToSDR
            image = CGImageSourceCreateImageAtIndex(source, index, options as CFDictionary) ?? image
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let orientation = properties?[kCGImagePropertyOrientation] as? Int ?? 1
        return (image, (1...8).contains(orientation) ? orientation : 1)
    }

    /// The depth and color space a frame is decoded into: its own RGB profile
    /// when it has one that can be drawn into.
    private static func target(for image: CGImage) -> (bits: Int, colorSpace: CGColorSpace) {
        let bits = image.bitsPerComponent > 8 ? 16 : 8
        let wide = CGColorSpace(name: CGColorSpace.adobeRGB1998)!
        let standard = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let space = image.colorSpace else { return (bits, standard) }
        // Floating point and HDR values outside the integer range are clipped.
        if image.bitmapInfo.contains(.floatComponents)
            || CGColorSpaceUsesExtendedRange(space) || CGColorSpaceUsesITUR_2100TF(space) {
            return (16, wide)
        }
        if space.model == .cmyk { return (bits, wide) }
        // Grayscale, indexed and other files that are not RGB become sRGB.
        return (bits, space.model == .rgb && space.supportsOutput ? space : standard)
    }

    private static func orientation(of image: CGImage, own: Int, following turn: Turn?) -> Int {
        guard let turn, turn.width == image.width, turn.height == image.height else { return own }
        return turn.orientation
    }

    static func turn(of url: URL) throws -> Turn {
        if isRAW(url) { return try RawDevelopment.turn(of: url) }
        let (image, orientation) = try open(url)
        return Turn(width: image.width, height: image.height, orientation: orientation)
    }

    public static func info(at url: URL) throws -> Info {
        try info(at: url, following: nil)
    }

    static func info(
        at url: URL, following turn: Turn?, developing settings: RawDevelopment.Settings? = nil
    ) throws -> Info {
        if isRAW(url) { return try RawDevelopment.info(at: url, following: turn, settings: settings) }
        let (image, own) = try open(url)
        let target = target(for: image)
        // Orientations 5 to 8 swap the sides.
        let sideways = orientation(of: image, own: own, following: turn) > 4
        return Info(
            width: sideways ? image.height : image.width, height: sideways ? image.width : image.height,
            bitsPerComponent: target.bits, colorSpace: target.colorSpace)
    }

    /// Turns what is drawn in a `width` by `height` rectangle upright.
    private static func transform(for orientation: Int, width: Int, height: Int) -> CGAffineTransform {
        let w = CGFloat(width), h = CGFloat(height)
        return switch orientation {
        case 2: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)
        case 3: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case 4: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)
        case 5: CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: h, ty: w)
        case 6: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)
        case 7: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case 8: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0)
        default: .identity
        }
    }

    /// Loads an image as upright RGBX. Transparency is composited over black.
    public static func load(_ url: URL) throws -> RasterImage {
        try load(url, following: nil)
    }

    static func load(
        _ url: URL, following turn: Turn?, developing settings: RawDevelopment.Settings? = nil
    ) throws -> RasterImage {
        if isRAW(url) { return try RawDevelopment.load(url, following: turn, settings: settings) }
        return try autoreleasepool {
            let (image, own) = try open(url)
            let (bits, colorSpace) = target(for: image)
            let orientation = orientation(of: image, own: own, following: turn)
            let width = orientation > 4 ? image.height : image.width
            let height = orientation > 4 ? image.width : image.height
            let bytesPerRow = width * 4 * bits / 8
            var data = Data(count: bytesPerRow * height)
            var bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
            if bits == 16 { bitmapInfo |= CGBitmapInfo.byteOrder16Little.rawValue }

            let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height,
                    bitsPerComponent: bits, bytesPerRow: bytesPerRow,
                    space: colorSpace, bitmapInfo: bitmapInfo) else { return false }
                // The buffer starts zeroed, so the default blend mode composites over black.
                context.interpolationQuality = .none
                context.concatenate(transform(for: orientation, width: image.width, height: image.height))
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                return true
            }
            guard drawn else { throw StackError.cannotRead(url.lastPathComponent) }
            return RasterImage(
                width: width, height: height, bitsPerComponent: bits,
                channels: 4, colorSpace: colorSpace, data: data)
        }
    }

    public static func write(_ image: RasterImage, to url: URL) throws {
        let name = url.lastPathComponent
        guard url.pathExtension.lowercased() == "png" else {
            throw StackError.invalidOption(localized("The output must end in .png: \(name)", "La salida debe terminar en .png: \(name)"))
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
