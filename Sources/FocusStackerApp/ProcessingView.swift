import FocusStackKit
import SwiftUI

/// What the engine was doing when it last reported, ready to be drawn.
struct Snapshot: @unchecked Sendable {
    let frameIndex: Int
    let frame: CGImage
    let canvas: CGImage?

    init?(_ preview: StackPreview) {
        guard let frame = preview.frame.makeCGImage() else { return nil }
        self.frameIndex = preview.frameIndex
        self.frame = frame
        self.canvas = preview.canvas?.makeCGImage()
    }
}

/// The stack as it happens: the frame being added next to the depth map or the
/// result so far.
struct ProcessingView: View {
    let snapshot: Snapshot
    let frameName: String
    let frameCount: Int
    let style: PreviewStyle

    var body: some View {
        GeometryReader { geometry in
            let layout = prefersRows(in: geometry.size)
                ? AnyLayout(VStackLayout(spacing: 10))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                pane(snapshot.frame, title: "\(localized("Photo", "Foto")) \(snapshot.frameIndex + 1)/\(frameCount) · \(frameName)")
                pane(snapshot.canvas, title: style == .depthMap
                    ? localized("Depth map", "Mapa de profundidad")
                    : localized("Result so far", "Resultado en curso"))
            }
        }
        .padding(10)
    }

    /// Side by side, unless one above the other draws the photos much larger.
    private func prefersRows(in size: CGSize) -> Bool {
        let width = CGFloat(snapshot.frame.width), height = CGFloat(snapshot.frame.height)
        let columns = min(size.width / 2 / width, size.height / height)
        let rows = min(size.width / width, size.height / 2 / height)
        return rows > 1.4 * columns
    }

    private func pane(_ image: CGImage?, title: String) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Group {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFit()
                } else {
                    // Same size as the photo, so nothing moves when it appears.
                    Rectangle()
                        .fill(.quaternary)
                        .aspectRatio(CGFloat(snapshot.frame.width) / CGFloat(snapshot.frame.height), contentMode: .fit)
                        .overlay { ProgressView().controlSize(.small) }
                }
            }
        }
        // Centers the title and its photo together in the available space.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
