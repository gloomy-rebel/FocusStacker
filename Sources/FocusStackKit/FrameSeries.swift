import Foundation

/// The frames of one stack, checked to be alike, and the way to decode them.
struct FrameSeries: Sendable {
    let info: ImageFile.Info
    /// How many frames to decode before they are needed. Developing RAW takes
    /// longer than stacking, so it runs further ahead where memory allows.
    let readAhead: Int
    /// How the reference frame, the middle one by name, is turned.
    private let turn: ImageFile.Turn
    /// How camera RAW frames are developed, taken from the reference frame.
    private let settings: RawDevelopment.Settings?

    /// Checks that all frames have matching size, depth and profile.
    init(_ frames: [URL]) throws {
        guard frames.count >= 2 else { throw StackError.notEnoughFrames }
        let reference = ImageFile.sorted(frames)[frames.count / 2]
        let raw = ImageFile.isRAW(reference)
        let settings = raw ? try RawDevelopment.Settings(of: reference) : nil
        let turn = try ImageFile.turn(of: reference)
        @Sendable func read(_ url: URL) throws -> ImageFile.Info {
            guard ImageFile.isRAW(url) == raw else {
                throw StackError.mismatchedFrame(url.lastPathComponent, reason: localized(
                    "camera RAW cannot be mixed with other formats", "no se puede mezclar RAW con otros formatos"))
            }
            return try ImageFile.info(at: url, following: turn, developing: settings)
        }
        // Several at a time: opening a RAW file is not instant.
        let headers = Headers(count: frames.count)
        DispatchQueue.concurrentPerform(iterations: frames.count) { index in
            headers[index] = Result { try read(frames[index]) }
        }
        let first = try headers[0].get()
        guard first.width <= 16384, first.height <= 16384 else {
            throw StackError.invalidOption(localized(
                "The images exceed the 16384 pixels per side supported by the GPU.",
                "Las imágenes superan los 16384 píxeles por lado que admite la GPU."))
        }
        for (index, url) in frames.enumerated().dropFirst() {
            let info = try headers[index].get()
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
        readAhead = raw ? (ProcessInfo.processInfo.physicalMemory >= 16 << 30 ? 3 : 2) : 1
        self.turn = turn
        self.settings = settings
    }

    func load(_ url: URL) throws -> RasterImage {
        try ImageFile.load(url, following: turn, developing: settings)
    }
}

/// What reading each header gave, filled in from several threads.
private final class Headers: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [Result<ImageFile.Info, Error>?]

    init(count: Int) {
        results = Array(repeating: nil, count: count)
    }

    subscript(index: Int) -> Result<ImageFile.Info, Error> {
        get { lock.withLock { results[index]! } }
        set { lock.withLock { results[index] = newValue } }
    }
}
