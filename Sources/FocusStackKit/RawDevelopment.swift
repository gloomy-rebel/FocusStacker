import CoreGraphics
import CoreImage
import Foundation

/// Camera RAW files, developed by Core Image to 16-bit Adobe RGB.
enum RawDevelopment {
    static let colorSpace = CGColorSpace(name: CGColorSpace.adobeRGB1998)!

    private static let context = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
        .workingFormat: CIFormat.RGBAh.rawValue,
        .cacheIntermediates: false,
    ])

    /// How every frame of a series is developed: read from one of them, so that
    /// color, tone and detail do not change from frame to frame.
    struct Settings: Sendable {
        private let decoder: String
        private let neutral: CGPoint
        private let baselineExposure, shadowBias, boost, boostShadow: Float
        private let localToneMap, contrast, sharpness, detail: Float
        private let luminanceNoise, colorNoise, moire, despeckle: Float
        private let lensCorrection: Bool

        init(of url: URL) throws {
            let filter = try RawDevelopment.filter(for: url)
            decoder = filter.decoderVersion.rawValue
            neutral = filter.neutralChromaticity
            baselineExposure = filter.baselineExposure
            shadowBias = filter.shadowBias
            boost = filter.boostAmount
            boostShadow = filter.boostShadowAmount
            localToneMap = filter.localToneMapAmount
            contrast = filter.contrastAmount
            sharpness = filter.sharpnessAmount
            detail = filter.detailAmount
            luminanceNoise = filter.luminanceNoiseReductionAmount
            colorNoise = filter.colorNoiseReductionAmount
            moire = filter.moireReductionAmount
            despeckle = filter.despeckleAmount
            lensCorrection = filter.isLensCorrectionEnabled
        }

        fileprivate func apply(to filter: CIRAWFilter) {
            // The decoder goes first: it decides the defaults of everything else.
            let version = CIRAWDecoderVersion(rawValue: decoder)
            if filter.supportedDecoderVersions.contains(version) { filter.decoderVersion = version }
            filter.neutralChromaticity = neutral
            filter.baselineExposure = baselineExposure
            filter.shadowBias = shadowBias
            filter.boostAmount = boost
            filter.boostShadowAmount = boostShadow
            if filter.isLocalToneMapSupported { filter.localToneMapAmount = localToneMap }
            if filter.isContrastSupported { filter.contrastAmount = contrast }
            if filter.isSharpnessSupported { filter.sharpnessAmount = sharpness }
            if filter.isDetailSupported { filter.detailAmount = detail }
            if filter.isLuminanceNoiseReductionSupported { filter.luminanceNoiseReductionAmount = luminanceNoise }
            if filter.isColorNoiseReductionSupported { filter.colorNoiseReductionAmount = colorNoise }
            if filter.isMoireReductionSupported { filter.moireReductionAmount = moire }
            if filter.isDespeckleSupported { filter.despeckleAmount = despeckle }
            if filter.isLensCorrectionSupported { filter.isLensCorrectionEnabled = lensCorrection }
            filter.exposure = 0
            filter.extendedDynamicRangeAmount = 0
            filter.scaleFactor = 1
            filter.isDraftModeEnabled = false
            filter.isGamutMappingEnabled = true
            filter.linearSpaceFilter = nil
        }
    }

    private static func filter(for url: URL) throws -> CIRAWFilter {
        guard let filter = CIRAWFilter(imageURL: url) else {
            throw StackError.unsupportedRAW(url.lastPathComponent)
        }
        // Version 8 when there is one: later decoders may need models that the
        // system downloads, and a stack should not depend on that.
        let preferred: [CIRAWDecoderVersion] = [.version8, .version8DNG]
        if let version = filter.supportedDecoderVersions.first(where: preferred.contains) {
            filter.decoderVersion = version
        }
        return filter
    }

    static func turn(of url: URL) throws -> ImageFile.Turn {
        let filter = try filter(for: url)
        return ImageFile.Turn(
            width: Int(filter.nativeSize.width), height: Int(filter.nativeSize.height),
            orientation: Int(filter.orientation.rawValue))
    }

    private static func image(
        of url: URL, following turn: ImageFile.Turn?, settings: Settings?
    ) throws -> CIImage {
        let filter = try filter(for: url)
        try (settings ?? Settings(of: url)).apply(to: filter)
        if let turn, Int(filter.nativeSize.width) == turn.width, Int(filter.nativeSize.height) == turn.height,
           let orientation = CGImagePropertyOrientation(rawValue: UInt32(turn.orientation)) {
            filter.orientation = orientation
        }
        guard let image = filter.outputImage, !image.extent.isEmpty, !image.extent.isInfinite else {
            throw StackError.unsupportedRAW(url.lastPathComponent)
        }
        return image
    }

    static func info(
        at url: URL, following turn: ImageFile.Turn?, settings: Settings?
    ) throws -> ImageFile.Info {
        try autoreleasepool {
            let extent = try image(of: url, following: turn, settings: settings).extent.integral
            return ImageFile.Info(
                width: Int(extent.width), height: Int(extent.height),
                bitsPerComponent: 16, colorSpace: colorSpace)
        }
    }

    static func load(
        _ url: URL, following turn: ImageFile.Turn?, settings: Settings?
    ) throws -> RasterImage {
        try autoreleasepool {
            let image = try image(of: url, following: turn, settings: settings)
            let extent = image.extent.integral
            let width = Int(extent.width), height = Int(extent.height)
            var data = Data(count: width * height * 8)
            data.withUnsafeMutableBytes { buffer in
                // The fourth channel is ignored, like in every RGBX image.
                context.render(image, toBitmap: buffer.baseAddress!, rowBytes: width * 8,
                               bounds: extent, format: .RGBA16, colorSpace: colorSpace)
            }
            return RasterImage(
                width: width, height: height, bitsPerComponent: 16,
                channels: 4, colorSpace: colorSpace, data: data)
        }
    }
}
