@testable import Nexora
import XCTest

@MainActor
final class ModuleRegistryTests: XCTestCase {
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

    private func makeContext() -> ModuleContext {
        let logger = TestLogger()
        let database = DatabaseManager(
            databaseURL: directory.appendingPathComponent("test.sqlite"),
            migrations: [],
            logger: logger
        )
        return ModuleContext(
            logger: logger,
            database: database,
            configuration: ConfigurationManager(store: InMemoryConfigurationStore())
        )
    }

    func testRegisterPreservesOrderAndRejectsDuplicates() throws {
        let registry = ModuleRegistry()

        try registry.register(StubModule(identifier: "first"))
        try registry.register(StubModule(identifier: "second"))

        XCTAssertEqual(registry.entries.map(\.id), ["first", "second"])
        XCTAssertEqual(registry.entries.map(\.status), [.registered, .registered])

        XCTAssertThrowsError(try registry.register(StubModule(identifier: "first"))) { error in
            guard let nexoraError = error as? NexoraError,
                  case .moduleAlreadyRegistered(let identifier) = nexoraError else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(identifier, "first")
        }
    }

    func testInitializeAllMarksModulesAsInitialized() async throws {
        let registry = ModuleRegistry()
        try registry.register(StubModule(identifier: "one"))
        try registry.register(StubModule(identifier: "two"))

        await registry.initializeAll(context: makeContext())

        XCTAssertEqual(registry.entries.map(\.status), [.initialized, .initialized])
        XCTAssertEqual(registry.status(for: "one"), .initialized)
    }

    func testFailedModuleIsReportedWithoutStoppingOthers() async throws {
        let registry = ModuleRegistry()
        try registry.register(StubModule(identifier: "failing", error: SampleError(message: "boom")))
        try registry.register(StubModule(identifier: "healthy"))

        await registry.initializeAll(context: makeContext())

        guard case .failed(let message)? = registry.status(for: "failing") else {
            return XCTFail("Expected the failing module to report a failure.")
        }
        XCTAssertEqual(message, "boom")
        XCTAssertEqual(registry.status(for: "healthy"), .initialized)
    }

    func testUnknownModuleHasNoStatus() {
        let registry = ModuleRegistry()
        XCTAssertNil(registry.status(for: "missing"))
    }
}
