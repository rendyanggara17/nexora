@testable import Nexora
import XCTest

final class FileIndexRepositoryTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var repository: FileIndexRepository!

    override func setUp() async throws {
        try await super.setUp()

        directory = try TestSupport.makeTemporaryDirectory()
        database = DatabaseManager(
            databaseURL: directory.appendingPathComponent("test.sqlite"),
            migrations: DatabaseMigrations.all,
            logger: TestLogger()
        )
        try await database.initialize()
        repository = FileIndexRepository(database: database)
    }

    override func tearDown() async throws {
        await database.close()

        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }

        try await super.tearDown()
    }

    func testUpsertQueryAndFavoritePreservation() async throws {
        let indexedAt = Date(timeIntervalSince1970: 2_000)

        let first = makeFile("Shared/Documents/report.pdf", modifiedAt: indexedAt)
        let second = makeFile("Personal/Work/plan.md", modifiedAt: indexedAt)

        let firstToken = try await repository.beginIndex()
        try await repository.upsert([first, second], scanToken: firstToken)
        try await repository.finishIndex(
            rootPath: "/Drive/PEB",
            token: firstToken,
            fileCount: 2,
            indexedAt: indexedAt
        )

        try await repository.setFavorite(true, relativePath: first.relativePath)

        let updated = makeFile(
            "Shared/Documents/report.pdf",
            modifiedAt: Date(timeIntervalSince1970: 5_000),
            byteSize: 42
        )
        let third = makeFile("Devices/iPhone/photo.jpg", modifiedAt: indexedAt)

        let secondToken = try await repository.beginIndex()
        try await repository.upsert([updated, third], scanToken: secondToken)
        try await repository.finishIndex(
            rootPath: "/Drive/PEB",
            token: secondToken,
            fileCount: 2,
            indexedAt: indexedAt
        )

        let files = try await repository.files(query: query())
        XCTAssertEqual(files.map(\.name).sorted(), ["photo.jpg", "report.pdf"])

        let report = try XCTUnwrap(files.first(where: { $0.name == "report.pdf" }))
        XCTAssertTrue(report.isFavorite, "A re-index must not erase favorites.")
        XCTAssertEqual(report.byteSize, 42)
        XCTAssertEqual(report.modifiedAt, Date(timeIntervalSince1970: 5_000))

        let state = try await repository.state()
        XCTAssertEqual(state.rootPath, "/Drive/PEB")
        XCTAssertEqual(state.fileCount, 2)
        XCTAssertEqual(state.lastIndexedAt, indexedAt)
    }

    func testSearchMatchesNameAndRelativePath() async throws {
        try await insert([
            makeFile("Shared/Documents/report.pdf"),
            makeFile("Personal/Work/plan.md"),
            makeFile("Devices/iPhone/photo.jpg")
        ])

        let nameMatch = try await repository.files(query: query(search: "report"))
        XCTAssertEqual(nameMatch.map(\.name), ["report.pdf"])

        let pathMatch = try await repository.files(query: query(search: "Personal/Work"))
        XCTAssertEqual(pathMatch.map(\.name), ["plan.md"])

        let noMatch = try await repository.files(query: query(search: "does-not-exist"))
        XCTAssertTrue(noMatch.isEmpty)
    }

    func testSearchEscapesLikeWildcards() async throws {
        try await insert([
            makeFile("Shared/Documents/100%_done.txt"),
            makeFile("Shared/Documents/ordinary.txt")
        ])

        let matches = try await repository.files(query: query(search: "100%_"))
        XCTAssertEqual(matches.map(\.name), ["100%_done.txt"])
    }

    func testSectionAndFavoriteFilters() async throws {
        try await insert([
            makeFile("Shared/Documents/a.txt"),
            makeFile("Personal/Work/b.txt"),
            makeFile("Devices/iPhone/c.jpg")
        ])

        let shared = try await repository.files(query: query(section: .shared))
        XCTAssertEqual(shared.map(\.name), ["a.txt"])

        try await repository.setFavorite(true, relativePath: "Personal/Work/b.txt")
        let favorites = try await repository.files(query: query(favoritesOnly: true))
        XCTAssertEqual(favorites.map(\.name), ["b.txt"])
    }

    func testStatsCountFilesFoldersCloudAndFavorites() async throws {
        let folder = makeFile("Shared/Documents", kind: .folder, isDirectory: true)
        let local = makeFile("Shared/Documents/a.txt", availability: .local)
        let cloud = makeFile("Shared/Images/b.jpg", availability: .cloud)

        try await insert([folder, local, cloud])
        try await repository.setFavorite(true, relativePath: local.relativePath)

        let stats = try await repository.stats()
        XCTAssertEqual(stats.total, 3)
        XCTAssertEqual(stats.files, 2)
        XCTAssertEqual(stats.folders, 1)
        XCTAssertEqual(stats.cloudOnly, 1)
        XCTAssertEqual(stats.favorites, 1)
    }

    func testAbortRemovesOnlyPartialRows() async throws {
        try await insert([makeFile("Shared/kept.txt")])

        let token = try await repository.beginIndex()
        try await repository.upsert([makeFile("Shared/partial.txt")], scanToken: token)
        try await repository.abortIndex(token: token)

        let files = try await repository.files(query: query())
        XCTAssertEqual(files.map(\.name), ["kept.txt"])
    }

    func testClearRemovesRowsAndResetsState() async throws {
        try await insert([makeFile("Shared/a.txt")])

        try await repository.clear()

        let files = try await repository.files(query: query())
        let stats = try await repository.stats()
        let state = try await repository.state()

        XCTAssertTrue(files.isEmpty)
        XCTAssertEqual(stats, .empty)
        XCTAssertNil(state.rootPath)
        XCTAssertNil(state.lastIndexedAt)
        XCTAssertEqual(state.fileCount, 0)
    }

    func testLimitIsApplied() async throws {
        try await insert((1...5).map { makeFile("Shared/file-\($0).txt") })

        let limited = try await repository.files(query: query(limit: 2))
        XCTAssertEqual(limited.count, 2)
    }

    func testMinimumSizeFilterHidesSmallFilesButKeepsFolders() async throws {
        let folder = makeFile("Shared/Documents", kind: .folder, isDirectory: true)
        let tiny = makeFile("Shared/Documents/tiny.tmp", byteSize: 512)
        let small = makeFile("Shared/Documents/small.txt", byteSize: 2_048)
        let medium = makeFile("Shared/Documents/report.pdf", byteSize: 8_192)

        try await insert([folder, tiny, small, medium])

        let filtered = try await repository.files(query: query(minimumBytes: 4_096))
        XCTAssertEqual(filtered.map(\.name).sorted(), ["Documents", "report.pdf"])

        let unfiltered = try await repository.files(query: query())
        XCTAssertEqual(unfiltered.count, 4)
    }

    // MARK: - Helpers

    private func insert(_ files: [IndexedFile]) async throws {
        let token = try await repository.beginIndex()
        try await repository.upsert(files, scanToken: token)
        try await repository.finishIndex(
            rootPath: "/Drive/PEB",
            token: token,
            fileCount: files.count,
            indexedAt: Date(timeIntervalSince1970: 2_000)
        )
    }

    private func query(
        section: FileSection? = nil,
        favoritesOnly: Bool = false,
        search: String = "",
        sort: FileSort = .name,
        limit: Int = 100,
        minimumBytes: Int64? = nil
    ) -> FileQuery {
        FileQuery(
            section: section,
            favoritesOnly: favoritesOnly,
            search: search,
            sort: sort,
            limit: limit,
            minimumBytes: minimumBytes
        )
    }

    private func makeFile(
        _ path: String,
        kind: FileKind = .document,
        isDirectory: Bool = false,
        availability: FileAvailability = .local,
        modifiedAt: Date = Date(timeIntervalSince1970: 1_000),
        byteSize: Int64 = 10
    ) -> IndexedFile {
        IndexedFile(
            relativePath: path,
            name: (path as NSString).lastPathComponent,
            kind: kind,
            mimeType: isDirectory ? nil : "text/plain",
            byteSize: byteSize,
            modifiedAt: modifiedAt,
            isDirectory: isDirectory,
            availability: availability,
            offlinePolicy: OfflinePolicyResolver.policy(for: path),
            section: FileSection.resolve(relativePath: path),
            indexedAt: Date(timeIntervalSince1970: 2_000),
            isFavorite: false
        )
    }
}
