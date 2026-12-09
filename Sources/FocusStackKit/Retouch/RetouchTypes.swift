import Foundation

public enum BrushKind: String, Codable, Sendable, CaseIterable {
    /// Paints with the same area of a chosen aligned frame.
    case copy
    /// Paints with another part of the result.
    case clone
    /// Brings back what the stack made.
    case erase
}

public enum CloneMode: String, Codable, Sendable, CaseIterable {
    /// Source and target move together.
    case area
    /// Every dab copies the same spot.
    case pattern
}

public struct Brush: Codable, Equatable, Sendable {
    public static let sizeRange: ClosedRange<Double> = 1...1000
    public static let brightnessRange: ClosedRange<Double> = -100...100

    public var kind: BrushKind
    public var cloneMode: CloneMode
    /// Clones the texture of the source and keeps the colors of the target.
    public var textureOnly: Bool
    /// Diameter in pixels.
    public var size: Double
    /// 0 fades from the center; 1 is a hard edge.
    public var hardness: Double
    /// 1 paints over everything; less only over pixels with a color like the one
    /// at the center of the brush.
    public var tolerance: Double
    /// In hundredths of a stop, applied to what is copied.
    public var brightness: Double

    public init(kind: BrushKind = .copy, cloneMode: CloneMode = .area, textureOnly: Bool = false,
                size: Double = 60, hardness: Double = 0.5, tolerance: Double = 1, brightness: Double = 0) {
        self.kind = kind
        self.cloneMode = cloneMode
        self.textureOnly = textureOnly
        self.size = size
        self.hardness = hardness
        self.tolerance = tolerance
        self.brightness = brightness
    }
}

/// One stroke of the brush: the dabs it left, with everything needed to repeat them.
public struct Stroke: Codable, Equatable, Sendable {
    public var brush: Brush
    /// Copy: the frame, in the order the frames were stacked.
    public var frame: Int
    /// Clone: the shift to the source (area) or the spot it copies (pattern).
    public var source: SIMD2<Int32>
    /// Centers of the dabs, in pixels of the result.
    public var dabs: [SIMD2<Float>]
    /// Strokes that go together: the same brush, mode and frame in a row.
    public var operation: Int

    public init(brush: Brush, frame: Int, source: SIMD2<Int32>, dabs: [SIMD2<Float>], operation: Int) {
        self.brush = brush
        self.frame = frame
        self.source = source
        self.dabs = dabs
        self.operation = operation
    }
}

/// What has been painted, and how much of it still counts.
public struct RetouchHistory: Codable, Equatable, Sendable {
    public var strokes: [Stroke] = []
    /// Strokes before this one are applied; the rest can be redone.
    public var applied = 0

    public init(strokes: [Stroke] = [], applied: Int? = nil) {
        self.strokes = strokes
        self.applied = applied ?? strokes.count
    }
}

public enum UndoStep: Sendable {
    case stroke
    case operation
}
