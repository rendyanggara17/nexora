import Foundation

enum NotesPermissionState: String, Sendable {
    case unknown
    case granted
    case denied

    var title: String {
        switch self {
        case .unknown: return "Unknown"
        case .granted: return "Granted"
        case .denied: return "Denied"
        }
    }
}

struct NoteSyncState: Equatable, Sendable {
    var lastSyncedAt: Date?
    var noteCount: Int
    var permission: NotesPermissionState
    var lastErrorMessage: String?

    static let empty = NoteSyncState(
        lastSyncedAt: nil,
        noteCount: 0,
        permission: .unknown,
        lastErrorMessage: nil
    )

    var isPermissionDenied: Bool {
        permission == .denied
    }
}
