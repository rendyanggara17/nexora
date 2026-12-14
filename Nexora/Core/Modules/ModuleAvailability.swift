import Foundation

enum ModuleAvailability: Equatable, Sendable {
    case available
    case planned(phase: Int)

    var label: String {
        switch self {
        case .available:
            return "Available"
        case .planned(let phase):
            return "Planned · Phase \(phase)"
        }
    }
}
