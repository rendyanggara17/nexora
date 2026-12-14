import Foundation

/// Navigation sections inside the Files screen from §8.3.
enum FilesSection: String, CaseIterable, Identifiable, Sendable {
    case overview
    case shared
    case personal
    case devices
    case recent
    case favorites

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .shared: return "Shared"
        case .personal: return "Personal"
        case .devices: return "Devices"
        case .recent: return "Recent"
        case .favorites: return "Favorites"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .shared: return "person.2"
        case .personal: return "person"
        case .devices: return "desktopcomputer"
        case .recent: return "clock"
        case .favorites: return "star"
        }
    }
}
