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
        case .notEnoughFrames: "Se necesitan al menos dos imágenes PNG."
        case .notPNG(let name): "\(name) no es un archivo PNG."
        case .cannotRead(let name): "No se pudo leer \(name)."
        case .cannotWrite(let name): "No se pudo escribir \(name)."
        case .mismatchedFrame(let name, let reason): "\(name) no coincide con la primera imagen: \(reason)."
        case .invalidOption(let message): message
        case .metal(let message): "Error de Metal: \(message)"
        case .cancelled: "Proceso cancelado."
        }
    }
}
