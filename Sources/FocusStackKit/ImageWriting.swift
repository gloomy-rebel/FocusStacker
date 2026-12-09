import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The formats a result can be saved in.
public enum OutputFormat: String, CaseIterable, Sendable {
    case tiff, png, jpeg, heic, avif, psd, jpeg2000, openEXR

    /// The formats this system can write.
    public static let available: [OutputFormat] = {
        let system = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        return allCases.filter { system.contains($0.type.identifier) }
    }()

    public var type: UTType {
        switch self {
        case .tiff: .tiff
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        case .avif: UTType("public.avif")!
        case .psd: UTType("com.adobe.photoshop-image")!
        case .jpeg2000: UTType("public.jpeg-2000")!
        case .openEXR: UTType("com.ilm.openexr-image")!
        }
    }

    /// The extensions that select the format, the usual one first.
    public var fileExtensions: [String] {
        switch self {
        case .tiff: ["tif", "tiff"]
        case .png: ["png"]
        case .jpeg: ["jpg", "jpeg"]
        case .heic: ["heic"]
        case .avif: ["avif"]
        case .psd: ["psd"]
        case .jpeg2000: ["jp2"]
        case .openEXR: ["exr"]
        }
    }

    public var name: String {
        switch self {
        case .tiff: "TIFF"
        case .png: "PNG"
        case .jpeg: "JPEG"
        case .heic: "HEIC"
        case .avif: "AVIF"
        case .psd: "Photoshop (PSD)"
        case .jpeg2000: "JPEG 2000"
        case .openEXR: "OpenEXR"
        }
    }

    public var isLossy: Bool {
        switch self {
        case .jpeg, .heic, .avif, .jpeg2000: true
        case .tiff, .png, .psd, .openEXR: false
        }
    }

    /// Whether camera data and location can be saved in the file.
    public var keepsMetadata: Bool {
        switch self {
        case .tiff, .png, .jpeg, .heic, .avif, .psd: true
        case .jpeg2000, .openEXR: false
        }
    }

    /// Whether every value of a 16-bit image survives, as a depth map needs.
    public var keepsSixteenBits: Bool {
        switch self {
        case .tiff, .png, .psd: true
        case .jpeg, .heic, .avif, .jpeg2000, .openEXR: false
        }
    }

    /// The format a file name asks for, if it is one that can be written.
    public init?(for url: URL) {
        let suffix = url.pathExtension.lowercased()
        guard let format = Self.available.first(where: { $0.fileExtensions.contains(suffix) }) else { return nil }
        self = format
    }

    /// Why a file name cannot be saved to.
    public static func unknownExtension(_ name: String) -> StackError {
        let list = available.map { "." + $0.fileExtensions[0] }.joined(separator: " ")
        return .invalidOption(localized(
            "Cannot save as \(name). Use one of these extensions: \(list)",
            "No se puede guardar como \(name). Usa una de estas extensiones: \(list)"))
    }
}

extension ImageFile {
    public static let defaultQuality = 0.9

    /// Writes in the format of the file extension. `quality`, from 0 to 1, only
    /// matters for the lossy formats. `metadata` says what to copy from `original`,
    /// a photo the image was made from; see `reference(of:)`.
    public static func write(
        _ image: RasterImage, to url: URL, quality: Double = defaultQuality,
        original: URL? = nil, metadata: MetadataOptions = MetadataOptions()
    ) throws {
        let name = url.lastPathComponent
        guard let format = OutputFormat(for: url) else { throw OutputFormat.unknownExtension(name) }
        guard let cgImage = image.makeCGImage(),
              let destination = CGImageDestinationCreateWithURL(
                url as CFURL, format.type.identifier as CFString, 1, nil) else {
            throw StackError.cannotWrite(name)
        }
        var properties = original.map { PhotoMetadata.properties(of: $0, options: metadata) } ?? [:]
        if format.isLossy {
            // The AVIF encoder fails when asked for the very maximum.
            let highest = format == .avif ? 0.99 : 1
            properties[kCGImageDestinationLossyCompressionQuality] = min(max(quality, 0), highest)
        }
        CGImageDestinationAddImage(destination, cgImage, properties.isEmpty ? nil : properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw StackError.cannotWrite(name) }
    }
}
