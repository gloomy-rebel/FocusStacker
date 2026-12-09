import AppKit
import FocusStackKit
import Observation
import UniformTypeIdentifiers

/// What the main view is showing.
enum Preview: Hashable {
    case frame
    case result
    case depthMap
}

@MainActor @Observable
final class StackModel {
    private(set) var frames: [URL] = []
    var selectedFrame: URL? {
        didSet {
            guard selectedFrame != oldValue, selectedFrame != nil else { return }
            preview = .frame
            loadSelectedFrame()
        }
    }
    let settings = AppSettings()
    var options = StackOptions()
    var preview = Preview.frame

    private(set) var frameImage: CGImage?
    private(set) var result: RasterImage?
    private(set) var resultImage: CGImage?
    private(set) var depthMap: RasterImage?
    private(set) var depthImage: CGImage?

    private(set) var isProcessing = false
    private(set) var progress: StackProgress?
    private(set) var snapshot: Snapshot?
    /// The animation of the run in progress.
    private(set) var animation = PreviewStyle.depthMap
    /// The status line, worded when drawn so that it follows the language.
    private(set) var status: () -> String = {
        localized("Open a folder of PNG images or drag it onto the window.",
                  "Abre una carpeta con imágenes PNG o arrástrala a la ventana.")
    }
    var errorMessage: String?

    /// Alignment only depends on the frames, so it is reused between runs.
    private var alignments: [FrameAlignment]?
    private var cancellation: CancellationFlag?

    var shownImage: CGImage? {
        switch preview {
        case .frame: frameImage
        case .result: resultImage
        case .depthMap: depthImage
        }
    }

    // MARK: - Input

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.png]
        panel.message = localized("Choose a folder or several PNG images", "Elige una carpeta o varias imágenes PNG")
        if panel.runModal() == .OK { open(panel.urls) }
    }

    func open(_ urls: [URL]) {
        guard !isProcessing else { return }
        do {
            let files = try urls.flatMap { url -> [URL] in
                if url.hasDirectoryPath || isDirectory(url) { return try PNG.files(in: url) }
                return url.pathExtension.lowercased() == "png" ? [url] : []
            }
            guard files.count >= 2 else { throw StackError.notEnoughFrames }
            frames = PNG.sorted(files)
            alignments = nil
            result = nil
            resultImage = nil
            depthMap = nil
            depthImage = nil
            selectedFrame = frames.first
            let count = frames.count
            status = { localized("\(count) images loaded.", "\(count) imágenes cargadas.") }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func isDirectory(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
    }

    private func loadSelectedFrame() {
        guard let url = selectedFrame else { return }
        Task {
            let image = await Task.detached(priority: .userInitiated) {
                (try? PNG.load(url))?.makeCGImage()
            }.value
            // The selection may have moved on while this one was decoding.
            if selectedFrame == url { frameImage = image }
        }
    }

    // MARK: - Processing

    func process() {
        guard !isProcessing, frames.count >= 2 else { return }
        isProcessing = true
        progress = nil
        snapshot = nil
        status = { localized("Processing…", "Procesando…") }
        animation = settings.animation
        let flag = CancellationFlag()
        cancellation = flag
        let frames = frames, options = options, cached = alignments, style = animation
        let started = Date()

        let (updates, continuation) = AsyncStream.makeStream(
            of: Update.self, bufferingPolicy: .bufferingNewest(1))
        let work = Task.detached(priority: .userInitiated) {
            defer { continuation.finish() }
            // The engine delivers the preview of a frame just before its progress.
            var latest: Snapshot?
            let output = try FocusStacker().stack(
                frames, options: options, alignments: cached,
                progress: { continuation.yield(Update(progress: $0, snapshot: latest)) },
                isCancelled: { flag.isCancelled },
                previewStyle: style,
                preview: { latest = Snapshot($0) })
            return Output(result: output, image: output.image.makeCGImage(), depth: output.depthMap?.makeCGImage())
        }

        Task {
            for await update in updates {
                progress = update.progress
                snapshot = update.snapshot
            }
            do {
                let output = try await work.value
                if options.align { alignments = output.result.alignments }
                result = output.result.image
                resultImage = output.image
                depthMap = output.result.depthMap
                depthImage = output.depth
                preview = .result
                let method = options.method.rawValue.uppercased()
                let width = output.result.image.width, height = output.result.image.height
                let seconds = Date().timeIntervalSince(started)
                status = {
                    String(format: localized("Method %@ · %d×%d · %.1f s", "Método %@ · %d×%d · %.1f s"),
                           method, width, height, seconds)
                }
            } catch StackError.cancelled {
                status = { localized("Processing cancelled.", "Proceso cancelado.") }
            } catch {
                status = { localized("Processing could not be completed.", "No se pudo completar el proceso.") }
                errorMessage = error.localizedDescription
            }
            isProcessing = false
            progress = nil
            snapshot = nil
            cancellation = nil
        }
    }

    func cancel() {
        cancellation?.cancel()
        status = { localized("Cancelling…", "Cancelando…") }
    }

    // MARK: - Output

    func showSavePanel(depthMap saveDepth: Bool) {
        guard let image = saveDepth ? depthMap : result else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = saveDepth
            ? localized("depth_map.png", "mapa_de_profundidad.png")
            : localized("stacked", "apilado") + "_\(options.method.rawValue).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if frames.contains(where: { $0.standardizedFileURL.path.lowercased() == url.standardizedFileURL.path.lowercased() }) {
            errorMessage = localized("An input image cannot be overwritten.", "No se puede sobrescribir una imagen de entrada.")
            return
        }
        status = { localized("Saving…", "Guardando…") }
        Task {
            do {
                try await Task.detached(priority: .userInitiated) { try PNG.write(image, to: url) }.value
                status = { localized("Saved to \(url.path)", "Guardado en \(url.path)") }
            } catch {
                status = { localized("Could not save.", "No se pudo guardar.") }
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct Update: Sendable {
    let progress: StackProgress
    let snapshot: Snapshot?
}

private struct Output: @unchecked Sendable {
    let result: StackResult
    let image: CGImage?
    let depth: CGImage?
}

/// Read by the processing thread, set from the main one.
private final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isCancelled: Bool { lock.withLock { value } }
    func cancel() { lock.withLock { value = true } }
}
