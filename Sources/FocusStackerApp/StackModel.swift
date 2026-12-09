import AppKit
import FocusStackKit
import Observation
import UniformTypeIdentifiers

/// What the main view is showing.
enum Preview: Hashable {
    case frame
    case result
}

@MainActor @Observable
final class StackModel {
    /// The photos, in the order they are processed: by name, or by focus after
    /// a run that sorted them.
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

    private(set) var isProcessing = false
    private(set) var progress: StackProgress?
    private(set) var snapshot: Snapshot?
    /// The animation of the run in progress.
    private(set) var animation = PreviewStyle.composite
    /// The status line, worded when drawn so that it follows the language.
    private(set) var status: () -> String = {
        localized("Open a folder of images or drag it onto the window.",
                  "Abre una carpeta con imágenes o arrástrala a la ventana.")
    }
    var errorMessage: String?

    private var framesByName: [URL] = []
    /// Images next to the photos that were not taken as part of the series.
    private var leftOut: [URL] = []
    /// The photo whose camera data and location a saved result may carry.
    private var original: URL?
    /// Both only depend on the photos, so they are reused between runs.
    private var framesByFocus: [URL]?
    private var alignments: (frames: [URL], values: [FrameAlignment])?
    private var cancellation: CancellationFlag?

    var shownImage: CGImage? {
        switch preview {
        case .frame: frameImage
        case .result: resultImage
        }
    }

    // MARK: - Input

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = ImageFile.readableTypes + [.rawImage]
        panel.message = localized("Choose a folder or several images (RAW, JPEG, TIFF, PNG…)",
                                  "Elige una carpeta o varias imágenes (RAW, JPEG, TIFF, PNG…)")
        if panel.runModal() == .OK { open(panel.urls) }
    }

    func open(_ urls: [URL]) {
        guard !isProcessing else { return }
        do {
            let selection = try ImageFile.selection(from: urls)
            guard selection.frames.count >= 2 else { throw StackError.notEnoughFrames }
            framesByName = selection.frames
            leftOut = selection.skipped
            frames = framesByName
            framesByFocus = nil
            alignments = nil
            result = nil
            resultImage = nil
            selectedFrame = frames.first
            let count = frames.count, left = selection.skipped.count
            status = {
                let loaded = localized("\(count) images loaded.", "\(count) imágenes cargadas.")
                return left == 0 ? loaded : loaded + localized(
                    " Left out of the series: \(left).", " Fuera de la serie: \(left).")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadSelectedFrame() {
        guard let url = selectedFrame else { return }
        Task {
            // Moving through the photos quickly should not develop each one.
            try? await Task.sleep(for: .milliseconds(120))
            guard selectedFrame == url else { return }
            let image = await Task.detached(priority: .userInitiated) {
                (try? ImageFile.load(url))?.makeCGImage()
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
        let inputs = framesByName, sorts = settings.sortByFocus, knownOrder = framesByFocus
        let options = options, cached = alignments, style = animation
        if !sorts { frames = inputs }
        let started = Date()

        let (updates, continuation) = AsyncStream.makeStream(
            of: Update.self, bufferingPolicy: .bufferingNewest(1))
        let work = Task.detached(priority: .userInitiated) {
            defer { continuation.finish() }
            let stacker = try FocusStacker()
            var ordered = inputs
            if sorts {
                ordered = try knownOrder ?? stacker.focusOrder(
                    of: inputs,
                    progress: { continuation.yield(Update(frames: nil, progress: $0, snapshot: nil)) },
                    isCancelled: { flag.isCancelled })
            }
            // The engine delivers the preview of a frame just before its progress.
            var latest: Snapshot?
            let output = try stacker.stack(
                ordered, options: options, alignments: cached?.frames == ordered ? cached?.values : nil,
                progress: { continuation.yield(Update(frames: ordered, progress: $0, snapshot: latest)) },
                isCancelled: { flag.isCancelled },
                previewStyle: style,
                preview: { latest = Snapshot($0) })
            return Output(frames: ordered, result: output, image: output.image.makeCGImage())
        }

        Task {
            for await update in updates {
                if let ordered = update.frames { use(ordered, sortedByFocus: sorts) }
                progress = update.progress
                snapshot = update.snapshot
            }
            do {
                let output = try await work.value
                use(output.frames, sortedByFocus: sorts)
                if options.align { alignments = (output.frames, output.result.alignments) }
                result = output.result.image
                original = ImageFile.reference(of: output.frames)
                resultImage = output.image
                preview = .result
                let method = options.method.rawValue.uppercased()
                let width = output.result.image.width, height = output.result.image.height
                let seconds = Date().timeIntervalSince(started)
                status = {
                    String(format: localized("Method %@ · %d×%d · %.1f s", "Método %@ · %d×%d · %.1f s"),
                           method, width, height, seconds)
                        + (sorts ? localized(" · sorted by focus", " · ordenadas por enfoque") : "")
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

    /// Shows the photos in the order being processed.
    private func use(_ ordered: [URL], sortedByFocus: Bool) {
        if sortedByFocus { framesByFocus = ordered }
        if frames != ordered { frames = ordered }
    }

    func cancel() {
        cancellation?.cancel()
        status = { localized("Cancelling…", "Cancelando…") }
    }

    // MARK: - Output

    func showSavePanel() {
        guard let image = result else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [settings.saveFormat.type]
        let base = localized("stacked", "apilado") + "_\(options.method.rawValue)"
        panel.nameFieldStringValue = base + "." + settings.saveFormat.fileExtensions[0]
        let settings = settings
        panel.accessoryView = SaveAccessory.makeView(settings: settings) { format in
            panel.allowedContentTypes = [format.type]
            let name = (panel.nameFieldStringValue as NSString).deletingPathExtension
            panel.nameFieldStringValue = name + "." + format.fileExtensions[0]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Neither the series nor the images beside it, but a result may be replaced.
        let protected = frames + leftOut.filter { !ImageFile.isSavedResult($0) }
        if protected.contains(where: { $0.standardizedFileURL.path.lowercased() == url.standardizedFileURL.path.lowercased() }) {
            errorMessage = localized("An input image cannot be overwritten.", "No se puede sobrescribir una imagen de entrada.")
            return
        }
        let quality = settings.saveQuality, metadata = settings.metadata, original = original
        status = { localized("Saving…", "Guardando…") }
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try ImageFile.write(image, to: url, quality: quality, original: original, metadata: metadata)
                }.value
                status = { localized("Saved to \(url.path)", "Guardado en \(url.path)") }
            } catch {
                status = { localized("Could not save.", "No se pudo guardar.") }
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct Update: Sendable {
    /// The photos in processing order, once it is known.
    let frames: [URL]?
    let progress: StackProgress
    let snapshot: Snapshot?
}

private struct Output: @unchecked Sendable {
    let frames: [URL]
    let result: StackResult
    let image: CGImage?
}

/// Read by the processing thread, set from the main one.
private final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isCancelled: Bool { lock.withLock { value } }
    func cancel() { lock.withLock { value = true } }
}
