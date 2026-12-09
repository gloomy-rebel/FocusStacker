/// How a frame relates to the reference: where its pixels are and how it was exposed.
public struct FrameAlignment: Equatable, Sendable {
    /// Maps a position in the reference to the same scene point in the frame.
    public var transform: SimilarityTransform
    /// Brightness of the frame relative to the reference: `frame ≈ gain · reference`.
    public var gain: Double

    public init(transform: SimilarityTransform = .identity, gain: Double = 1) {
        self.transform = transform
        self.gain = gain
    }

    public static let identity = FrameAlignment()

    /// The alignment that applies `inner` first and `self` afterwards.
    func composed(with inner: FrameAlignment) -> FrameAlignment {
        FrameAlignment(transform: transform.composed(with: inner.transform), gain: gain * inner.gain)
    }

    var inverse: FrameAlignment {
        FrameAlignment(transform: transform.inverse, gain: 1 / gain)
    }
}
