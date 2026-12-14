import Foundation

/// Persists the local metadata index.
///
/// The repository never touches file contents and never talks to Google
/// directly. It only stores what the indexer observed on disk.
actor FileIndexRepository {
    private let database: DatabaseManager

    init(database: DatabaseManager) {
        self.database = database
    }

    // MARK: - Index lifecycle

    /// Allocates a new scan token. Rows written with an older token are pruned
    /// by `finishIndex` once a scan completes successfully.
    func beginIndex() async throws -> Int64 {
        let rows = try await database.query(
            "SELECT scan_token FROM file_index_state WHERE id = 1;"
        )
        let current = rows.first?.int64("scan_token") ?? 0
        let token = current + 1

        try await database.run(
            """
            INSERT INTO file_index_state (id, scan_token) VALUES (1, ?)
            ON CONFLICT(id) DO UPDATE SET scan_token = excluded.scan_token;
            """,
            bindings: [.integer(token)]
        )

        return token
    }

    func upsert(_ records: [IndexedFile], scanToken: Int64) async throws {
        guard !records.isEmpty else { return }

        let sql = Self.upsertSQL
        try await database.transaction { connection in
            for record in records {
                try connection.run(sql, bindings: Self.bindings(for: record, scanToken: scanToken))
            }
        }
    }

    func finishIndex(
        rootPath: String,
        token: Int64,
        fileCount: Int,
        indexedAt: Date
    ) async throws {
        try await database.transaction { connection in
            try connection.run(
                "DELETE FROM indexed_files WHERE scan_token != ?;",
                bindings: [.integer(token)]
            )
            try connection.run(
                """
                UPDATE file_index_state
                SET root_path = ?, last_indexed_at = ?, file_count = ?
                WHERE id = 1;
                """,
                bindings: [
                    .text(rootPath),
                    .real(indexedAt.timeIntervalSince1970),
                    .integer(Int64(fileCount))
                ]
            )
        }
    }

    /// Removes partial rows when a scan is cancelled or fails. Previously
    /// indexed rows keep their old token and stay visible.
    func abortIndex(token: Int64) async throws {
        try await database.run(
            "DELETE FROM indexed_files WHERE scan_token = ?;",
            bindings: [.integer(token)]
        )
    }

    // MARK: - Queries

    func files(query: FileQuery) async throws -> [IndexedFile] {
        var clauses: [String] = []
        var bindings: [SQLiteValue] = []

        if let section = query.section {
            clauses.append("section = ?")
            bindings.append(.text(section.rawValue))
        }

        if query.favoritesOnly {
            clauses.append("is_favorite = 1")
        }

        let trimmedSearch = query.search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSearch.isEmpty {
            clauses.append("(name LIKE ? ESCAPE '\\' OR relative_path LIKE ? ESCAPE '\\')")
            let pattern = "%\(Self.escapedLike(trimmedSearch))%"
            bindings.append(.text(pattern))
            bindings.append(.text(pattern))
        }

        // A size filter is about junk files; folders stay visible so the list
        // remains browsable even though their reported size is zero.
        if let minimumBytes = query.minimumBytes {
            clauses.append("(is_directory = 1 OR byte_size >= ?)")
            bindings.append(.integer(minimumBytes))
        }

        var sql = "SELECT * FROM indexed_files"
        if !clauses.isEmpty {
            sql += " WHERE " + clauses.joined(separator: " AND ")
        }

        switch query.sort {
        case .name:
            sql += " ORDER BY name COLLATE NOCASE ASC"
        case .modifiedDescending:
            sql += " ORDER BY modified_at DESC"
        }

        sql += " LIMIT ?;"
        bindings.append(.integer(Int64(query.limit)))

        let rows = try await database.query(sql, bindings: bindings)
        return rows.compactMap(Self.file(from:))
    }

    func setFavorite(_ favorite: Bool, relativePath: String) async throws {
        try await database.run(
            "UPDATE indexed_files SET is_favorite = ? WHERE relative_path = ?;",
            bindings: [.integer(favorite ? 1 : 0), .text(relativePath)]
        )
    }

    func stats() async throws -> FileIndexStats {
        let rows = try await database.query(
            """
            SELECT
                COUNT(*) AS total,
                COALESCE(SUM(CASE WHEN is_directory = 0 THEN 1 ELSE 0 END), 0) AS files,
                COALESCE(SUM(CASE WHEN is_directory = 1 THEN 1 ELSE 0 END), 0) AS folders,
                COALESCE(SUM(CASE WHEN availability = 'cloud' THEN 1 ELSE 0 END), 0) AS cloud,
                COALESCE(SUM(CASE WHEN is_favorite = 1 THEN 1 ELSE 0 END), 0) AS favorites
            FROM indexed_files;
            """
        )

        guard let row = rows.first else { return .empty }

        return FileIndexStats(
            total: Int(row.int64("total") ?? 0),
            files: Int(row.int64("files") ?? 0),
            folders: Int(row.int64("folders") ?? 0),
            cloudOnly: Int(row.int64("cloud") ?? 0),
            favorites: Int(row.int64("favorites") ?? 0)
        )
    }

    func state() async throws -> FileIndexState {
        let rows = try await database.query(
            "SELECT root_path, last_indexed_at, file_count FROM file_index_state WHERE id = 1;"
        )

        guard let row = rows.first else { return .empty }

        return FileIndexState(
            rootPath: row.text("root_path"),
            lastIndexedAt: row.double("last_indexed_at").map(Date.init(timeIntervalSince1970:)),
            fileCount: Int(row.int64("file_count") ?? 0)
        )
    }

    func count() async throws -> Int {
        let rows = try await database.query("SELECT COUNT(*) AS count FROM indexed_files;")

        guard case .integer(let count)? = rows.first?["count"] else { return 0 }
        return Int(count)
    }

    func clear() async throws {
        try await database.transaction { connection in
            try connection.execute("DELETE FROM indexed_files;")
            try connection.run(
                """
                UPDATE file_index_state
                SET root_path = NULL, last_indexed_at = NULL, file_count = 0
                WHERE id = 1;
                """
            )
        }
    }

    // MARK: - SQL

    private static let upsertSQL = """
    INSERT INTO indexed_files (
        relative_path, name, kind, mime_type, byte_size, modified_at,
        is_directory, availability, offline_policy, section,
        is_favorite, indexed_at, scan_token
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?)
    ON CONFLICT(relative_path) DO UPDATE SET
        name = excluded.name,
        kind = excluded.kind,
        mime_type = excluded.mime_type,
        byte_size = excluded.byte_size,
        modified_at = excluded.modified_at,
        is_directory = excluded.is_directory,
        availability = excluded.availability,
        offline_policy = excluded.offline_policy,
        section = excluded.section,
        indexed_at = excluded.indexed_at,
        scan_token = excluded.scan_token;
    """

    private static func bindings(for record: IndexedFile, scanToken: Int64) -> [SQLiteValue] {
        [
            .text(record.relativePath),
            .text(record.name),
            .text(record.kind.rawValue),
            record.mimeType.map(SQLiteValue.text) ?? .null,
            .integer(record.byteSize),
            .real(record.modifiedAt.timeIntervalSince1970),
            .integer(record.isDirectory ? 1 : 0),
            .text(record.availability.rawValue),
            .text(record.offlinePolicy.rawValue),
            .text(record.section.rawValue),
            .real(record.indexedAt.timeIntervalSince1970),
            .integer(scanToken)
        ]
    }

    private static func escapedLike(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    private static func file(from row: SQLiteRow) -> IndexedFile? {
        guard let relativePath = row.text("relative_path"),
              let name = row.text("name"),
              let kind = row.text("kind").flatMap(FileKind.init(rawValue:)),
              let availability = row.text("availability").flatMap(FileAvailability.init(rawValue:)),
              let offlinePolicy = row.text("offline_policy").flatMap(OfflinePolicy.init(rawValue:)),
              let section = row.text("section").flatMap(FileSection.init(rawValue:)),
              let modifiedAt = row.double("modified_at"),
              let indexedAt = row.double("indexed_at") else {
            return nil
        }

        return IndexedFile(
            relativePath: relativePath,
            name: name,
            kind: kind,
            mimeType: row.text("mime_type"),
            byteSize: Int64(row.int64("byte_size") ?? 0),
            modifiedAt: Date(timeIntervalSince1970: modifiedAt),
            isDirectory: (row.int64("is_directory") ?? 0) != 0,
            availability: availability,
            offlinePolicy: offlinePolicy,
            section: section,
            indexedAt: Date(timeIntervalSince1970: indexedAt),
            isFavorite: (row.int64("is_favorite") ?? 0) != 0
        )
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
