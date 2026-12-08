/// Scale + rotation + translation around the image center:
/// `x' = a·x − b·y + tx`, `y' = b·x + a·y + ty`.
///
/// Used to map a position in the reference frame to the position of the same
/// scene point in another frame.
public struct SimilarityTransform: Equatable, Sendable {
    public var a: Double
    public var b: Double
    public var tx: Double
    public var ty: Double

    public init(a: Double = 1, b: Double = 0, tx: Double = 0, ty: Double = 0) {
        self.a = a
        self.b = b
        self.tx = tx
        self.ty = ty
    }

    public static let identity = SimilarityTransform()

    public var scale: Double { (a * a + b * b).squareRoot() }

    public func apply(_ x: Double, _ y: Double) -> (x: Double, y: Double) {
        (a * x - b * y + tx, b * x + a * y + ty)
    }

    /// The transform that applies `inner` first and `self` afterwards.
    public func composed(with inner: SimilarityTransform) -> SimilarityTransform {
        let t = apply(inner.tx, inner.ty)
        return SimilarityTransform(
            a: a * inner.a - b * inner.b,
            b: b * inner.a + a * inner.b,
            tx: t.x, ty: t.y)
    }

    public var inverse: SimilarityTransform {
        let d = a * a + b * b
        let ia = a / d, ib = -b / d
        return SimilarityTransform(a: ia, b: ib, tx: -(ia * tx - ib * ty), ty: -(ib * tx + ia * ty))
    }
}
