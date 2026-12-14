import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Thin wrapper around a single SQLite connection.
///
/// Not thread-safe on its own: it is owned and serialized by `DatabaseManager`.
final class SQLiteConnection {
    let path: String

    private var handle: OpaquePointer?

    init(path: String) throws {
        self.path = path

        var database: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(path, &database, flags, nil)

        guard result == SQLITE_OK, let database else {
            let reason = database.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            if let database {
                sqlite3_close_v2(database)
            }
            throw DatabaseError.openFailed(path: path, reason: reason, code: result)
        }

        self.handle = database
    }

    deinit {
        close()
    }

    func close() {
        guard let handle else { return }
        sqlite3_close_v2(handle)
        self.handle = nil
    }

    func execute(_ sql: String) throws {
        guard let handle else { throw DatabaseError.notOpen }

        var errorPointer: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(handle, sql, nil, nil, &errorPointer)

        guard result == SQLITE_OK else {
            let reason = errorPointer.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(handle))
            sqlite3_free(errorPointer)
            throw DatabaseError.statementFailed(sql: sql, reason: reason, code: result)
        }
    }

    func run(_ sql: String, bindings: [SQLiteValue] = []) throws {
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }

        try bind(bindings, to: statement)

        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE || result == SQLITE_ROW else {
            throw stepError(sql: sql, statement: statement, code: result)
        }
    }

    func query(_ sql: String, bindings: [SQLiteValue] = []) throws -> [SQLiteRow] {
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }

        try bind(bindings, to: statement)

        var rows: [SQLiteRow] = []

        while true {
            let result = sqlite3_step(statement)

            if result == SQLITE_ROW {
                rows.append(readRow(from: statement))
            } else if result == SQLITE_DONE {
                break
            } else {
                throw stepError(sql: sql, statement: statement, code: result)
            }
        }

        return rows
    }

    // MARK: - Private

    private func prepare(_ sql: String) throws -> OpaquePointer {
        guard let handle else { throw DatabaseError.notOpen }

        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)

        guard result == SQLITE_OK, let statement else {
            throw DatabaseError.statementFailed(
                sql: sql,
                reason: String(cString: sqlite3_errmsg(handle)),
                code: result
            )
        }

        return statement
    }

    private func bind(_ values: [SQLiteValue], to statement: OpaquePointer) throws {
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32

            switch value {
            case .null:
                result = sqlite3_bind_null(statement, index)
            case .integer(let integer):
                result = sqlite3_bind_int64(statement, index, integer)
            case .real(let real):
                result = sqlite3_bind_double(statement, index, real)
            case .text(let text):
                result = sqlite3_bind_text(statement, index, text, -1, sqliteTransient)
            case .blob(let data):
                result = data.withUnsafeBytes { buffer in
                    sqlite3_bind_blob(statement, index, buffer.baseAddress, Int32(buffer.count), sqliteTransient)
                }
            }

            guard result == SQLITE_OK else {
                throw DatabaseError.bindingFailed(index: index, code: result)
            }
        }
    }

    private func readRow(from statement: OpaquePointer) -> SQLiteRow {
        var row: SQLiteRow = [:]
        let columnCount = sqlite3_column_count(statement)

        for index in 0..<columnCount {
            let name = String(cString: sqlite3_column_name(statement, index))
            row[name] = readValue(from: statement, column: index)
        }

        return row
    }

    private func readValue(from statement: OpaquePointer, column: Int32) -> SQLiteValue {
        switch sqlite3_column_type(statement, column) {
        case SQLITE_INTEGER:
            return .integer(sqlite3_column_int64(statement, column))
        case SQLITE_FLOAT:
            return .real(sqlite3_column_double(statement, column))
        case SQLITE_TEXT:
            guard let text = sqlite3_column_text(statement, column) else { return .null }
            return .text(String(cString: text))
        case SQLITE_BLOB:
            guard let bytes = sqlite3_column_blob(statement, column) else { return .null }
            let count = Int(sqlite3_column_bytes(statement, column))
            return .blob(Data(bytes: bytes, count: count))
        default:
            return .null
        }
    }

    private func stepError(sql: String, statement: OpaquePointer, code: Int32) -> DatabaseError {
        let reason = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
        return .stepFailed(sql: sql, reason: reason, code: code)
    }
}
