import FocusStackKit
import Foundation

let usage = localized("""
Usage: focusstack <folder | file.png ...> -o output.png [options]

  -o, --output <file>        output PNG (required)
  -m, --method <a|b|c>       a: weighted average (default); b: depth map; c: pyramid
  -r, --radius <n>           radius of the sharpness measure, \(StackOptions.radiusRange) (default 8; not used by c)
  -s, --smoothing <n>        smoothing, \(StackOptions.smoothingRange) (default 4)
      --depth-map <file>     save the depth map (method b only)
      --sort-by-focus        find the focus order, for photos that are out of order
      --no-align             do not align the images
      --no-crop              do not crop to the common area after aligning
  -h, --help                 show this help

The images of a folder are sorted by name. That order must be the focus order
(near to far or the other way round), unless you use --sort-by-focus.
""", """
Uso: focusstack <carpeta | archivo.png ...> -o salida.png [opciones]

  -o, --output <archivo>     PNG de salida (obligatorio)
  -m, --method <a|b|c>       a: media ponderada (por defecto); b: mapa de profundidad; c: pirámide
  -r, --radius <n>           radio de la medida de nitidez, \(StackOptions.radiusRange) (por defecto 8; c no lo usa)
  -s, --smoothing <n>        suavizado, \(StackOptions.smoothingRange) (por defecto 4)
      --depth-map <archivo>  guarda el mapa de profundidad (solo método b)
      --sort-by-focus        averigua el orden de enfoque, para fotos desordenadas
      --no-align             no alinear las imágenes
      --no-crop              no recortar al área común tras alinear
  -h, --help                 muestra esta ayuda

Las imágenes de una carpeta se ordenan por nombre. Ese orden debe ser el de
enfoque (de cerca a lejos o al revés), salvo que uses --sort-by-focus.
""")

struct Arguments {
    var inputs: [String] = []
    var output: String?
    var depthMap: String?
    var sortByFocus = false
    var options = StackOptions()
}

func parse(_ raw: [String]) throws -> Arguments {
    var arguments = Arguments()
    var iterator = raw.makeIterator()

    func value(for flag: String) throws -> String {
        guard let next = iterator.next() else {
            throw StackError.invalidOption(localized("Missing value for \(flag).", "Falta el valor de \(flag)."))
        }
        return next
    }
    func number(for flag: String) throws -> Int {
        let text = try value(for: flag)
        guard let parsed = Int(text) else {
            throw StackError.invalidOption(localized(
                "\(flag) needs an integer, not “\(text)”.", "\(flag) necesita un entero, no «\(text)»."))
        }
        return parsed
    }

    while let argument = iterator.next() {
        switch argument {
        case "-h", "--help":
            print(usage)
            exit(0)
        case "-o", "--output":
            arguments.output = try value(for: argument)
        case "-m", "--method":
            let name = try value(for: argument)
            guard let method = StackMethod(rawValue: name.lowercased()) else {
                throw StackError.invalidOption(localized(
                    "Unknown method: “\(name)”. Use a, b or c.", "Método desconocido: «\(name)». Usa a, b o c."))
            }
            arguments.options.method = method
        case "-r", "--radius":
            arguments.options.radius = try number(for: argument)
        case "-s", "--smoothing":
            arguments.options.smoothing = try number(for: argument)
        case "--depth-map":
            arguments.depthMap = try value(for: argument)
        case "--sort-by-focus":
            arguments.sortByFocus = true
        case "--no-align":
            arguments.options.align = false
        case "--no-crop":
            arguments.options.crop = false
        case "-AppleLanguages":
            // The standard macOS override; `Locale` has already read it.
            _ = try value(for: argument)
        default:
            if argument.hasPrefix("-") { throw StackError.invalidOption(localized("Unknown option: \(argument)", "Opción desconocida: \(argument)")) }
            arguments.inputs.append(argument)
        }
    }
    return arguments
}

/// A folder expands to the series found in it; files are kept in the given order.
func frames(from inputs: [String]) throws -> ImageFile.Selection {
    var frames: [URL] = [], skipped: [URL] = []
    for path in inputs {
        let url = URL(fileURLWithPath: path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw StackError.cannotRead(path)
        }
        if isDirectory.boolValue {
            let found = try ImageFile.selection(from: [url])
            frames += found.frames
            skipped += found.skipped
        } else {
            frames.append(url)
        }
    }
    return ImageFile.Selection(frames: frames, skipped: skipped)
}

/// Validates an output path before spending time on the stack.
func outputURL(_ path: String, inputs: [URL]) throws -> URL {
    let url = URL(fileURLWithPath: path).standardizedFileURL
    guard url.pathExtension.lowercased() == "png" else {
        throw StackError.invalidOption(localized("The output must end in .png: \(path)", "La salida debe terminar en .png: \(path)"))
    }
    let target = url.resolvingSymlinksInPath().path.lowercased()
    if inputs.contains(where: { $0.standardizedFileURL.resolvingSymlinksInPath().path.lowercased() == target }) {
        throw StackError.invalidOption(localized(
            "The output cannot overwrite an input image: \(path)",
            "La salida no puede sobrescribir una imagen de entrada: \(path)"))
    }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    return url
}

func log(_ message: String, terminator: String = "\n") {
    FileHandle.standardError.write(Data((message + terminator).utf8))
}

do {
    let arguments = try parse(Array(CommandLine.arguments.dropFirst()))
    guard !arguments.inputs.isEmpty, let output = arguments.output else {
        log(usage)
        exit(2)
    }
    if arguments.depthMap != nil && arguments.options.method != .depthMap {
        throw StackError.invalidOption(localized(
            "--depth-map can only be used with --method b.", "--depth-map solo se puede usar con --method b."))
    }

    let selection = try frames(from: arguments.inputs)
    let inputs = selection.frames
    // Images left out of the series are not ours to overwrite either.
    let untouchable = inputs + selection.skipped.filter { !ImageFile.isSavedResult($0) }
    let imageURL = try outputURL(output, inputs: untouchable)
    let depthURL = try arguments.depthMap.map { try outputURL($0, inputs: untouchable) }
    if !selection.skipped.isEmpty {
        let count = selection.skipped.count
        log(localized("Left out of the series: \(count) image files",
                      "Fuera de la serie: \(count) archivos de imagen"))
    }

    let start = Date()
    let interactive = isatty(STDERR_FILENO) != 0
    let stacker = try FocusStacker()
    let method = arguments.options.method.rawValue.uppercased()
    log(localized("\(inputs.count) images, method \(method)", "\(inputs.count) imágenes, método \(method)"))

    let report: FocusStacker.ProgressHandler = { progress in
        let finished = progress.completed == progress.total
        let line = "\(progress.stage.name) \(progress.completed)/\(progress.total)"
        if interactive {
            log("\r\(line)   ", terminator: finished ? "\n" : "")
        } else if finished {
            log(line)
        }
    }
    var ordered = inputs
    if arguments.sortByFocus {
        ordered = try stacker.focusOrder(of: inputs, progress: report)
        let names = ordered.map(\.lastPathComponent).joined(separator: " ")
        log(localized("Focus order: \(names)", "Orden de enfoque: \(names)"))
    }
    let result = try stacker.stack(ordered, options: arguments.options, progress: report)

    try ImageFile.write(result.image, to: imageURL)
    if let depthURL, let depth = result.depthMap { try ImageFile.write(depth, to: depthURL) }
    log(String(format: localized("Saved %@ (%d×%d) in %.1f s", "Guardado %@ (%d×%d) en %.1f s"),
               imageURL.path, result.image.width, result.image.height, Date().timeIntervalSince(start)))
} catch {
    log("Error: \(error.localizedDescription)")
    exit(1)
}
