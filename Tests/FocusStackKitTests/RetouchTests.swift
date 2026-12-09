import Foundation
import Testing
@testable import FocusStackKit

/// Three frames sharp in one third each, stacked, with a retouching session on top.
private func makeSession() throws -> (RetouchSession, [URL], StackResult, TemporaryDirectory) {
    let width = 240, height = 160
    let sharp = texture(width: width, height: height)
    let soft = blur(sharp, width: width, height: height, radius: 4)
    let directory = try TemporaryDirectory()
    let frames = try (0..<3).map { band in
        let pixels = sharp.indices.map { ($0 % width) / (width / 3) == band ? sharp[$0] : soft[$0] }
        return try directory.write(raster(pixels, width: width, height: height), "\(band).png")
    }
    let stacker = try FocusStacker()
    let result = try stacker.stack(
        frames, options: StackOptions(method: .depthMap, radius: 4, smoothing: 2, align: false))
    return (try stacker.makeRetouchSession(frames: frames, result: result), frames, result, directory)
}

private func pixels(_ image: RasterImage) -> [UInt8] { Array(image.data) }

@Test func aHardFullBrushCopiesTheSourceFrame() throws {
    let (session, frames, _, directory) = try makeSession()
    defer { withExtendedLifetime(directory) {} }
    try session.loadSource(0)
    try session.beginStroke(Brush(kind: .copy, size: 40, hardness: 1), at: SIMD2(120, 80))
    session.endStroke()

    let out = session.exportImage()
    let frame = try ImageFile.load(frames[0])
    let bpp = out.data.count / (out.width * out.height)
    // The center pixel is the frame's, and the source map says so.
    let i = (80 * out.width + 120) * bpp
    let j = (80 * frame.width + 120) * (frame.data.count / (frame.width * frame.height))
    #expect(out.data[i] == frame.data[j] || abs(Int(out.data[i]) - Int(frame.data[j])) <= 1)
    #expect(session.sourceIndex(x: 120, y: 80) == 0)
    #expect(session.isEdited)
}

@Test func undoAndRedoAreExact() throws {
    let (session, _, _, directory) = try makeSession()
    defer { withExtendedLifetime(directory) {} }
    let before = pixels(session.exportImage())
    try session.loadSource(2)
    try session.beginStroke(Brush(kind: .copy, size: 50, hardness: 0.5), at: SIMD2(40, 40))
    try session.addPoint(SIMD2(120, 90))
    session.endStroke()
    let after = pixels(session.exportImage())
    #expect(after != before)

    try session.undo()
    #expect(pixels(session.exportImage()) == before)
    #expect(session.canRedo && !session.canUndo)
    try session.redo()
    #expect(pixels(session.exportImage()) == after)
}

@Test func replayingTheHistoryGivesTheSameImage() throws {
    let (session, _, _, directory) = try makeSession()
    defer { withExtendedLifetime(directory) {} }
    try session.loadSource(1)
    try session.beginStroke(Brush(kind: .copy, size: 30, hardness: 0.3, brightness: 20), at: SIMD2(30, 30))
    try session.addPoint(SIMD2(100, 100))
    session.endStroke()
    try session.beginStroke(Brush(kind: .erase, size: 20, hardness: 1), at: SIMD2(60, 60))
    session.endStroke()
    let expected = pixels(session.exportImage())

    try session.replay(session.history)
    #expect(pixels(session.exportImage()) == expected)
}

@Test func theEraserBringsBackTheStack() throws {
    let (session, _, _, directory) = try makeSession()
    defer { withExtendedLifetime(directory) {} }
    let before = pixels(session.exportImage())
    try session.loadSource(2)
    try session.beginStroke(Brush(kind: .copy, size: 60, hardness: 1), at: SIMD2(50, 50))
    session.endStroke()
    try session.beginStroke(Brush(kind: .erase, size: 100, hardness: 1), at: SIMD2(50, 50))
    session.endStroke()

    #expect(pixels(session.exportImage()) == before)
}

@Test func cloningNeedsASourceAndCopiesTheResult() throws {
    let (session, _, _, directory) = try makeSession()
    defer { withExtendedLifetime(directory) {} }
    #expect(throws: (any Error).self) {
        try session.beginStroke(Brush(kind: .clone, size: 20, hardness: 1), at: SIMD2(100, 100))
    }
    session.setCloneSource(x: 40, y: 40)
    try session.beginStroke(Brush(kind: .clone, size: 21, hardness: 1), at: SIMD2(150, 100))
    session.endStroke()
    let out = session.exportImage()
    let bpp = out.data.count / (out.width * out.height)
    // The target center now equals the pixel at the source (shift = (-110, -60)).
    let a = (100 * out.width + 150) * bpp, b = (40 * out.width + 40) * bpp
    #expect(Array(out.data[a..<a + 3]) == Array(out.data[b..<b + 3]))
}

@Test func aProjectRoundTripsAndFindsItsPhotos() throws {
    let (session, frames, result, directory) = try makeSession()
    defer { withExtendedLifetime(directory) {} }
    try session.loadSource(1)
    try session.beginStroke(Brush(kind: .copy, size: 30), at: SIMD2(50, 50))
    try session.addPoint(SIMD2(90, 60))
    session.endStroke()
    let options = StackOptions(method: .depthMap, radius: 4, smoothing: 2, align: false)
    let url = directory.url.appendingPathComponent("a.fsproj")
    try ProjectFile(frames: frames, options: options, alignments: result.alignments,
                    history: session.history, projectURL: url).write(to: url)

    let project = try ProjectFile.read(from: url)
    #expect(project.history == session.history)
    #expect(project.stackOptions == options)
    #expect(project.frameAlignments == result.alignments)
    let found = try project.resolvePhotos(projectURL: url)
    #expect(found.urls.map(\.lastPathComponent) == frames.map(\.lastPathComponent) && found.changed.isEmpty)

    // Opening the project again gives the same retouched image.
    let stacker = try FocusStacker()
    let again = try stacker.stack(found.urls, options: project.stackOptions, alignments: project.frameAlignments)
    let reopened = try stacker.makeRetouchSession(frames: found.urls, result: again)
    try reopened.replay(project.history)
    #expect(pixels(reopened.exportImage()) == pixels(session.exportImage()))

    try FileManager.default.removeItem(at: frames[0])
    #expect(throws: (any Error).self) { try project.resolvePhotos(projectURL: url) }
}
