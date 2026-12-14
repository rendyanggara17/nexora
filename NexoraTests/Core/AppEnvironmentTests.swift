@testable import Nexora
import XCTest

@MainActor
final class AppEnvironmentTests: XCTestCase {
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

    private func makeEnvironment(
        modules: [any NexoraModule] = [],
        databaseURL: URL? = nil
    ) -> AppEnvironment {
        AppEnvironment(
            configuration: ConfigurationManager(store: InMemoryConfigurationStore()),
            databaseURL: databaseURL ?? directory.appendingPathComponent("nexora.sqlite"),
            modules: modules
        )
    }

    func testStartInitializesCoreAndModules() async {
        let environment = makeEnvironment(modules: [StubModule(identifier: "stub")])

        await environment.start()

        XCTAssertEqual(environment.state, .ready)
        XCTAssertTrue(environment.isReady)
        XCTAssertEqual(environment.databaseInfo?.schemaVersion, 6)
        XCTAssertEqual(environment.moduleRegistry.entries.count, 1)
        XCTAssertEqual(environment.moduleRegistry.status(for: "stub"), .initialized)

        await environment.shutdown()
    }

    func testStartIsIdempotent() async {
        let environment = makeEnvironment(modules: [StubModule(identifier: "stub")])

        await environment.start()
        await environment.start()

        XCTAssertEqual(environment.state, .ready)
        XCTAssertEqual(environment.moduleRegistry.entries.count, 1)

        await environment.shutdown()
    }

    func testDatabaseFailureSurfacesAsFailedState() async {
        let environment = makeEnvironment(
            databaseURL: URL(fileURLWithPath: "/dev/null/nexora.sqlite")
        )

        await environment.start()

        guard case .failed = environment.state else {
            return XCTFail("Expected the environment to report a failure, got \(environment.state).")
        }
        XCTAssertFalse(environment.isReady)
    }

    func testShutdownClosesDatabase() async {
        let environment = makeEnvironment()
        await environment.start()
        await environment.shutdown()

        do {
            _ = try await environment.database.query("SELECT 1;")
            XCTFail("Expected the database to be closed after shutdown.")
        } catch let error as DatabaseError {
            guard case .notOpen = error else {
                return XCTFail("Unexpected database error: \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
