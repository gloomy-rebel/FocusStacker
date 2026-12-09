import Foundation

/// The frames of one stack, checked to be alike, and the way to decode them.
struct FrameSeries: Sendable {
    let info: ImageFile.Info

    /// Checks that all frames have matching size, depth and profile.
    init(_ frames: [URL]) throws {
        guard frames.count >= 2 else { throw StackError.notEnoughFrames }
        let first = try ImageFile.info(at: frames[0])
        guard first.width <= 16384, first.height <= 16384 else {
            throw StackError.invalidOption(localized(
                "The images exceed the 16384 pixels per side supported by the GPU.",
                "Las imágenes superan los 16384 píxeles por lado que admite la GPU."))
        }
        for url in frames.dropFirst() {
            let info = try ImageFile.info(at: url)
            let name = url.lastPathComponent
            if info.width != first.width || info.height != first.height {
                throw StackError.mismatchedFrame(name, reason: localized("size \(info.width)×\(info.height)", "tamaño \(info.width)×\(info.height)"))
            }
            if info.bitsPerComponent != first.bitsPerComponent {
                throw StackError.mismatchedFrame(name, reason: localized("\(info.bitsPerComponent) bits per channel", "\(info.bitsPerComponent) bits por canal"))
            }
            if info.colorSpace.copyICCData() != first.colorSpace.copyICCData() {
                throw StackError.mismatchedFrame(name, reason: localized("different color profile", "perfil de color distinto"))
            }
        }
        info = first
    }

    func load(_ url: URL) throws -> RasterImage {
        try ImageFile.load(url)
    }
}
