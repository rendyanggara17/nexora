import Foundation

/// Persists the local Apple Notes cache.
///
/// The cache is a projection of Apple Notes, not a replacement for it. The
/// repository never talks to Notes.app; it only stores snapshots supplied by a
/// `NotesSourceProviding` implementation.
actor NotesRepository {
    private let database: DatabaseManager

    init(database: DatabaseManager) {
        self.database = database
    }

    // MARK: - Notes

    /// Inserts or updates notes.
    ///
    /// The conflict target is `(source, source_note_id)`, so a snapshot from
    /// Apple Notes updates the existing Nexora row even if the caller generated
    /// a new local UUID. Favorites or other purely local fields would have to be
    /// preserved here; the current cache has none.
    func upsert(_ notes: [Note]) async throws {
        guard !notes.isEmpty else { return }

        try await database.transaction { connection in
            for note in notes {
                try connection.run(Self.upsertSQL, bindings: Self.bindings(for: note))
            }
        }
    }

    /// Full-body query. Used by the LAN API for one bounded page; the UI and
    /// sync use `summaries(query:)` and `syncInfos()` instead.
    func notes(query: NoteQuery) async throws -> [Note] {
        var clauses: [String] = []
        var bindings: [SQLiteValue] = []

        if let folderID = query.folderID {
            clauses.append("folder_id = ?")
            bindings.append(.text(folderID))
        }

        let search = query.search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty {
            clauses.append("(title LIKE ? ESCAPE '\\' OR plain_text LIKE ? ESCAPE '\\')")
            let pattern = "%\(Self.escapedLike(search))%"
            bindings.append(.text(pattern))
            bindings.append(.text(pattern))
        }

        var sql = "SELECT * FROM notes"
        if !clauses.isEmpty {
            sql += " WHERE " + clauses.joined(separator: " AND ")
        }
        sql += " ORDER BY modified_at DESC LIMIT ?;"
        bindings.append(.integer(Int64(query.limit)))

        let rows = try await database.query(sql, bindings: bindings)
        return rows.compactMap(Self.note(from:))
    }

    /// Body-free list query for the notes UI. Only the first 200 characters of
    /// `plain_text` are returned as a snippet, so large note bodies are never
    /// decoded into Swift strings for the list.
    func summaries(query: NoteQuery) async throws -> [NoteSummary] {
        var clauses: [String] = []
        var bindings: [SQLiteValue] = []

        if let folderID = query.folderID {
            clauses.append("folder_id = ?")
            bindings.append(.text(folderID))
        }

        let search = query.search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty {
            clauses.append("(title LIKE ? ESCAPE '\\' OR plain_text LIKE ? ESCAPE '\\')")
            let pattern = "%\(Self.escapedLike(search))%"
            bindings.append(.text(pattern))
            bindings.append(.text(pattern))
        }

        var sql = """
        SELECT
            id, source_note_id, title, folder_id, folder_name,
            modified_at, sync_status,
            substr(COALESCE(plain_text, ''), 1, 200) AS snippet
        FROM notes
        """
        if !clauses.isEmpty {
            sql += " WHERE " + clauses.joined(separator: " AND ")
        }
        sql += " ORDER BY modified_at DESC LIMIT ?;"
        bindings.append(.integer(Int64(query.limit)))

        let rows = try await database.query(sql, bindings: bindings)
        return rows.compactMap(Self.summary(from:))
    }

    /// Lightweight projection used by sync. Excludes `content_html` and
    /// `plain_text`, keeping the sync diff independent of note size.
    func syncInfos() async throws -> [NoteSyncInfo] {
        let rows = try await database.query(
            """
            SELECT id, source_note_id, sync_status, source_modified_at, revision
            FROM notes;
            """
        )

        return rows.compactMap { row in
            guard let idText = row.text("id"),
                  let id = UUID(uuidString: idText),
                  let sourceNoteID = row.text("source_note_id"),
                  let statusText = row.text("sync_status"),
                  let status = NoteSyncStatus(rawValue: statusText),
                  let sourceModifiedAt = row.double("source_modified_at") else {
                return nil
            }

            return NoteSyncInfo(
                id: id,
                sourceNoteID: sourceNoteID,
                syncStatus: status,
                sourceModifiedAt: Date(timeIntervalSince1970: sourceModifiedAt),
                revision: Int(row.int64("revision") ?? 1)
            )
        }
    }

    func note(sourceID: String) async throws -> Note? {
        let rows = try await database.query(
            "SELECT * FROM notes WHERE source = ? AND source_note_id = ? LIMIT 1;",
            bindings: [
                .text(NoteSource.appleNotes.rawValue),
                .text(sourceID)
            ]
        )
        return rows.first.flatMap(Self.note(from:))
    }

    func note(id: UUID) async throws -> Note? {
        let rows = try await database.query(
            "SELECT * FROM notes WHERE id = ? LIMIT 1;",
            bindings: [.text(id.uuidString)]
        )
        return rows.first.flatMap(Self.note(from:))
    }

    func count() async throws -> Int {
        let rows = try await database.query("SELECT COUNT(*) AS count FROM notes;")
        return Int(rows.first?.int64("count") ?? 0)
    }

    func delete(ids: [UUID]) async throws {
        guard !ids.isEmpty else { return }

        try await database.transaction { connection in
            for id in ids {
                try connection.run(
                    "DELETE FROM notes WHERE id = ?;",
                    bindings: [.text(id.uuidString)]
                )
            }
        }
    }

    /// Removes cached notes without touching Apple Notes. The permission state
    /// is preserved so the UI does not pretend the Automation grant was lost.
    func clearNotes() async throws {
        try await database.transaction { connection in
            try connection.execute("DELETE FROM notes;")
            try connection.execute("DELETE FROM note_folders;")
            try connection.run(
                """
                UPDATE note_sync_state
                SET last_synced_at = NULL, note_count = 0, last_error = NULL
                WHERE id = 1;
                """
            )
        }
    }

    // MARK: - Folders

    func replaceFolders(_ folders: [NoteFolderSnapshot]) async throws {
        try await database.transaction { connection in
            try connection.execute("DELETE FROM note_folders;")

            let syncedAt = Date().timeIntervalSince1970
            for folder in folders {
                try connection.run(
                    """
                    INSERT INTO note_folders (
                        source, source_folder_id, name, account_name, synced_at
                    ) VALUES (?, ?, ?, ?, ?);
                    """,
                    bindings: [
                        .text(NoteSource.appleNotes.rawValue),
                        .text(folder.sourceID),
                        .text(folder.name),
                        folder.accountName.map(SQLiteValue.text) ?? .null,
                        .real(syncedAt)
                    ]
                )
            }
        }
    }

    func folders() async throws -> [NoteFolder] {
        let rows = try await database.query(
            """
            SELECT
                f.source_folder_id,
                f.name,
                f.account_name,
                (
                    SELECT COUNT(*) FROM notes n
                    WHERE n.folder_id = f.source_folder_id
                ) AS note_count
            FROM note_folders f
            WHERE f.source = ?
            ORDER BY f.name COLLATE NOCASE ASC;
            """,
            bindings: [.text(NoteSource.appleNotes.rawValue)]
        )

        return rows.compactMap { row in
            guard let sourceID = row.text("source_folder_id"),
                  let name = row.text("name") else {
                return nil
            }

            return NoteFolder(
                id: sourceID,
                name: name,
                accountName: row.text("account_name"),
                noteCount: Int(row.int64("note_count") ?? 0)
            )
        }
    }

    // MARK: - Sync state

    func state() async throws -> NoteSyncState {
        let rows = try await database.query(
            """
            SELECT last_synced_at, note_count, permission_state, last_error
            FROM note_sync_state WHERE id = 1;
            """
        )

        guard let row = rows.first else { return .empty }

        let permission = row.text("permission_state")
            .flatMap(NotesPermissionState.init(rawValue:)) ?? .unknown

        return NoteSyncState(
            lastSyncedAt: row.double("last_synced_at").map(Date.init(timeIntervalSince1970:)),
            noteCount: Int(row.int64("note_count") ?? 0),
            permission: permission,
            lastErrorMessage: row.text("last_error")
        )
    }

    func updateState(_ state: NoteSyncState) async throws {
        try await database.run(
            """
            UPDATE note_sync_state
            SET last_synced_at = ?, note_count = ?, permission_state = ?, last_error = ?
            WHERE id = 1;
            """,
            bindings: [
                state.lastSyncedAt.map { .real($0.timeIntervalSince1970) } ?? .null,
                .integer(Int64(state.noteCount)),
                .text(state.permission.rawValue),
                state.lastErrorMessage.map(SQLiteValue.text) ?? .null
            ]
        )
    }

    // MARK: - SQL

    private static let upsertSQL = """
    INSERT INTO notes (
        id, source, source_note_id, title, content_html, plain_text,
        folder_id, folder_name, created_at, modified_at, source_modified_at,
        revision, sync_status, last_synced_at, remote_title, remote_content_html,
        remote_modified_at, last_error
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(source, source_note_id) DO UPDATE SET
        title = excluded.title,
        content_html = excluded.content_html,
        plain_text = excluded.plain_text,
        folder_id = excluded.folder_id,
        folder_name = excluded.folder_name,
        created_at = excluded.created_at,
        modified_at = excluded.modified_at,
        source_modified_at = excluded.source_modified_at,
        revision = excluded.revision,
        sync_status = excluded.sync_status,
        last_synced_at = excluded.last_synced_at,
        remote_title = excluded.remote_title,
        remote_content_html = excluded.remote_content_html,
        remote_modified_at = excluded.remote_modified_at,
        last_error = excluded.last_error;
    """

    private static func bindings(for note: Note) -> [SQLiteValue] {
        [
            .text(note.id.uuidString),
            .text(note.source.rawValue),
            .text(note.sourceNoteID),
            .text(note.title),
            .text(note.contentHTML),
            .text(note.plainText),
            note.folderID.map(SQLiteValue.text) ?? .null,
            note.folderName.map(SQLiteValue.text) ?? .null,
            .real(note.createdAt.timeIntervalSince1970),
            .real(note.modifiedAt.timeIntervalSince1970),
            .real(note.sourceModifiedAt.timeIntervalSince1970),
            .integer(Int64(note.revision)),
            .text(note.syncStatus.rawValue),
            note.lastSyncedAt.map { .real($0.timeIntervalSince1970) } ?? .null,
            note.remoteTitle.map(SQLiteValue.text) ?? .null,
            note.remoteContentHTML.map(SQLiteValue.text) ?? .null,
            note.remoteModifiedAt.map { .real($0.timeIntervalSince1970) } ?? .null,
            note.lastErrorMessage.map(SQLiteValue.text) ?? .null
        ]
    }

    private static func summary(from row: SQLiteRow) -> NoteSummary? {
        guard let idText = row.text("id"),
              let id = UUID(uuidString: idText),
              let sourceNoteID = row.text("source_note_id"),
              let title = row.text("title"),
              let modifiedAt = row.double("modified_at"),
              let statusText = row.text("sync_status"),
              let status = NoteSyncStatus(rawValue: statusText) else {
            return nil
        }

        return NoteSummary(
            id: id,
            sourceNoteID: sourceNoteID,
            title: title,
            folderID: row.text("folder_id"),
            folderName: row.text("folder_name"),
            modifiedAt: Date(timeIntervalSince1970: modifiedAt),
            syncStatus: status,
            snippet: row.text("snippet") ?? ""
        )
    }

    private static func note(from row: SQLiteRow) -> Note? {
        guard let idText = row.text("id"),
              let id = UUID(uuidString: idText),
              let sourceText = row.text("source"),
              let source = NoteSource(rawValue: sourceText),
              let sourceNoteID = row.text("source_note_id"),
              let title = row.text("title"),
              let contentHTML = row.text("content_html"),
              let plainText = row.text("plain_text"),
              let createdAt = row.double("created_at"),
              let modifiedAt = row.double("modified_at"),
              let sourceModifiedAt = row.double("source_modified_at"),
              let statusText = row.text("sync_status"),
              let status = NoteSyncStatus(rawValue: statusText) else {
            return nil
        }

        return Note(
            id: id,
            source: source,
            sourceNoteID: sourceNoteID,
            title: title,
            contentHTML: contentHTML,
            plainText: plainText,
            folderID: row.text("folder_id"),
            folderName: row.text("folder_name"),
            createdAt: Date(timeIntervalSince1970: createdAt),
            modifiedAt: Date(timeIntervalSince1970: modifiedAt),
            sourceModifiedAt: Date(timeIntervalSince1970: sourceModifiedAt),
            revision: Int(row.int64("revision") ?? 1),
            syncStatus: status,
            lastSyncedAt: row.double("last_synced_at").map(Date.init(timeIntervalSince1970:)),
            remoteTitle: row.text("remote_title"),
            remoteContentHTML: row.text("remote_content_html"),
            remoteModifiedAt: row.double("remote_modified_at").map(Date.init(timeIntervalSince1970:)),
            lastErrorMessage: row.text("last_error")
        )
    }

    private static func escapedLike(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}

private extension SQLiteRow {
    func text(_ key: String) -> String? {
        if case .text(let value)? = self[key] { return value }
        return nil
    }

    func int64(_ key: String) -> Int64? {
        if case .integer(let value)? = self[key] { return value }
        return nil
    }

    func double(_ key: String) -> Double? {
        switch self[key] {
        case .real(let value)?:
            return value
        case .integer(let value)?:
            return Double(value)
        default:
            return nil
        }
    }
}
