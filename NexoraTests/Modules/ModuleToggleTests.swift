@testable import Nexora
import XCTest

@MainActor
final class ModuleToggleTests: XCTestCase {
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

    func testDisabledModulesAreNeverRegistered() async {
        let configuration = ConfigurationManager(store: InMemoryConfigurationStore())
        configuration.disabledModuleIdentifiers = [ModuleIdentifier.stock.rawValue]

        let environment = AppEnvironment(
            configuration: configuration,
            databaseURL: directory.appendingPathComponent("nexora.sqlite"),
            modules: [
                StubModule(identifier: .stock),
                StubModule(identifier: .display)
            ]
        )

        XCTAssertEqual(environment.enabledModuleIdentifiers, [.display])
        XCTAssertTrue(environment.isSectionEnabled(.display))
        XCTAssertFalse(environment.isSectionEnabled(.stock))
        XCTAssertTrue(environment.isSectionEnabled(.overview))
        XCTAssertTrue(environment.isSectionEnabled(.settings))

        await environment.start()

        XCTAssertEqual(environment.moduleRegistry.entries.map(\.id), [.display])
        XCTAssertNil(environment.stockService)
        XCTAssertEqual(environment.moduleRegistry.status(for: .display), .initialized)

        await environment.shutdown()
    }

    func testEnabledModulesKeepTheirServicesAvailable() async {
        let environment = AppEnvironment(
            configuration: ConfigurationManager(store: InMemoryConfigurationStore()),
            databaseURL: directory.appendingPathComponent("nexora.sqlite"),
            modules: [
                StockModule(
                    store: StockWatchlistStore(
                        fileURL: directory.appendingPathComponent("stock-watchlists.json")
                    )
                )
            ]
        )

        await environment.start()

        XCTAssertEqual(environment.moduleRegistry.entries.count, 1)
        XCTAssertTrue(environment.isSectionEnabled(.stock))
        XCTAssertNotNil(environment.stockService)
        XCTAssertEqual(environment.stockService?.portfolios.count, 12)

        await environment.shutdown()
    }

    func testConfigurationStoresDisabledIdentifierSet() {
        let store = InMemoryConfigurationStore()
        let configuration = ConfigurationManager(store: store)

        XCTAssertTrue(configuration.isModuleEnabled(.stock))
        XCTAssertTrue(configuration.disabledModuleIdentifiers.isEmpty)

        configuration.disabledModuleIdentifiers = [ModuleIdentifier.stock.rawValue, ModuleIdentifier.display.rawValue]

        XCTAssertFalse(configuration.isModuleEnabled(.stock))
        XCTAssertFalse(configuration.isModuleEnabled(.display))
        XCTAssertTrue(configuration.isModuleEnabled(.notes))
        XCTAssertEqual(
            store.object(forKey: ConfigurationManager.Key.modulesDisabled.rawValue) as? [String],
            ["display", "stock"]
        )

        configuration.disabledModuleIdentifiers = []

        XCTAssertTrue(configuration.disabledModuleIdentifiers.isEmpty)
    }

    func testCatalogExposesStockAndKeepsOverviewOn() {
        let descriptors = ModuleCatalog.descriptors

        XCTAssertTrue(descriptors.contains { $0.identifier == .stock && $0.canBeDisabled })
        XCTAssertTrue(descriptors.contains { $0.identifier == .display && $0.canBeDisabled })
        XCTAssertEqual(
            descriptors.first { $0.identifier == .dashboard }?.canBeDisabled,
            false
        )
        XCTAssertTrue(descriptors.allSatisfy { !$0.title.isEmpty && !$0.systemImage.isEmpty })
    }

    func testSectionsMapToTheirModule() {
        XCTAssertEqual(AppSection.clip.moduleIdentifier, .clipboard)
        XCTAssertEqual(AppSection.files.moduleIdentifier, .files)
        XCTAssertEqual(AppSection.notes.moduleIdentifier, .notes)
        XCTAssertEqual(AppSection.devices.moduleIdentifier, .devices)
        XCTAssertEqual(AppSection.home.moduleIdentifier, .home)
        XCTAssertEqual(AppSection.ai.moduleIdentifier, .ai)
        XCTAssertEqual(AppSection.display.moduleIdentifier, .display)
        XCTAssertEqual(AppSection.stock.moduleIdentifier, .stock)
        XCTAssertNil(AppSection.overview.moduleIdentifier)
        XCTAssertNil(AppSection.settings.moduleIdentifier)
    }
}
