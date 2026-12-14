import Foundation

/// Serialized owner of the application's SQLite connection.
///
/// All access happens through the actor, keeping database work off the main
/// thread and serializing statements. Migrations are tracked with
/// `PRAGMA user_version` and audited in `schema_migrations`.
actor DatabaseManager {
    let databaseURL: URL

    private let migrations: [Migration]
    private let logger: Logging
    private var connection: SQLiteConnection?
    private var isInitialized = false

    init(
        databaseURL: URL,
        migrations: [Migration] = DatabaseMigrations.all,
        logger: Logging
    ) {
        self.databaseURL = databaseURL
        self.migrations = migrations
        self.logger = logger
    }

    var isReady: Bool {
        isInitialized
    }

    func initialize() throws {
        guard !isInitialized else { return }

        try createParentDirectoryIfNeeded()

        let connection = try SQLiteConnection(path: databaseURL.path)
        self.connection = connection

        do {
            try configure(connection)
            try createMigrationTable(on: connection)
            try runMigrations(on: connection)

            let version = try currentSchemaVersion(on: connection)
            isInitialized = true
            logger.info("SQLite ready. File: \(databaseURL.lastPathComponent), schema version: \(version).")
        } catch {
            connection.close()
            self.connection = nil
            throw error
        }
    }

    func close() {
        connection?.close()
        connection = nil
        isInitialized = false
    }

    func schemaVersion() throws -> Int32 {
        try currentSchemaVersion(on: try ensureConnection())
    }

    func execute(_ sql: String) throws {
        try ensureConnection().execute(sql)
    }

    func run(_ sql: String, bindings: [SQLiteValue] = []) throws {
        try ensureConnection().run(sql, bindings: bindings)
    }

    func query(_ sql: String, bindings: [SQLiteValue] = []) throws -> [SQLiteRow] {
        try ensureConnection().query(sql, bindings: bindings)
    }

    /// Runs `body` inside a transaction and rolls back if it throws.
    ///
    /// The closure receives the underlying connection so multi-statement
    /// operations stay inside a single transaction. Returning a value lets a
    /// caller report a conditional outcome (for example, whether a one-time
    /// code was still unused) without a second round trip.
    @discardableResult
    func transaction<T>(_ body: (SQLiteConnection) throws -> T) throws -> T {
        let connection = try ensureConnection()

        try connection.execute("BEGIN IMMEDIATE TRANSACTION;")

        do {
            let result = try body(connection)
            try connection.execute("COMMIT;")
            return result
        } catch {
            try? connection.execute("ROLLBACK;")
            throw error
        }
    }

    // MARK: - Private

    private func ensureConnection() throws -> SQLiteConnection {
        guard let connection else { throw DatabaseError.notOpen }
        return connection
    }

    private func createParentDirectoryIfNeeded() throws {
        let directory = databaseURL.deletingLastPathComponent()

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw DatabaseError.openFailed(
                path: databaseURL.path,
                reason: error.localizedDescription,
                code: 0
            )
        }
    }

    private func configure(_ connection: SQLiteConnection) throws {
        try connection.execute("PRAGMA journal_mode = WAL;")
        try connection.execute("PRAGMA synchronous = NORMAL;")
        try connection.execute("PRAGMA foreign_keys = ON;")
        try connection.execute("PRAGMA busy_timeout = 5000;")
    }

    private func createMigrationTable(on connection: SQLiteConnection) throws {
        try connection.execute(
            """
            CREATE TABLE IF NOT EXISTS schema_migrations (
                version INTEGER PRIMARY KEY NOT NULL,
                name TEXT NOT NULL,
                applied_at TEXT NOT NULL
            );
            """
        )
    }

    private func runMigrations(on connection: SQLiteConnection) throws {
        let ordered = migrations.sorted { $0.version < $1.version }

        var seen = Set<Int32>()
        for migration in ordered {
            guard seen.insert(migration.version).inserted else {
                throw DatabaseError.duplicateMigration(version: migration.version)
            }
        }

        let currentVersion = try currentSchemaVersion(on: connection)

        for migration in ordered where migration.version > currentVersion {
            guard migration.version > 0 else {
                throw DatabaseError.migrationFailed(version: migration.version, reason: "Version must be positive.")
            }

            do {
                try connection.execute("BEGIN IMMEDIATE TRANSACTION;")

                for statement in migration.statements {
                    try connection.execute(statement)
                }

                try connection.run(
                    "INSERT INTO schema_migrations (version, name, applied_at) VALUES (?, ?, ?);",
                    bindings: [
                        .integer(Int64(migration.version)),
                        .text(migration.name),
                        .text(Self.timestamp())
                    ]
                )

                try connection.execute("PRAGMA user_version = \(migration.version);")
                try connection.execute("COMMIT;")

                logger.info("Applied database migration \(migration.version): \(migration.name).")
            } catch {
                try? connection.execute("ROLLBACK;")

                if let databaseError = error as? DatabaseError {
                    throw DatabaseError.migrationFailed(
                        version: migration.version,
                        reason: databaseError.localizedDescription
                    )
                }
                throw DatabaseError.migrationFailed(
                    version: migration.version,
                    reason: error.localizedDescription
                )
            }
        }
    }

    private func currentSchemaVersion(on connection: SQLiteConnection) throws -> Int32 {
        let rows = try connection.query("PRAGMA user_version;")

        guard case .integer(let version)? = rows.first?["user_version"] else {
            return 0
        }

        return Int32(clamping: version)
    }

    private static func timestamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: Date())
    }
}
