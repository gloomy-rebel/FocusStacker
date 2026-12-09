import AppKit
import SwiftUI

/// An image in a scroll view: pinch or ⌘-scroll to zoom, double click to
/// switch between fitting the window and actual pixels.
struct ZoomableImageView: NSViewRepresentable {
    let image: CGImage

    func makeNSView(context: Context) -> ImageScrollView {
        ImageScrollView()
    }

    func updateNSView(_ view: ImageScrollView, context: Context) {
        view.show(image)
    }
}

final class ImageScrollView: NSScrollView {
    private let imageView = NSImageView()
    private var shownImage: CGImage?
    /// While true, resizing the window keeps the whole image visible.
    private var fitsWindow = true

    init() {
        super.init(frame: .zero)
        contentView = CenteringClipView()
        imageView.imageScaling = .scaleAxesIndependently
        documentView = imageView
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        allowsMagnification = true
        minMagnification = 0.02
        maxMagnification = 16
        drawsBackground = false

        let doubleClick = NSClickGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
        doubleClick.numberOfClicksRequired = 2
        imageView.addGestureRecognizer(doubleClick)
        NotificationCenter.default.addObserver(
            self, selector: #selector(userMagnified), name: NSScrollView.willStartLiveMagnifyNotification, object: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ image: CGImage) {
        guard image !== shownImage else { return }
        // Switching between same-sized images keeps zoom and position, to compare them.
        let sameSize = shownImage.map { $0.width == image.width && $0.height == image.height } ?? false
        shownImage = image
        let size = NSSize(width: image.width, height: image.height)
        imageView.image = NSImage(cgImage: image, size: size)
        if !sameSize {
            imageView.frame = NSRect(origin: .zero, size: size)
            fitsWindow = true
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        if fitsWindow { fit() }
    }

    private func fit() {
        let image = imageView.frame.size
        guard image.width > 0, image.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        let scale = min(bounds.width / image.width, bounds.height / image.height)
        if abs(magnification - scale) > 1e-6 { magnification = scale }
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.command) else { return super.scrollWheel(with: event) }
        fitsWindow = false
        let point = contentView.convert(event.locationInWindow, from: nil)
        setMagnification(magnification * exp(event.scrollingDeltaY * 0.01), centeredAt: point)
    }

    @objc private func userMagnified() {
        fitsWindow = false
    }

    @objc private func toggleZoom(_ gesture: NSClickGestureRecognizer) {
        if fitsWindow {
            fitsWindow = false
            // One image pixel per screen pixel.
            let actual = 1 / (window?.backingScaleFactor ?? 2)
            setMagnification(actual, centeredAt: gesture.location(in: imageView))
        } else {
            fitsWindow = true
            fit()
        }
    }
}

/// Keeps a document smaller than the visible area centered.
private final class CenteringClipView: NSClipView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var bounds = super.constrainBoundsRect(proposedBounds)
        guard let document = documentView?.frame else { return bounds }
        if document.width < bounds.width { bounds.origin.x = (document.width - bounds.width) / 2 }
        if document.height < bounds.height { bounds.origin.y = (document.height - bounds.height) / 2 }
        return bounds
    }
}
