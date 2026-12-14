@testable import Nexora
import XCTest

@MainActor
final class FilesServiceTests: XCTestCase {
    private var directory: URL!
    private var root: URL!
    private var database: DatabaseManager!
    private var configuration: ConfigurationManager!
    private var accessProvider: FakeFilesRootAccessProvider!
    private var service: FilesService!

    override func setUp() async throws {
        try await super.setUp()

        directory = try TestSupport.makeTemporaryDirectory()
        root = directory.appendingPathComponent("Drive", isDirectory: true)
        try makeFolderTree()

        database = DatabaseManager(
            databaseURL: directory.appendingPathComponent("test.sqlite"),
            migrations: DatabaseMigrations.all,
            logger: TestLogger()
        )
        try await database.initialize()

        configuration = ConfigurationManager(store: InMemoryConfigurationStore())
        accessProvider = FakeFilesRootAccessProvider()
        service = makeService()
    }

    override func tearDown() async throws {
        await service.shutdown()
        await database.close()

        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }

        try await super.tearDown()
    }

    func testSetRootIndexesAndStoresBookmark() async throws {
        await service.start()
        XCTAssertFalse(service.hasRoot)

        await service.setRoot(root)

        XCTAssertTrue(service.hasRoot)
        XCTAssertTrue(accessProvider.didStartAccessing)
        XCTAssertEqual(service.stats.files, 5)
        XCTAssertEqual(service.stats.folders, 8)
        XCTAssertEqual(service.stats.total, 13)
        XCTAssertNotNil(configuration.filesRootBookmarkData)
        XCTAssertNotNil(service.indexState.lastIndexedAt)
        XCTAssertFalse(service.isIndexing)
    }

    func testSearchAndSectionNavigation() async throws {
        await service.setRoot(root)

        await service.updateSearch("report")
        XCTAssertEqual(service.files.map(\.name), ["report.txt"])

        await service.updateSearch("")
        service.select(.personal)
        await service.reload()

        XCTAssertFalse(service.files.isEmpty)
        XCTAssertTrue(service.files.allSatisfy { $0.section == .personal })

        service.select(.devices)
        await service.reload()
        XCTAssertTrue(service.files.contains(where: { $0.name == "note.txt" }))
        XCTAssertTrue(service.files.allSatisfy { $0.section == .devices })
    }

    func testSizeFilterPersistsAndKeepsFolders() async throws {
        await service.setRoot(root)

        await service.updateSizeFilter(.atLeast1KB)

        XCTAssertEqual(service.sizeFilter, .atLeast1KB)
        XCTAssertEqual(configuration.filesMinimumSizeBytes, FileSizeFilter.atLeast1KB.rawValue)
        XCTAssertFalse(service.files.isEmpty)
        XCTAssertTrue(
            service.files.allSatisfy { $0.isDirectory },
            "Tiny test files are hidden while folders stay visible"
        )

        let restored = makeService()
        await restored.start()
        XCTAssertEqual(restored.sizeFilter, .atLeast1KB)
        await restored.shutdown()

        await service.updateSizeFilter(.all)
        XCTAssertEqual(service.stats.files, 5)
    }

    func testFavoriteSurvivesReindexAndFavoritesSection() async throws {
        await service.setRoot(root)

        let report = try XCTUnwrap(service.files.first(where: { $0.name == "report.txt" }))
        await service.toggleFavorite(report)
        XCTAssertTrue(service.files.first(where: { $0.id == report.id })?.isFavorite == true)

        await service.refreshIndexAndWait()

        service.select(.favorites)
        await service.reload()

        XCTAssertEqual(service.files.map(\.name), ["report.txt"])
    }

    func testRestoreRootAfterRelaunch() async throws {
        await service.setRoot(root)
        let indexedCount = service.stats.total

        let restored = makeService()
        await restored.start()

        XCTAssertTrue(restored.hasRoot)
        XCTAssertEqual(restored.stats.total, indexedCount)
        XCTAssertEqual(restored.rootDisplayPath, service.rootDisplayPath)

        await restored.shutdown()
    }

    func testClearIndexKeepsRoot() async throws {
        await service.setRoot(root)

        await service.clearIndex()

        XCTAssertTrue(service.hasRoot)
        XCTAssertTrue(service.files.isEmpty)
        XCTAssertEqual(service.stats, .empty)
        XCTAssertNotNil(configuration.filesRootBookmarkData)
    }

    func testDisconnectRemovesRootAndIndex() async throws {
        await service.setRoot(root)

        await service.disconnectRoot()

        XCTAssertFalse(service.hasRoot)
        XCTAssertTrue(service.files.isEmpty)
        XCTAssertEqual(service.stats, .empty)
        XCTAssertNil(configuration.filesRootBookmarkData)
        XCTAssertNil(configuration.filesRootDisplayPath)
        XCTAssertTrue(accessProvider.didStopAccessing)
    }

    // MARK: - Helpers

    private func makeService() -> FilesService {
        FilesService(
            logger: TestLogger(),
            database: database,
            configuration: configuration,
            indexer: FileIndexer(batchSize: 2),
            accessProvider: accessProvider
        )
    }

    private func makeFolderTree() throws {
        let fileManager = FileManager.default

        let folders = [
            "Shared/Documents",
            "Shared/Images",
            "Personal/Work",
            "Personal/Archive",
            "Devices/iPhone"
        ]

        for folder in folders {
            try fileManager.createDirectory(
                at: root.appendingPathComponent(folder, isDirectory: true),
                withIntermediateDirectories: true
            )
        }

        try Data("report".utf8).write(to: root.appendingPathComponent("Shared/Documents/report.txt"))
        try Data([0xFF, 0xD8, 0xFF]).write(to: root.appendingPathComponent("Shared/Images/photo.jpg"))
        try Data("plan".utf8).write(to: root.appendingPathComponent("Personal/Work/plan.txt"))
        try Data("old".utf8).write(to: root.appendingPathComponent("Personal/Archive/old.txt"))
        try Data("note".utf8).write(to: root.appendingPathComponent("Devices/iPhone/note.txt"))
    }
}
