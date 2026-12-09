import AppKit
import FocusStackKit
import Observation

enum RetouchOverlay: Hashable {
    case none
    /// Tints what comes from the photo chosen as source.
    case sourceMap
    /// The photo each pixel comes from, as a gray ramp.
    case depthMap
}

/// The state of the retouching view: the session, the brush and what is shown.
@MainActor @Observable
final class RetouchModel {
    let session: RetouchSession
    let frames: [URL]

    var brush = Brush()
    var overlay = RetouchOverlay.none
    var showGrid = false
    var message: String?

    private(set) var sourceFrame: Int?
    private(set) var isLoadingSource = false
    private(set) var hoveredFrame: Int?
    private(set) var canUndo = false
    private(set) var canRedo = false
    private(set) var isEdited = false
    /// While true the stack is shown instead of the retouched image.
    private(set) var hidesChanges = false

    /// Where the pointer is, in pixels of the result.
    @ObservationIgnored private(set) var cursor: SIMD2<Float>?
    @ObservationIgnored var onSourceChanged: (Int) -> Void = { _ in }
    @ObservationIgnored private var panes: [PaneView] = []
    @ObservationIgnored private var painting = false
    @ObservationIgnored private var pending: Int?
    @ObservationIgnored private var loading: Task<Void, Never>?

    /// The zoom and position shared by both panes: pixels per image pixel and
    /// the image point at the middle of the view.
    @ObservationIgnored var scale: Double = 1
    @ObservationIgnored var center = SIMD2<Double>(0, 0)
    @ObservationIgnored var fits = true

    init(session: RetouchSession, frames: [URL]) {
        self.session = session
        self.frames = frames
        center = SIMD2(Double(session.width) / 2, Double(session.height) / 2)
        refresh()
    }

    var hoveredName: String? { hoveredFrame.map { frames[$0].lastPathComponent } }

    func attach(_ pane: PaneView) { panes.append(pane) }

    func redraw() { for pane in panes { pane.needsDisplay = true } }

    private func refresh() {
        canUndo = session.canUndo
        canRedo = session.canRedo
        isEdited = session.isEdited
        redraw()
    }

    // MARK: - Source

    func selectSource(_ index: Int) {
        guard frames.indices.contains(index), index != pending else { return }
        pending = index
        isLoadingSource = true
        let previous = loading
        let session = session
        loading = Task {
            await previous?.value
            // A newer choice may have replaced this one while it waited.
            guard pending == index else { return }
            let failure = await Task.detached(priority: .userInitiated) {
                do { try session.loadSource(index); return nil as String? } catch { return error.localizedDescription }
            }.value
            guard pending == index else { return }
            isLoadingSource = false
            if let failure {
                message = failure
                pending = sourceFrame
                return
            }
            sourceFrame = index
            onSourceChanged(index)
            redraw()
        }
    }

    func stepSource(_ delta: Int) {
        let current = pending ?? sourceFrame ?? 0
        selectSource(min(max(current + delta, 0), frames.count - 1))
    }

    /// Takes the photo under the pointer as the source (F9).
    func useHoveredAsSource() {
        if let hoveredFrame { selectSource(hoveredFrame) }
    }

    // MARK: - Pointer

    func pointerMoved(to point: SIMD2<Float>?) {
        cursor = point
        if let point {
            let frame = session.sourceIndex(x: Int(point.x.rounded(.down)), y: Int(point.y.rounded(.down)))
            if frame != hoveredFrame { hoveredFrame = frame }
        } else {
            hoveredFrame = nil
        }
        redraw()
    }

    func setCloneSource(_ point: SIMD2<Float>) {
        session.setCloneSource(x: Double(point.x), y: Double(point.y))
        redraw()
    }

    func beginPaint(at point: SIMD2<Float>) {
        do {
            try session.beginStroke(brush, at: point)
            painting = true
        } catch {
            message = error.localizedDescription
        }
        refresh()
    }

    func extendPaint(to point: SIMD2<Float>) {
        guard painting else { return }
        do { try session.addPoint(point) } catch { message = error.localizedDescription }
        redraw()
    }

    func endPaint() {
        guard painting else { return }
        painting = false
        session.endStroke()
        refresh()
    }

    func setHidesChanges(_ hides: Bool) {
        guard hides != hidesChanges else { return }
        hidesChanges = hides
        redraw()
    }

    // MARK: - History

    func undo(wholeOperation: Bool = false) {
        do { try session.undo(wholeOperation ? .operation : .stroke) } catch { message = error.localizedDescription }
        refresh()
    }

    func redo(wholeOperation: Bool = false) {
        do { try session.redo(wholeOperation ? .operation : .stroke) } catch { message = error.localizedDescription }
        refresh()
    }

    // MARK: - Brush

    func adjust(size factor: Double) {
        brush.size = min(max((brush.size * factor).rounded(), Brush.sizeRange.lowerBound), Brush.sizeRange.upperBound)
    }

    func adjust(hardness delta: Double) { brush.hardness = min(max(brush.hardness + delta, 0), 1) }
    func adjust(tolerance delta: Double) { brush.tolerance = min(max(brush.tolerance + delta, 0), 1) }
    func adjust(brightness delta: Double) {
        brush.brightness = min(max(brush.brightness + delta, Brush.brightnessRange.lowerBound), Brush.brightnessRange.upperBound)
    }
}
