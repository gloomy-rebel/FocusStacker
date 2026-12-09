import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import FocusStackKit

/// A turned photo that says how and where it was taken.
private func photo(in directory: TemporaryDirectory) throws -> URL {
    let file = directory.url.appendingPathComponent("original.jpg")
    try save(try #require(ramp(width: 64, height: 40).makeCGImage()), as: "public.jpeg", to: file, properties: [
        kCGImagePropertyOrientation: 6,
        kCGImagePropertyTIFFDictionary: [
            kCGImagePropertyTIFFMake: "Maker", kCGImagePropertyTIFFModel: "Camera One",
            kCGImagePropertyTIFFOrientation: 6,
        ],
        kCGImagePropertyExifDictionary: [
            kCGImagePropertyExifFNumber: 2.8, kCGImagePropertyExifDateTimeOriginal: "2026:05:04 10:20:30",
            kCGImagePropertyExifLensModel: "Macro 105",
        ],
        kCGImagePropertyGPSDictionary: [
            kCGImagePropertyGPSLatitude: 19.5, kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 99.25, kCGImagePropertyGPSLongitudeRef: "W",
        ],
        kCGImagePropertyIPTCDictionary: [
            kCGImagePropertyIPTCCity: "Town", kCGImagePropertyIPTCKeywords: ["macro"],
        ],
    ])
    return file
}

private struct Found: Equatable {
    var model: String?
    var lens: String?
    var latitude: Double?
    var city: String?
    var orientation: Int

    init(_ url: URL) throws {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let all = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        func dictionary(_ key: CFString) -> [CFString: Any] { all[key] as? [CFString: Any] ?? [:] }
        model = dictionary(kCGImagePropertyTIFFDictionary)[kCGImagePropertyTIFFModel] as? String
        lens = dictionary(kCGImagePropertyExifDictionary)[kCGImagePropertyExifLensModel] as? String
        latitude = dictionary(kCGImagePropertyGPSDictionary)[kCGImagePropertyGPSLatitude] as? Double
        city = dictionary(kCGImagePropertyIPTCDictionary)[kCGImagePropertyIPTCCity] as? String
        orientation = all[kCGImagePropertyOrientation] as? Int ?? 1
    }
}

@Test(arguments: ["jpg", "tif", "png", "heic"], [
    MetadataOptions(), MetadataOptions(photo: true), MetadataOptions(location: true),
    MetadataOptions(photo: true, location: true),
])
func onlyTheChosenInformationIsCopied(suffix: String, options: MetadataOptions) throws {
    let directory = try TemporaryDirectory()
    let original = try photo(in: directory)
    let output = directory.url.appendingPathComponent("result.\(suffix)")

    try ImageFile.write(ramp(width: 40, height: 64), to: output, original: original, metadata: options)
    let found = try Found(output)

    #expect(found.model == (options.photo ? "Camera One" : nil))
    #expect(found.lens == (options.photo ? "Macro 105" : nil))
    #expect((found.latitude != nil) == options.location)
    #expect(found.city == (options.location ? "Town" : nil))
    // The pixels are upright, so the result must not ask to be turned.
    #expect(found.orientation == 1)
    #expect(try ImageFile.load(output).width == 40)
}

@Test func nothingIsCopiedUnlessAsked() throws {
    #expect(MetadataOptions() == MetadataOptions(photo: false, location: false))
    let directory = try TemporaryDirectory()
    let original = try photo(in: directory)
    let output = directory.url.appendingPathComponent("result.png")

    try ImageFile.write(ramp(width: 40, height: 64), to: output, original: original)

    let found = try Found(output)
    #expect(found.model == nil && found.latitude == nil && found.city == nil)
}

@Test(arguments: OutputFormat.available)
func everyFormatSavesWithMetadata(format: OutputFormat) throws {
    let directory = try TemporaryDirectory()
    let original = try photo(in: directory)
    let output = directory.url.appendingPathComponent("result.\(format.fileExtensions[0])")

    try ImageFile.write(ramp(width: 40, height: 64), to: output, original: original,
                        metadata: MetadataOptions(photo: true, location: true))

    let found = try Found(output)
    #expect((found.model != nil) == format.keepsMetadata)
    #expect((found.latitude != nil) == format.keepsMetadata)
    #expect(found.orientation == 1)
    #expect(try ImageFile.load(output).width == 40)
}

@Test func theMiddleFrameByNameIsTheReference() {
    let frames = ["f10.jpg", "f2.jpg", "f1.jpg"].map { URL(fileURLWithPath: "/\($0)") }
    #expect(ImageFile.reference(of: frames)?.lastPathComponent == "f2.jpg")
    #expect(ImageFile.reference(of: []) == nil)
}
