import Foundation

/// Immutable view of one note as read from the source system.
///
/// The snapshot carries the raw HTML; the service derives plain text from it
/// with the pure-Swift transformer, so the conversion does not need the main
/// actor or AppKit.
struct NoteSnapshot: Equatable, Sendable {
    let sourceID: String
    let title: String
    let contentHTML: String
    let folderID: String?
    let folderName: String?
    let createdAt: Date
    let modifiedAt: Date
}

/// Body-free view of a source note.
///
/// Sync uses this to detect added, changed, and deleted notes without reading
/// every note body. Only notes that actually changed are fetched in full.
struct NoteSnapshotSummary: Equatable, Sendable {
    let sourceID: String
    let title: String
    let folderID: String?
    let folderName: String?
    let createdAt: Date
    let modifiedAt: Date
}

struct NoteFolderSnapshot: Equatable, Sendable {
    let sourceID: String
    let name: String
    let accountName: String?
}

enum NotesSourceError: LocalizedError, Equatable {
    case permissionDenied
    case notesUnavailable(String)
    case noteNotFound
    case scriptFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Nexora is not allowed to control Apple Notes. Enable Nexora under System Settings → Privacy & Security → Automation."
        case .notesUnavailable(let message):
            return "Apple Notes is not available: \(message)"
        case .noteNotFound:
            return "The note no longer exists in Apple Notes."
        case .scriptFailed(let message):
            return "Apple Notes automation failed: \(message)"
        }
    }
}

/// Abstraction over Apple Notes so the cache, sync logic, and tests do not
/// depend on AppleScript directly.
protocol NotesSourceProviding: Sendable {
    func fetchFolders() async throws -> [NoteFolderSnapshot]
    /// Metadata-only listing used by sync. Implementations should avoid reading
    /// note bodies here; the default maps a full fetch for compatibility with
    /// simple test doubles.
    func fetchNoteSummaries() async throws -> [NoteSnapshotSummary]
    func fetchNotes() async throws -> [NoteSnapshot]
    func fetchNote(sourceID: String) async throws -> NoteSnapshot?
    func createNote(
        title: String,
        contentHTML: String,
        folderID: String?,
        folderName: String?
    ) async throws -> NoteSnapshot
    func updateNote(sourceID: String, title: String, contentHTML: String) async throws -> NoteSnapshot
}

extension NotesSourceProviding {
    func fetchNoteSummaries() async throws -> [NoteSnapshotSummary] {
        try await fetchNotes().map {
            NoteSnapshotSummary(
                sourceID: $0.sourceID,
                title: $0.title,
                folderID: $0.folderID,
                folderName: $0.folderName,
                createdAt: $0.createdAt,
                modifiedAt: $0.modifiedAt
            )
        }
    }
}
