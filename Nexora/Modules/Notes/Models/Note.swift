import Foundation

enum NoteSource: String, CaseIterable, Sendable {
    case appleNotes

    var title: String {
        switch self {
        case .appleNotes: return "Apple Notes"
        }
    }
}

enum NoteSyncStatus: String, CaseIterable, Sendable {
    case synced
    case localModified
    case conflict

    var title: String {
        switch self {
        case .synced: return "Synced"
        case .localModified: return "Local changes"
        case .conflict: return "Conflict"
        }
    }

    /// Conflicts are the only state that blocks a normal save, so the UI can
    /// rely on this to decide when to surface a warning.
    var needsAttention: Bool {
        self == .conflict
    }
}

/// Result of a write that touches Apple Notes.
enum NoteSaveOutcome: Equatable, Sendable {
    /// The change was written to Apple Notes and the cache is up to date.
    case saved
    /// Apple Notes changed concurrently; the local draft was preserved and the
    /// note now requires explicit resolution.
    case conflict
    /// The write did not happen. The reason is available in
    /// `NotesService.lastErrorMessage`.
    case failed
}

/// Lightweight row used by the notes list.
///
/// The list never loads `content_html` or the full `plain_text`; it keeps only
/// a bounded snippet so a large note library does not inflate memory. The full
/// body is fetched on demand when the user selects a note.
struct NoteSummary: Identifiable, Equatable, Sendable {
    let id: UUID
    let sourceNoteID: String
    var title: String
    var folderID: String?
    var folderName: String?
    var modifiedAt: Date
    var syncStatus: NoteSyncStatus
    var snippet: String
}

/// Metadata needed to diff a cached row against the source during sync.
/// Deliberately excludes note bodies, so sync does not read the whole cache.
struct NoteSyncInfo: Equatable, Sendable {
    let id: UUID
    let sourceNoteID: String
    let syncStatus: NoteSyncStatus
    let sourceModifiedAt: Date
    let revision: Int
}

/// Cached representation of a note.
///
/// Apple Notes remains the source of truth. Nexora keeps this cache so it can
/// browse and search notes without touching Apple Notes on every read, and so
/// local edits can be compared against the last observed source revision.
struct Note: Identifiable, Equatable, Sendable {
    let id: UUID
    let source: NoteSource
    let sourceNoteID: String
    var title: String
    var contentHTML: String
    var plainText: String
    var folderID: String?
    var folderName: String?
    var createdAt: Date
    var modifiedAt: Date
    var sourceModifiedAt: Date
    var revision: Int
    var syncStatus: NoteSyncStatus
    var lastSyncedAt: Date?
    var remoteTitle: String?
    var remoteContentHTML: String?
    var remoteModifiedAt: Date?
    var lastErrorMessage: String?

    init(
        id: UUID,
        source: NoteSource = .appleNotes,
        sourceNoteID: String,
        title: String,
        contentHTML: String,
        plainText: String,
        folderID: String? = nil,
        folderName: String? = nil,
        createdAt: Date,
        modifiedAt: Date,
        sourceModifiedAt: Date,
        revision: Int = 1,
        syncStatus: NoteSyncStatus = .synced,
        lastSyncedAt: Date? = nil,
        remoteTitle: String? = nil,
        remoteContentHTML: String? = nil,
        remoteModifiedAt: Date? = nil,
        lastErrorMessage: String? = nil
    ) {
        self.id = id
        self.source = source
        self.sourceNoteID = sourceNoteID
        self.title = title
        self.contentHTML = contentHTML
        self.plainText = plainText
        self.folderID = folderID
        self.folderName = folderName
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.sourceModifiedAt = sourceModifiedAt
        self.revision = revision
        self.syncStatus = syncStatus
        self.lastSyncedAt = lastSyncedAt
        self.remoteTitle = remoteTitle
        self.remoteContentHTML = remoteContentHTML
        self.remoteModifiedAt = remoteModifiedAt
        self.lastErrorMessage = lastErrorMessage
    }
}
