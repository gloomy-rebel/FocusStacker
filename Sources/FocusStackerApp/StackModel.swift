import AppKit
import FocusStackKit
import Observation
import UniformTypeIdentifiers

/// What the main view is showing.
enum Preview: Hashable {
    case frame
    case result
    case retouch
}

@MainActor @Observable
final class StackModel {
    /// The photos, in the order they are processed: by name, or by focus after
    /// a run that sorted them.
    private(set) var frames: [URL] = []
    var selectedFrame: URL? {
        didSet {
            guard selectedFrame != oldValue, let url = selectedFrame else { return }
            if preview == .retouch {
                if let index = frames.firstIndex(of: url) { retouch?.selectSource(index) }
                return
            }
            preview = .frame
            loadSelectedFrame()
        }
    }
    let settings = AppSettings()
    var options = StackOptions()
    var preview = Preview.frame {
        didSet { if preview == .retouch && retouch == nil { prepareRetouch() } }
    }
    private(set) var retouch: RetouchModel?
    private(set) var isPreparingRetouch = false
    private var stackResult: StackResult?
    /// Strokes of an opened project, to repeat once its photos are stacked again.
    private var pendingHistory: RetouchHistory?
    /// The photos in the order the result was made from them.
    private var resultFrames: [URL] = []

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
        case .retouch: nil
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
        guard !isProcessing, confirmDiscardingRetouch() else { return }
        if urls.count == 1, urls[0].pathExtension.lowercased() == ProjectFile.fileExtension {
            openProject(at: urls[0])
            return
        }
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
            stackResult = nil
            retouch = nil
            preview = .frame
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
        guard !isProcessing, frames.count >= 2, confirmDiscardingRetouch() else { return }
        retouch = nil
        if preview == .retouch { preview = .frame }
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
                stackResult = output.result
                resultFrames = output.frames
                original = ImageFile.reference(of: output.frames)
                resultImage = output.image
                preview = pendingHistory == nil ? .result : .retouch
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

    // MARK: - Retouching

    private func prepareRetouch() {
        guard let stackResult, !isPreparingRetouch else { return }
        isPreparingRetouch = true
        let frames = resultFrames
        let box = Unchecked(stackResult)
        Task {
            do {
                let history = pendingHistory
                pendingHistory = nil
                let session = try await Task.detached(priority: .userInitiated) {
                    let session = try FocusStacker().makeRetouchSession(frames: frames, result: box.value)
                    if let history { try session.replay(history) }
                    return Unchecked(session)
                }.value.value
                let model = RetouchModel(session: session, frames: frames)
                model.onSourceChanged = { [weak self] index in self?.selectedFrame = frames[index] }
                retouch = model
                let first = selectedFrame.flatMap { frames.firstIndex(of: $0) } ?? frames.count / 2
                model.selectSource(first)
            } catch {
                errorMessage = error.localizedDescription
                preview = .result
            }
            isPreparingRetouch = false
        }
    }

    // MARK: - Projects

    private static let projectType = UTType(filenameExtension: ProjectFile.fileExtension) ?? .json

    func saveProject() {
        guard let stackResult, !isProcessing else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [Self.projectType]
        panel.nameFieldStringValue = localized("stacked", "apilado") + "_\(options.method.rawValue)."
            + ProjectFile.fileExtension
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let project = ProjectFile(
            frames: resultFrames, options: options, alignments: stackResult.alignments,
            history: retouch?.session.history ?? RetouchHistory(), projectURL: url)
        do {
            try project.write(to: url)
            status = { localized("Project saved to \(url.path)", "Proyecto guardado en \(url.path)") }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func showOpenProjectPanel() {
        guard !isProcessing, confirmDiscardingRetouch() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.projectType]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openProject(at: url)
    }

    func openProject(at url: URL) {
        do {
            let project = try ProjectFile.read(from: url)
            let found = try project.resolvePhotos(projectURL: url)
            framesByName = found.urls
            leftOut = []
            frames = found.urls
            framesByFocus = found.urls
            alignments = project.options.align ? (found.urls, project.frameAlignments) : nil
            options = project.stackOptions
            result = nil
            resultImage = nil
            stackResult = nil
            retouch = nil
            preview = .frame
            selectedFrame = frames.first
            pendingHistory = project.history
            let changed = found.changed
            process()
            if !changed.isEmpty {
                errorMessage = localized(
                    "These photos changed since the project was saved, so the retouching may not match: ",
                    "Estas fotos han cambiado desde que se guardó el proyecto, así que el retoque puede no coincidir: ")
                    + changed.joined(separator: ", ")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Asks before throwing away strokes that were not saved.
    func confirmDiscardingRetouch() -> Bool {
        guard let retouch, retouch.isEdited else { return true }
        let alert = NSAlert()
        alert.messageText = localized("Discard the retouching?", "¿Descartar el retoque?")
        alert.informativeText = localized(
            "The strokes you painted have not been saved and will be lost.",
            "Las pinceladas que has dado no se han guardado y se perderán.")
        alert.addButton(withTitle: localized("Discard", "Descartar"))
        alert.addButton(withTitle: localized("Cancel", "Cancelar"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    func showSavePanel() {
        let retouched = retouch?.isEdited == true
        guard let image = retouched ? retouch?.session.exportImage() : result else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [settings.saveFormat.type]
        let base = localized("stacked", "apilado") + "_\(options.method.rawValue)"
            + (retouched ? localized("_retouched", "_retocado") : "")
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

/// Carries a value across a task boundary where the compiler cannot see it is safe.
private struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}
