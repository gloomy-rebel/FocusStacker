import Foundation

public enum StackError: LocalizedError, Equatable {
    case notEnoughFrames
    case unsupportedFormat(String)
    case unsupportedRAW(String)
    case cannotRead(String)
    case cannotWrite(String)
    case mismatchedFrame(String, reason: String)
    case invalidOption(String)
    case metal(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .notEnoughFrames: localized("At least two images are needed.", "Se necesitan al menos dos imágenes.")
        case .unsupportedFormat(let name): localized("\(name) is not in a supported image format.", "\(name) no está en un formato de imagen admitido.")
        case .unsupportedRAW(let name): localized(
            "This version of macOS cannot develop \(name). If your camera offers it, use lossless compression.",
            "Esta versión de macOS no puede revelar \(name). Si tu cámara lo permite, usa compresión sin pérdida.")
        case .cannotRead(let name): localized("Could not read \(name).", "No se pudo leer \(name).")
        case .cannotWrite(let name): localized("Could not write \(name).", "No se pudo escribir \(name).")
        case .mismatchedFrame(let name, let reason): localized("\(name) does not match the first image: \(reason).",
                      "\(name) no coincide con la primera imagen: \(reason).")
        case .invalidOption(let message): message
        case .metal(let message): localized("Metal error: \(message)", "Error de Metal: \(message)")
        case .cancelled: localized("Processing cancelled.", "Proceso cancelado.")
        }
    }
}
