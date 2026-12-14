import Foundation

enum NexoraError: LocalizedError {
    case moduleAlreadyRegistered(ModuleIdentifier)

    var errorDescription: String? {
        switch self {
        case .moduleAlreadyRegistered(let identifier):
            return "A module with identifier '\(identifier.rawValue)' is already registered."
        }
    }
}
