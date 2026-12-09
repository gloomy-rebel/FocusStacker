import Foundation

/// Finds the focus order of frames that may be given in any order.
///
/// Frames focused at nearby distances have mostly the same areas sharp. Each one
/// is described by how sharp every cell of a grid is, compared with the sharpest
/// frame for that cell, and the frames are arranged so that the differences
/// between neighbors add up to as little as possible.
enum FocusOrder {
    /// Cells along the longer and the shorter side of a photo.
    private static let cells = (long: 48, short: 32)
    /// Longest side of the image that is measured.
    private static let workingSize = 1500

    /// The mean squared modified Laplacian of every cell of `image`.
    static func signature(of image: RasterImage) -> [Float] {
        let gray = GrayImage(image, factor: max(1, max(image.width, image.height) / workingSize))
        let width = gray.width, height = gray.height
        let columns = max(1, min(width >= height ? cells.long : cells.short, width - 2))
        let rows = max(1, min(width >= height ? cells.short : cells.long, height - 2))
        var energy = [Float](repeating: 0, count: columns * rows)
        var count = [Float](repeating: 0, count: columns * rows)
        guard width > 2, height > 2 else { return energy }
        gray.pixels.withUnsafeBufferPointer { p in
            for y in 1..<height - 1 {
                let row = y * rows / height
                for x in 1..<width - 1 {
                    let i = y * width + x
                    let m = abs(2 * p[i] - p[i - 1] - p[i + 1]) + abs(2 * p[i] - p[i - width] - p[i + width])
                    let cell = row * columns + x * columns / width
                    energy[cell] += m * m
                    count[cell] += 1
                }
            }
        }
        return energy.indices.map { energy[$0] / max(count[$0], 1) }
    }

    /// The indices of `signatures` in focus order. Both directions of a focus
    /// sweep are valid; the one closer to the given order is returned.
    static func order(of signatures: [[Float]]) -> [Int] {
        let given = Array(signatures.indices)
        guard signatures.count > 2, let size = signatures.first?.count, size > 0 else { return given }

        // What sensor noise measures in each frame, taken from its flattest cells.
        let noise = signatures.map { $0.sorted()[size / 20] }
        let clean = zip(signatures, noise).map { signature, floor in signature.map { max($0 - floor, 0) } }
        let best = (0..<size).map { cell in clean.reduce(0) { max($0, $1[cell]) } }
        let typicalNoise = noise.sorted()[noise.count / 2]
        // Only cells that some frame shows detail in can tell frames apart.
        let useful = (0..<size).filter { best[$0] > typicalNoise }
        guard !useful.isEmpty else { return given }

        // The fourth root keeps the difference between blurred and very blurred.
        let features = clean.map { frame in useful.map { (frame[$0] / best[$0]).squareRoot().squareRoot() } }
        let distances = features.map { a in
            features.map { b in
                zip(a, b).reduce(Float(0)) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
            }
        }
        let path = shortestPath(distances)
        return inversions(path) <= inversions(path.reversed()) ? path : path.reversed()
    }

    /// Pairs that appear in the opposite order to their indices.
    private static func inversions(_ path: [Int]) -> Int {
        var total = 0
        for i in path.indices {
            for j in path.indices where j > i && path[i] > path[j] { total += 1 }
        }
        return total
    }

    /// A short path through every point: the best nearest-neighbor walk, refined
    /// by reversing and moving stretches of it while that makes it shorter.
    private static func shortestPath(_ distances: [[Float]]) -> [Int] {
        let count = distances.count
        // A virtual point at distance zero from all others closes the path into
        // a loop, so that its ends need no special cases.
        let end = count
        func distance(_ a: Int, _ b: Int) -> Float { a == end || b == end ? 0 : distances[a][b] }

        var loop: [Int] = []
        var shortest = Float.infinity
        for start in 0..<count {
            var walk = [start], length: Float = 0
            var left = Set(0..<count)
            left.remove(start)
            while let next = left.min(by: { (distance(walk.last!, $0), $0) < (distance(walk.last!, $1), $1) }) {
                length += distance(walk.last!, next)
                walk.append(next)
                left.remove(next)
            }
            if length < shortest {
                shortest = length
                loop = [end] + walk
            }
        }

        let size = loop.count
        let gain: Float = 1e-5
        var improved = true
        while improved {
            improved = false
            // Reverse a stretch.
            for i in 1..<size {
                for j in stride(from: i + 1, to: size, by: 1) {
                    let after = loop[(j + 1) % size]
                    let change = distance(loop[i - 1], loop[j]) + distance(loop[i], after)
                        - distance(loop[i - 1], loop[i]) - distance(loop[j], after)
                    if change < -gain {
                        loop[i...j].reverse()
                        improved = true
                    }
                }
            }
            // Move a stretch of up to three points somewhere else.
            for length in 1...3 {
                for i in stride(from: 1, through: size - length, by: 1) {
                    let stretch = Array(loop[i..<i + length])
                    let before = loop[i - 1], after = loop[(i + length) % size]
                    let saved = distance(before, stretch[0]) + distance(stretch[length - 1], after)
                        - distance(before, after)
                    var rest = loop
                    rest.removeSubrange(i..<i + length)
                    for k in rest.indices {
                        let a = rest[k], b = rest[(k + 1) % rest.count]
                        let straight = distance(a, stretch[0]) + distance(stretch[length - 1], b)
                        let turned = distance(a, stretch[length - 1]) + distance(stretch[0], b)
                        if min(straight, turned) - distance(a, b) < saved - gain {
                            rest.insert(contentsOf: turned < straight ? stretch.reversed() : stretch, at: k + 1)
                            loop = rest
                            improved = true
                            break
                        }
                    }
                }
            }
        }
        return Array(loop.dropFirst())
    }
}
