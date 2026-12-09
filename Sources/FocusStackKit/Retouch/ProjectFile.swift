import Foundation

/// A stacking job with its retouching, so that work can go on in another session.
/// It holds no pixels: opening it stacks the photos again with the saved order and
/// alignment, and repeats the strokes.
public struct ProjectFile: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let fileExtension = "fsproj"

    public struct Photo: Codable, Equatable, Sendable {
        public var path: String
        /// Relative to the folder of the project, to follow both when moved together.
        public var relativePath: String
        public var size: Int64
        public var modified: Date
    }

    public struct Options: Codable, Equatable, Sendable {
        public var method: String
        public var radius: Int
        public var smoothing: Int
        public var align: Bool
        public var crop: Bool
    }

    public struct Alignment: Codable, Equatable, Sendable {
        public var a: Double
        public var b: Double
        public var tx: Double
        public var ty: Double
        public var gain: Double
    }

    public var version = ProjectFile.currentVersion
    /// In the order they were stacked.
    public var photos: [Photo]
    public var options: Options
    public var alignments: [Alignment]
    public var history: RetouchHistory

    public init(frames: [URL], options: StackOptions, alignments: [FrameAlignment],
                history: RetouchHistory, projectURL: URL) {
        let folder = projectURL.deletingLastPathComponent().standardizedFileURL.pathComponents
        photos = frames.map { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let own = url.standardizedFileURL.pathComponents
            var shared = 0
            while shared < min(folder.count, own.count), folder[shared] == own[shared] { shared += 1 }
            let relative = (Array(repeating: "..", count: folder.count - shared) + own[shared...]).joined(separator: "/")
            return Photo(path: url.standardizedFileURL.path, relativePath: relative,
                         size: Int64(values?.fileSize ?? 0), modified: values?.contentModificationDate ?? .distantPast)
        }
        self.options = Options(method: options.method.rawValue, radius: options.radius,
                               smoothing: options.smoothing, align: options.align, crop: options.crop)
        self.alignments = alignments.map {
            Alignment(a: $0.transform.a, b: $0.transform.b, tx: $0.transform.tx, ty: $0.transform.ty, gain: $0.gain)
        }
        self.history = history
    }

    public var stackOptions: StackOptions {
        StackOptions(method: StackMethod(rawValue: options.method) ?? .weightedAverage, radius: options.radius,
                     smoothing: options.smoothing, align: options.align, crop: options.crop)
    }

    public var frameAlignments: [FrameAlignment] {
        alignments.map { FrameAlignment(transform: SimilarityTransform(a: $0.a, b: $0.b, tx: $0.tx, ty: $0.ty), gain: $0.gain) }
    }

    // MARK: - Files

    public func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    public static func read(from url: URL) throws -> ProjectFile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let project: ProjectFile
        do {
            project = try decoder.decode(ProjectFile.self, from: Data(contentsOf: url))
        } catch {
            throw StackError.invalidOption(localized(
                "This is not a Focus Stacker project.", "Este no es un proyecto de Focus Stacker."))
        }
        guard project.version <= currentVersion else {
            throw StackError.invalidOption(localized(
                "This project was made by a newer version of the app.",
                "Este proyecto es de una versión más reciente de la app."))
        }
        guard project.photos.count >= 2, project.alignments.count == project.photos.count else {
            throw StackError.invalidOption(localized(
                "This project file is damaged.", "El archivo del proyecto está dañado."))
        }
        return project
    }

    /// Finds the photos, first where they were and then beside the project.
    /// `changed` names the ones whose size or date differ from when it was saved.
    public func resolvePhotos(projectURL: URL) throws -> (urls: [URL], changed: [String]) {
        let folder = projectURL.deletingLastPathComponent()
        var urls: [URL] = [], changed: [String] = []
        for photo in photos {
            let candidates = [URL(fileURLWithPath: photo.path),
                              URL(fileURLWithPath: photo.relativePath, relativeTo: folder).standardizedFileURL]
            guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
                throw StackError.cannotRead(URL(fileURLWithPath: photo.path).lastPathComponent)
            }
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            if Int64(values?.fileSize ?? 0) != photo.size
                || abs((values?.contentModificationDate ?? .distantPast).timeIntervalSince(photo.modified)) > 1 {
                changed.append(url.lastPathComponent)
            }
            urls.append(url)
        }
        return (urls, changed)
    }
}
