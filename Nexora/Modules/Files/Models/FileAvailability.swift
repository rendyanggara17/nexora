import Foundation

/// Local availability of a file at index time.
///
/// Google Drive for desktop uses a File Provider mount, so there is no single
/// public API that reports download state for every provider. Nexora therefore
/// uses a conservative heuristic and labels uncertain values as `unknown`
/// instead of guessing.
enum FileAvailability: String, CaseIterable, Sendable {
    case local
    case cloud
    case unknown

    var title: String {
        switch self {
        case .local: return "Local"
        case .cloud: return "Cloud"
        case .unknown: return "Unknown"
        }
    }

    var systemImage: String {
        switch self {
        case .local: return "internaldrive"
        case .cloud: return "cloud"
        case .unknown: return "questionmark.circle"
        }
    }
}
