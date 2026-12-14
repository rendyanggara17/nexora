import Foundation

/// Offline policy shown in the Files UI.
///
/// The policy is metadata only. Google Drive for desktop controls the actual
/// download behavior; Nexora never pretends to toggle an unsupported Drive
/// internal setting.
enum OfflinePolicy: String, CaseIterable, Sendable {
    case alwaysOffline
    case onDemand
    case cloudFirst

    var title: String {
        switch self {
        case .alwaysOffline: return "Always offline"
        case .onDemand: return "On demand"
        case .cloudFirst: return "Cloud first"
        }
    }

    var systemImage: String {
        switch self {
        case .alwaysOffline: return "arrow.down.circle"
        case .onDemand: return "arrow.down.circle.dotted"
        case .cloudFirst: return "cloud"
        }
    }
}

/// Maps a relative path to the recommended offline policy from §8.3.
///
/// Paths may or may not include the `PEB` namespace depending on which folder
/// the user selected as the Drive root.
enum OfflinePolicyResolver {
    static func policy(for relativePath: String) -> OfflinePolicy {
        let components = normalizedComponents(relativePath)

        guard let first = components.first?.lowercased() else {
            return .onDemand
        }

        let second = components.dropFirst().first?.lowercased()

        switch first {
        case "shared":
            switch second {
            case "documents":
                return .alwaysOffline
            case "images", "projects", "downloads":
                return .onDemand
            case "videos":
                return .cloudFirst
            default:
                return .onDemand
            }

        case "personal":
            switch second {
            case "work", "finance":
                return .alwaysOffline
            case "archive":
                return .cloudFirst
            default:
                return .onDemand
            }

        case "devices":
            return .onDemand

        default:
            return .onDemand
        }
    }

    static func normalizedComponents(_ relativePath: String) -> [String] {
        var components = relativePath
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)

        if components.first?.caseInsensitiveCompare("PEB") == .orderedSame {
            components.removeFirst()
        }

        return components
    }
}
