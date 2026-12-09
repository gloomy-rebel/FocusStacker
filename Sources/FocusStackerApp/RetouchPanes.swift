import AppKit
import FocusStackKit
import MetalKit
import SwiftUI

private let shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float2 viewSize;      // pixels
    float2 center;        // image point at the middle of the view
    float scale;          // pixels per image pixel
    float2 imageSize;
    float2 textureOffset; // added to the image point to read the texture
    int overlay;          // 0 none, 1 source map, 2 depth map
    int frame;
    int frameCount;
    int hasTexture;
    int grid;
    int hasCursor;
    float2 cursor;
    float cursorRadius;
    int hasMarker;
    float2 marker;
};

vertex float4 paneVertex(uint v [[vertex_id]]) {
    float2 p = float2((v << 1) & 2, v & 2);
    return float4(p * 2.0f - 1.0f, 0.0f, 1.0f);
}

fragment float4 paneFragment(float4 position [[position]],
                             constant Uniforms &u [[buffer(0)]],
                             texture2d<float> image [[texture(0)]],
                             texture2d<ushort> map [[texture(1)]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    constexpr sampler crisp(filter::nearest, address::clamp_to_edge);
    float2 p = (position.xy - 0.5f * u.viewSize) / u.scale + u.center;
    float3 color = float3(0.13f);
    if (all(p >= 0.0f) && all(p < u.imageSize)) {
        if (u.hasTexture != 0) {
            float2 uv = (p + u.textureOffset) / float2(image.get_width(), image.get_height());
            color = (u.scale > 2.0f ? image.sample(crisp, uv) : image.sample(smooth, uv)).rgb;
        }
        if (u.overlay != 0) {
            uint index = map.read(uint2(p)).r;
            if (u.overlay == 1 && int(index) == u.frame) {
                color = mix(color, float3(1.0f, 0.15f, 0.15f), 0.45f);
            } else if (u.overlay == 2) {
                color = float3(float(index) / max(float(u.frameCount - 1), 1.0f));
            }
        }
    }
    if (u.grid != 0) {
        float2 g = fmod(position.xy, 96.0f);
        if (g.x < 1.0f || g.y < 1.0f) { color = mix(color, float3(1.0f), 0.3f); }
    }
    float line = 1.0f / u.scale;
    if (u.hasCursor != 0) {
        float d = abs(length(p - u.cursor) - u.cursorRadius);
        if (d < line) { color = float3(1.0f); }
        else if (d < 2.0f * line) { color = float3(0.0f); }
    }
    if (u.hasMarker != 0) {
        float d = abs(length(p - u.marker) - u.cursorRadius);
        if (d < line) { color = float3(0.3f, 1.0f, 0.3f); }
        else if (d < 2.0f * line) { color = float3(0.0f); }
    }
    return float4(color, 1.0f);
}
"""

private struct Uniforms {
    var viewSize: SIMD2<Float>
    var center: SIMD2<Float>
    var scale: Float
    var imageSize: SIMD2<Float>
    var textureOffset: SIMD2<Float>
    var overlay: Int32
    var frame: Int32
    var frameCount: Int32
    var hasTexture: Int32
    var grid: Int32
    var hasCursor: Int32
    var cursor: SIMD2<Float>
    var cursorRadius: Float
    var hasMarker: Int32
    var marker: SIMD2<Float>
}

/// One of the two panes: the source photo, or the result being painted.
final class PaneView: MTKView {
    enum Role { case source, result }

    private let role: Role
    private unowned let model: RetouchModel
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var holdingKey = false

    init(role: Role, model: RetouchModel) {
        self.role = role
        self.model = model
        let device = model.session.device
        queue = device.makeCommandQueue()!
        let library = try! device.makeLibrary(source: shaderSource, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "paneVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "paneFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try! device.makeRenderPipelineState(descriptor: descriptor)
        super.init(frame: .zero, device: device)
        colorPixelFormat = .bgra8Unorm
        isPaused = true
        enableSetNeedsDisplay = true
        framebufferOnly = true
        (layer as? CAMetalLayer)?.colorspace = model.session.imageColorSpace
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self, userInfo: nil))
        model.attach(self)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private var backing: Double { Double(window?.backingScaleFactor ?? 2) }

    // MARK: Drawing

    override func layout() {
        super.layout()
        if model.fits { fit() }
    }

    func fit() {
        let size = SIMD2(Double(bounds.width * backing), Double(bounds.height * backing))
        guard size.x > 0, size.y > 0 else { return }
        model.scale = min(size.x / Double(model.session.width), size.y / Double(model.session.height))
        model.center = SIMD2(Double(model.session.width) / 2, Double(model.session.height) / 2)
    }

    override func draw(_ dirtyRect: NSRect) {
        let session = model.session
        guard let drawable = currentDrawable, let descriptor = currentRenderPassDescriptor,
              let commands = queue.makeCommandBuffer() else { return }
        if model.fits { fit() }
        descriptor.colorAttachments[0].loadAction = .clear
        let texture: MTLTexture?
        var offset = SIMD2<Float>(0, 0)
        switch role {
        case .result:
            texture = model.hidesChanges ? session.baseTexture : session.canvas
        case .source:
            texture = session.sourceTexture
            offset = SIMD2(Float(session.sourceOrigin.x), Float(session.sourceOrigin.y))
        }
        let cursor = model.cursor
        let radius = Float(model.brush.size / 2)
        var uniforms = Uniforms(
            viewSize: SIMD2(Float(drawableSize.width), Float(drawableSize.height)),
            center: SIMD2(Float(model.center.x), Float(model.center.y)),
            scale: Float(model.scale),
            imageSize: SIMD2(Float(session.width), Float(session.height)),
            textureOffset: offset,
            overlay: role == .result ? Int32(model.overlay == .sourceMap ? 1 : model.overlay == .depthMap ? 2 : 0) : 0,
            frame: Int32(model.sourceFrame ?? -1), frameCount: Int32(model.frames.count),
            hasTexture: texture == nil ? 0 : 1, grid: model.showGrid ? 1 : 0,
            hasCursor: cursor == nil ? 0 : 1, cursor: cursor ?? .zero, cursorRadius: radius,
            hasMarker: 0, marker: .zero)
        if let cursor, model.brush.kind == .clone, role == .result,
           let marker = session.cloneMarker(cursor: cursor) {
            uniforms.hasMarker = 1
            uniforms.marker = marker
        }
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(texture ?? session.canvas, index: 0)
        encoder.setFragmentTexture(session.sourceMap, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    // MARK: Coordinates

    private func imagePoint(_ event: NSEvent) -> SIMD2<Float> {
        let point = convert(event.locationInWindow, from: nil)
        let px = SIMD2(Double(point.x) * backing, Double(point.y) * backing)
        let size = SIMD2(Double(bounds.width) * backing, Double(bounds.height) * backing)
        let image = (px - size / 2) / model.scale + model.center
        return SIMD2(Float(image.x), Float(image.y))
    }

    private func zoom(by factor: Double, around event: NSEvent) {
        let before = imagePoint(event)
        model.fits = false
        model.scale = min(max(model.scale * factor, 0.02), 64)
        let point = convert(event.locationInWindow, from: nil)
        let px = SIMD2(Double(point.x) * backing, Double(point.y) * backing)
        let size = SIMD2(Double(bounds.width) * backing, Double(bounds.height) * backing)
        model.center = SIMD2(Double(before.x), Double(before.y)) - (px - size / 2) / model.scale
        model.redraw()
    }

    // MARK: Events

    override func mouseMoved(with event: NSEvent) {
        model.pointerMoved(to: imagePoint(event))
    }

    override func mouseExited(with event: NSEvent) {
        model.pointerMoved(to: nil)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard role == .result else { return }
        let point = imagePoint(event)
        if event.modifierFlags.contains(.option) {
            model.setCloneSource(point)
        } else {
            model.beginPaint(at: point)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = imagePoint(event)
        model.pointerMoved(to: point)
        if role == .result { model.extendPaint(to: point) }
    }

    override func mouseUp(with event: NSEvent) {
        model.endPaint()
    }

    override func rightMouseDown(with event: NSEvent) { model.setHidesChanges(true) }
    override func rightMouseUp(with event: NSEvent) { model.setHidesChanges(false) }

    override func magnify(with event: NSEvent) {
        zoom(by: 1 + Double(event.magnification), around: event)
    }

    override func scrollWheel(with event: NSEvent) {
        let flags = event.modifierFlags
        let delta = Double(event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.scrollingDeltaX)
        if flags.contains(.command) {
            zoom(by: exp(delta * 0.01), around: event)
        } else if flags.contains(.option) && flags.contains(.shift) {
            model.adjust(hardness: delta * 0.01)
        } else if flags.contains(.option) {
            model.adjust(size: exp(delta * 0.02))
        } else if flags.contains(.shift) {
            model.adjust(tolerance: delta * 0.01)
        } else if flags.contains(.control) {
            model.adjust(brightness: delta)
        } else {
            model.fits = false
            model.center -= SIMD2(Double(event.scrollingDeltaX), Double(event.scrollingDeltaY)) * backing / model.scale
            model.redraw()
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 101: model.useHoveredAsSource()          // F9
        case 116: model.stepSource(-1)                // Page Up
        case 121: model.stepSource(1)                 // Page Down
        default:
            switch event.charactersIgnoringModifiers {
            case "[": model.adjust(size: 0.85)
            case "]": model.adjust(size: 1 / 0.85)
            case "h" where !event.isARepeat: model.setHidesChanges(true)
            case "0": model.fits = true; model.redraw()
            default: super.keyDown(with: event)
            }
        }
        model.redraw()
    }

    override func keyUp(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "h" { model.setHidesChanges(false) } else { super.keyUp(with: event) }
    }

    override func mouseEntered(with event: NSEvent) {
        window?.makeFirstResponder(self)
        NSCursor.crosshair.set()
    }
}

/// The two panes side by side.
struct RetouchPanes: NSViewRepresentable {
    let model: RetouchModel

    func makeNSView(context: Context) -> NSView {
        let container = NSStackView(views: [PaneView(role: .source, model: model), PaneView(role: .result, model: model)])
        container.distribution = .fillEqually
        container.spacing = 1
        return container
    }

    func updateNSView(_ view: NSView, context: Context) {
        model.redraw()
    }
}
