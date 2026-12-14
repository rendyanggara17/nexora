@testable import Nexora
import XCTest

final class DatabaseManagerTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = try TestSupport.makeTemporaryDirectory()
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        try super.tearDownWithError()
    }

    private var databaseURL: URL {
        directory.appendingPathComponent("nexora.sqlite")
    }

    private func makeDatabase(migrations: [Migration]) -> DatabaseManager {
        DatabaseManager(databaseURL: databaseURL, migrations: migrations, logger: TestLogger())
    }

    private var itemsMigration: Migration {
        Migration(
            version: 1,
            name: "create_items",
            statements: [
                """
                CREATE TABLE items (
                    id INTEGER PRIMARY KEY,
                    name TEXT NOT NULL
                );
                """
            ]
        )
    }

    func testInitializeCreatesDatabaseAndAppliesMigrations() async throws {
        let database = makeDatabase(migrations: [itemsMigration])

        try await database.initialize()

        XCTAssertTrue(FileManager.default.fileExists(atPath: databaseURL.path))
        let version = try await database.schemaVersion()
        XCTAssertEqual(version, 1)

        await database.close()
    }

    func testUpgradeFromPhaseFourSchemaAddsLaterTables() async throws {
        let phaseFour = DatabaseMigrations.all.filter { $0.version <= 3 }
        let first = makeDatabase(migrations: phaseFour)
        try await first.initialize()

        let oldVersion = try await first.schemaVersion()
        XCTAssertEqual(oldVersion, 3)
        await first.close()

        let upgraded = makeDatabase(migrations: DatabaseMigrations.all)
        try await upgraded.initialize()

        let newVersion = try await upgraded.schemaVersion()
        XCTAssertEqual(newVersion, 6)

        let rows = try await upgraded.query(
            "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name;"
        )
        let tableNames = rows.compactMap { row -> String? in
            if case .text(let name)? = row["name"] { return name }
            return nil
        }

        XCTAssertTrue(tableNames.contains("devices"))
        XCTAssertTrue(tableNames.contains("device_credentials"))
        XCTAssertTrue(tableNames.contains("device_pairing_codes"))
        XCTAssertTrue(tableNames.contains("iot_nodes"))
        XCTAssertTrue(tableNames.contains("iot_endpoints"))
        XCTAssertTrue(tableNames.contains("iot_endpoint_state"))
        XCTAssertTrue(tableNames.contains("iot_events"))
        XCTAssertTrue(tableNames.contains("iot_commands"))
        XCTAssertTrue(tableNames.contains("iot_rooms"))
        XCTAssertTrue(tableNames.contains("iot_scenes"))
        XCTAssertTrue(tableNames.contains("iot_scene_actions"))
        XCTAssertTrue(tableNames.contains("iot_schedules"))

        await upgraded.close()
    }

    func testMigrationsAreOnlyAppliedOnce() async throws {
        let first = makeDatabase(migrations: [itemsMigration])
        try await first.initialize()
        await first.close()

        let second = makeDatabase(migrations: [itemsMigration])
        try await second.initialize()

        let version = try await second.schemaVersion()
        XCTAssertEqual(version, 1)

        let rows = try await second.query("SELECT COUNT(*) AS count FROM schema_migrations;")
        guard case .integer(let count)? = rows.first?["count"] else {
            return XCTFail("Expected an integer migration count.")
        }
        XCTAssertEqual(count, 1)

        await second.close()
    }

    func testInsertAndQueryRoundTrip() async throws {
        let migration = Migration(
            version: 1,
            name: "create_records",
            statements: [
                """
                CREATE TABLE records (
                    id INTEGER PRIMARY KEY,
                    name TEXT NOT NULL,
                    score REAL NOT NULL,
                    payload BLOB
                );
                """
            ]
        )

        let database = makeDatabase(migrations: [migration])
        try await database.initialize()

        let payload = Data([0x01, 0x02, 0x03])
        try await database.run(
            "INSERT INTO records (name, score, payload) VALUES (?, ?, ?);",
            bindings: [.text("alpha"), .real(1.5), .blob(payload)]
        )

        let rows = try await database.query("SELECT name, score, payload FROM records;")
        XCTAssertEqual(rows.count, 1)

        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row["name"], .text("alpha"))
        XCTAssertEqual(row["score"], .real(1.5))
        XCTAssertEqual(row["payload"], .blob(payload))

        await database.close()
    }

    func testTransactionRollsBackWhenBodyThrows() async throws {
        let database = makeDatabase(migrations: [itemsMigration])
        try await database.initialize()

        do {
            try await database.transaction { connection in
                try connection.run("INSERT INTO items (name) VALUES ('rolled-back');")
                throw SampleError(message: "Intentional failure")
            }
            XCTFail("Expected the transaction to throw.")
        } catch is SampleError {
            // Expected.
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        let rows = try await database.query("SELECT COUNT(*) AS count FROM items;")
        guard case .integer(let count)? = rows.first?["count"] else {
            return XCTFail("Expected an integer row count.")
        }
        XCTAssertEqual(count, 0)

        await database.close()
    }

    func testDuplicateMigrationVersionsAreRejected() async throws {
        let duplicate = Migration(version: 1, name: "duplicate", statements: [])
        let database = makeDatabase(migrations: [itemsMigration, duplicate])

        do {
            try await database.initialize()
            XCTFail("Expected duplicate migration versions to be rejected.")
        } catch let error as DatabaseError {
            guard case .duplicateMigration(let version) = error else {
                return XCTFail("Unexpected database error: \(error)")
            }
            XCTAssertEqual(version, 1)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testInvalidMigrationStatementFails() async throws {
        let invalid = Migration(version: 1, name: "invalid", statements: ["THIS IS NOT SQL;"])
        let database = makeDatabase(migrations: [invalid])

        do {
            try await database.initialize()
            XCTFail("Expected invalid migration SQL to fail.")
        } catch let error as DatabaseError {
            guard case .migrationFailed(let version, _) = error else {
                return XCTFail("Unexpected database error: \(error)")
            }
            XCTAssertEqual(version, 1)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testOperationsFailBeforeInitialization() async throws {
        let database = makeDatabase(migrations: [])

        do {
            try await database.execute("SELECT 1;")
            XCTFail("Expected the database to be closed.")
        } catch let error as DatabaseError {
            guard case .notOpen = error else {
                return XCTFail("Unexpected database error: \(error)")
            }
        }
    }
}
