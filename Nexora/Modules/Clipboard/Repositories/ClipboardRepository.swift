import Foundation

actor ClipboardRepository {
    /// Columns needed by the history list.
    ///
    /// `rich_text_rtf` is deliberately excluded: a single record may carry up to
    /// 1 MB of RTF, and the list only renders plain text. The blob is fetched on
    /// demand when an item is copied back to the pasteboard.
    private static let listColumns = """
        id, kind, text_content, file_paths, color_hex,
        attachment_file_name, byte_size, source_app_name,
        source_app_bundle_id, created_at, is_pinned
        """

    private let database: DatabaseManager

    init(database: DatabaseManager) {
        self.database = database
    }

    func insert(_ item: ClipboardItem) async throws {
        let filePathsJSON = try Self.encodeFilePaths(item.filePaths)
        let richText = item.richTextRTF.map { SQLiteValue.blob($0) } ?? .null

        try await database.run(
            """
            INSERT INTO clipboard_items (
                id, kind, text_content, rich_text_rtf, file_paths, color_hex,
                attachment_file_name, byte_size, source_app_name,
                source_app_bundle_id, created_at, is_pinned
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            bindings: [
                .text(item.id.uuidString),
                .text(item.kind.rawValue),
                Self.optionalText(item.text),
                richText,
                .text(filePathsJSON),
                Self.optionalText(item.colorHex),
                Self.optionalText(item.attachmentFileName),
                .integer(Int64(item.byteSize)),
                Self.optionalText(item.sourceAppName),
                Self.optionalText(item.sourceAppBundleID),
                .real(item.createdAt.timeIntervalSince1970),
                .integer(item.isPinned ? 1 : 0)
            ]
        )
    }

    func items(limit: Int = 200, search: String? = nil) async throws -> [ClipboardItem] {
        var sql = "SELECT \(Self.listColumns) FROM clipboard_items"
        var bindings: [SQLiteValue] = []

        if let search, !search.isEmpty {
            sql += """
             WHERE text_content LIKE ?
                OR file_paths LIKE ?
                OR color_hex LIKE ?
                OR source_app_name LIKE ?
            """
            let pattern = "%\(search)%"
            bindings = [.text(pattern), .text(pattern), .text(pattern), .text(pattern)]
        }

        sql += " ORDER BY is_pinned DESC, created_at DESC LIMIT ?;"
        bindings.append(.integer(Int64(limit)))

        let rows = try await database.query(sql, bindings: bindings)
        return rows.compactMap(Self.item(from:))
    }

    func item(id: UUID) async throws -> ClipboardItem? {
        let rows = try await database.query(
            "SELECT \(Self.listColumns) FROM clipboard_items WHERE id = ? LIMIT 1;",
            bindings: [.text(id.uuidString)]
        )
        return rows.first.flatMap(Self.item(from:))
    }

    func setPinned(_ pinned: Bool, id: UUID) async throws {
        try await database.run(
            "UPDATE clipboard_items SET is_pinned = ? WHERE id = ?;",
            bindings: [.integer(pinned ? 1 : 0), .text(id.uuidString)]
        )
    }

    func delete(id: UUID) async throws -> ClipboardDeletedItem? {
        let rows = try await database.query(
            "SELECT id, attachment_file_name FROM clipboard_items WHERE id = ? LIMIT 1;",
            bindings: [.text(id.uuidString)]
        )
        guard let removed = rows.first.flatMap(Self.deletedItem(from:)) else { return nil }

        try await database.run(
            "DELETE FROM clipboard_items WHERE id = ?;",
            bindings: [.text(id.uuidString)]
        )

        return removed
    }

    func deleteAll() async throws -> [ClipboardDeletedItem] {
        let rows = try await database.query(
            "SELECT id, attachment_file_name FROM clipboard_items;"
        )
        let removed = rows.compactMap(Self.deletedItem(from:))

        try await database.execute("DELETE FROM clipboard_items;")

        return removed
    }

    /// Deletes non-pinned records older than `date` and returns the attachment
    /// names so their files can be removed as well.
    func deleteExpired(before date: Date) async throws -> [ClipboardDeletedItem] {
        let cutoff = date.timeIntervalSince1970

        let rows = try await database.query(
            """
            SELECT id, attachment_file_name FROM clipboard_items
            WHERE is_pinned = 0 AND created_at < ?;
            """,
            bindings: [.real(cutoff)]
        )
        let removed = rows.compactMap(Self.deletedItem(from:))

        if !removed.isEmpty {
            try await database.run(
                "DELETE FROM clipboard_items WHERE is_pinned = 0 AND created_at < ?;",
                bindings: [.real(cutoff)]
            )
        }

        return removed
    }

    /// Loads the rich-text payload for one record.
    ///
    /// The history list never selects `rich_text_rtf`, so the blob is read only
    /// when the user copies that item back to the pasteboard.
    func richText(id: UUID) async throws -> Data? {
        let rows = try await database.query(
            "SELECT rich_text_rtf FROM clipboard_items WHERE id = ? LIMIT 1;",
            bindings: [.text(id.uuidString)]
        )
        return rows.first?.data("rich_text_rtf")
    }

    func count() async throws -> Int {
        let rows = try await database.query("SELECT COUNT(*) AS count FROM clipboard_items;")

        guard case .integer(let count)? = rows.first?["count"] else { return 0 }
        return Int(count)
    }

    // MARK: - Mapping

    private static func encodeFilePaths(_ paths: [String]) throws -> String {
        let data = try JSONEncoder().encode(paths)
        return String(decoding: data, as: UTF8.self)
    }

    private static func optionalText(_ value: String?) -> SQLiteValue {
        value.map(SQLiteValue.text) ?? .null
    }

    /// Maps a history-list row. `rich_text_rtf` is never present in the
    /// projection, so the model stays small; call `richText(id:)` for the blob.
    private static func item(from row: SQLiteRow) -> ClipboardItem? {
        guard let idString = row.text("id"),
              let id = UUID(uuidString: idString),
              let kindString = row.text("kind"),
              let kind = ClipboardKind(rawValue: kindString),
              let createdAt = row.double("created_at") else {
            return nil
        }

        let filePaths: [String]
        if let json = row.text("file_paths"),
           let decoded = try? JSONDecoder().decode([String].self, from: Data(json.utf8)) {
            filePaths = decoded
        } else {
            filePaths = []
        }

        return ClipboardItem(
            id: id,
            kind: kind,
            text: row.text("text_content"),
            richTextRTF: nil,
            filePaths: filePaths,
            colorHex: row.text("color_hex"),
            attachmentFileName: row.text("attachment_file_name"),
            byteSize: Int(row.int64("byte_size") ?? 0),
            sourceAppName: row.text("source_app_name"),
            sourceAppBundleID: row.text("source_app_bundle_id"),
            createdAt: Date(timeIntervalSince1970: createdAt),
            isPinned: (row.int64("is_pinned") ?? 0) != 0
        )
    }

    private static func deletedItem(from row: SQLiteRow) -> ClipboardDeletedItem? {
        guard let idString = row.text("id"),
              let id = UUID(uuidString: idString) else {
            return nil
        }

        return ClipboardDeletedItem(
            id: id,
            attachmentFileName: row.text("attachment_file_name")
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

    func data(_ key: String) -> Data? {
        if case .blob(let value)? = self[key] { return value }
        return nil
    }
}
