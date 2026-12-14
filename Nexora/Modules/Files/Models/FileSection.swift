import Foundation

/// Storage-level section used for indexed rows.
///
/// Files outside the recommended `Shared`, `Personal`, and `Devices`
/// namespaces are kept in `other` so they still appear in Overview and search.
enum FileSection: String, CaseIterable, Sendable {
    case shared
    case personal
    case devices
    case other

    var title: String {
        switch self {
        case .shared: return "Shared"
        case .personal: return "Personal"
        case .devices: return "Devices"
        case .other: return "Other"
        }
    }

    static func resolve(relativePath: String) -> FileSection {
        let components = OfflinePolicyResolver.normalizedComponents(relativePath)

        guard let first = components.first?.lowercased() else {
            return .other
        }

        switch first {
        case "shared": return .shared
        case "personal": return .personal
        case "devices": return .devices
        default: return .other
        }
    }
}
