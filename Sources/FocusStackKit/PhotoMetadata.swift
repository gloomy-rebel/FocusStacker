import Foundation
import ImageIO

/// What is copied from a photo of the series into the saved result. Nothing, by default.
public struct MetadataOptions: Equatable, Sendable {
    /// Camera, lens, exposure, date, author and the like.
    public var photo: Bool
    /// Where the photo was taken: GPS and place names.
    public var location: Bool

    public init(photo: Bool = false, location: Bool = false) {
        self.photo = photo
        self.location = location
    }
}

enum PhotoMetadata {
    /// Describe the file they came in, not the photograph, or are too specific
    /// to a maker to survive in another file.
    private static var exifLeftOut: [CFString] { [
        kCGImagePropertyExifMakerNote, kCGImagePropertyExifPixelXDimension, kCGImagePropertyExifPixelYDimension,
        kCGImagePropertyExifColorSpace, kCGImagePropertyExifComponentsConfiguration,
        kCGImagePropertyExifCompressedBitsPerPixel, kCGImagePropertyExifSubjectArea,
        kCGImagePropertyExifSubjectLocation, kCGImagePropertyExifCFAPattern,
    ] }

    private static var tiffKept: [CFString] { [
        kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFSoftware,
        kCGImagePropertyTIFFDateTime, kCGImagePropertyTIFFArtist, kCGImagePropertyTIFFCopyright,
        kCGImagePropertyTIFFImageDescription, kCGImagePropertyTIFFXResolution,
        kCGImagePropertyTIFFYResolution, kCGImagePropertyTIFFResolutionUnit,
    ] }

    private static var placeNames: [CFString] { [
        kCGImagePropertyIPTCCity, kCGImagePropertyIPTCSubLocation, kCGImagePropertyIPTCProvinceState,
        kCGImagePropertyIPTCCountryPrimaryLocationCode, kCGImagePropertyIPTCCountryPrimaryLocationName,
        kCGImagePropertyIPTCContentLocationCode, kCGImagePropertyIPTCContentLocationName,
    ] }

    /// The properties to save with a result, taken from `url`.
    static func properties(of url: URL, options: MetadataOptions) -> [CFString: Any] {
        guard options.photo || options.location,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let original = CGImageSourceCopyPropertiesAtIndex(
                source, CGImageSourceGetPrimaryImageIndex(source), nil) as? [CFString: Any] else { return [:] }
        func dictionary(_ key: CFString) -> [CFString: Any] { original[key] as? [CFString: Any] ?? [:] }

        var copied: [CFString: [CFString: Any]] = [:]
        if options.photo {
            copied[kCGImagePropertyExifDictionary] = dictionary(kCGImagePropertyExifDictionary)
                .filter { !exifLeftOut.contains($0.key) }
            copied[kCGImagePropertyExifAuxDictionary] = dictionary(kCGImagePropertyExifAuxDictionary)
            copied[kCGImagePropertyTIFFDictionary] = dictionary(kCGImagePropertyTIFFDictionary)
                .filter { tiffKept.contains($0.key) }
            copied[kCGImagePropertyIPTCDictionary] = dictionary(kCGImagePropertyIPTCDictionary)
                .filter { !placeNames.contains($0.key) }
        }
        if options.location {
            copied[kCGImagePropertyGPSDictionary] = dictionary(kCGImagePropertyGPSDictionary)
            let places = dictionary(kCGImagePropertyIPTCDictionary).filter { placeNames.contains($0.key) }
            copied[kCGImagePropertyIPTCDictionary, default: [:]].merge(places) { _, new in new }
        }
        copied = copied.filter { !$0.value.isEmpty }
        guard !copied.isEmpty else { return [:] }

        var properties: [CFString: Any] = copied
        // The pixels are already upright.
        properties[kCGImagePropertyOrientation] = 1
        if copied[kCGImagePropertyTIFFDictionary] != nil {
            copied[kCGImagePropertyTIFFDictionary]![kCGImagePropertyTIFFOrientation] = 1
            properties[kCGImagePropertyTIFFDictionary] = copied[kCGImagePropertyTIFFDictionary]
        }
        return properties
    }
}
