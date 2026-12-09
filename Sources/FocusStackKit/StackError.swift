import Foundation

public enum StackError: LocalizedError, Equatable {
    case notEnoughFrames
    case notPNG(String)
    case cannotRead(String)
    case cannotWrite(String)
    case mismatchedFrame(String, reason: String)
    case invalidOption(String)
    case metal(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .notEnoughFrames: localized("At least two PNG images are needed.", "Se necesitan al menos dos imágenes PNG.")
        case .notPNG(let name): localized("\(name) is not a PNG file.", "\(name) no es un archivo PNG.")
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
