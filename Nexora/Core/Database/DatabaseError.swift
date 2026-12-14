import Foundation

enum DatabaseError: LocalizedError {
    case notOpen
    case openFailed(path: String, reason: String, code: Int32)
    case statementFailed(sql: String, reason: String, code: Int32)
    case stepFailed(sql: String, reason: String, code: Int32)
    case bindingFailed(index: Int32, code: Int32)
    case duplicateMigration(version: Int32)
    case migrationFailed(version: Int32, reason: String)

    var errorDescription: String? {
        switch self {
        case .notOpen:
            return "The database connection is not open."
        case .openFailed(let path, let reason, let code):
            return "Failed to open database at \(path) (SQLite code \(code)): \(reason)"
        case .statementFailed(_, let reason, let code):
            return "SQLite statement failed (code \(code)): \(reason)"
        case .stepFailed(_, let reason, let code):
            return "SQLite step failed (code \(code)): \(reason)"
        case .bindingFailed(let index, let code):
            return "Failed to bind parameter \(index) (code \(code))."
        case .duplicateMigration(let version):
            return "Duplicate database migration version \(version)."
        case .migrationFailed(let version, let reason):
            return "Database migration \(version) failed: \(reason)"
        }
    }
}
