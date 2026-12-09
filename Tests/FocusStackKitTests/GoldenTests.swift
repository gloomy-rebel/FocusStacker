import Foundation
import Testing
@testable import FocusStackKit

/// FNV-1a: enough to notice any change in a result.
func fingerprint(_ data: Data) -> UInt64 {
    data.reduce(14695981039346656037) { ($0 ^ UInt64($1)) &* 1099511628211 }
}

/// Three frames, each sharp in one vertical third, stacked with fixed options.
func goldenStack(_ method: StackMethod) throws -> StackResult {
    let width = 240, height = 160
    let sharp = texture(width: width, height: height)
    let soft = blur(sharp, width: width, height: height, radius: 4)
    let directory = try TemporaryDirectory()
    let frames = try (0..<3).map { band in
        let pixels = sharp.indices.map { ($0 % width) / (width / 3) == band ? sharp[$0] : soft[$0] }
        return try directory.write(raster(pixels, width: width, height: height), "\(band).png")
    }
    return try FocusStacker().stack(
        frames, options: StackOptions(method: method, radius: 4, smoothing: 2, align: false))
}

/// The results of the three methods must not change when the engine gains features.
/// These values come from the engine before the source map and the retouching were added.
@Test(arguments: [
    (StackMethod.weightedAverage, UInt64(15325043476402731912), UInt64(0)),
    (StackMethod.depthMap, UInt64(14808979323547947632), UInt64(740830373577870304)),
    (StackMethod.pyramid, UInt64(12348634795656274180), UInt64(0)),
])
func resultsStayPixelIdentical(method: StackMethod, image: UInt64, depth: UInt64) throws {
    let result = try goldenStack(method)

    #expect(fingerprint(result.image.data) == image)
    #expect(result.depthMap.map { fingerprint($0.data) } ?? 0 == depth)
}
