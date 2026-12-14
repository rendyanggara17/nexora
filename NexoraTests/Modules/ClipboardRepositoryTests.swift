@testable import Nexora
import XCTest

final class ClipboardRepositoryTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var repository: ClipboardRepository!

    override func setUp() async throws {
        try await super.setUp()

        directory = try TestSupport.makeTemporaryDirectory()
        database = DatabaseManager(
            databaseURL: directory.appendingPathComponent("test.sqlite"),
            migrations: DatabaseMigrations.all,
            logger: TestLogger()
        )
        try await database.initialize()
        repository = ClipboardRepository(database: database)
    }

    override func tearDown() async throws {
        await database.close()

        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }

        try await super.tearDown()
    }

    func testInsertAndFetchPreservesContent() async throws {
        let rtf = "{\\rtf1\\ansi Sample}".data(using: .utf8)
        let item = ClipboardItem(
            kind: .richText,
            text: "Sample",
            richTextRTF: rtf,
            byteSize: 6,
            sourceAppName: "Tests",
            sourceAppBundleID: "com.nexora.tests"
        )

        try await repository.insert(item)

        let items = try await repository.items()
        XCTAssertEqual(items.count, 1)

        let stored = try XCTUnwrap(items.first)
        XCTAssertEqual(stored.id, item.id)
        XCTAssertEqual(stored.kind, .richText)
        XCTAssertEqual(stored.text, "Sample")
        XCTAssertNil(stored.richTextRTF, "The list projection must not load RTF blobs")
        let loadedRTF = try await repository.richText(id: item.id)
        XCTAssertEqual(loadedRTF, rtf)
        XCTAssertEqual(stored.sourceAppName, "Tests")
        XCTAssertEqual(stored.sourceAppBundleID, "com.nexora.tests")
        XCTAssertEqual(stored.byteSize, 6)
    }

    func testPinnedItemsSortFirstAndToggle() async throws {
        let base = Date(timeIntervalSince1970: 1_000)
        let older = ClipboardItem(kind: .text, text: "older", createdAt: base)
        let newer = ClipboardItem(kind: .text, text: "newer", createdAt: base.addingTimeInterval(60))

        try await repository.insert(older)
        try await repository.insert(newer)

        var items = try await repository.items()
        XCTAssertEqual(items.compactMap(\.text), ["newer", "older"])

        try await repository.setPinned(true, id: older.id)
        items = try await repository.items()
        XCTAssertEqual(items.compactMap(\.text), ["older", "newer"])
        XCTAssertEqual(items.first?.isPinned, true)
    }

    func testSearchMatchesTextAndSourceApplication() async throws {
        try await repository.insert(ClipboardItem(kind: .text, text: "alpha record"))
        try await repository.insert(ClipboardItem(kind: .text, text: "beta record"))
        try await repository.insert(
            ClipboardItem(kind: .text, text: "gamma", sourceAppName: "AlphaApp")
        )

        let alphaMatches = try await repository.items(search: "alpha")
        XCTAssertEqual(alphaMatches.compactMap(\.text).sorted(), ["alpha record", "gamma"])

        let noMatches = try await repository.items(search: "delta")
        XCTAssertTrue(noMatches.isEmpty)
    }

    func testDeleteReturnsRemovedItem() async throws {
        let item = ClipboardItem(kind: .text, text: "to-delete", attachmentFileName: "a.png")
        try await repository.insert(item)

        let removed = try await repository.delete(id: item.id)
        XCTAssertEqual(removed?.id, item.id)
        XCTAssertEqual(removed?.attachmentFileName, "a.png")

        let count = try await repository.count()
        XCTAssertEqual(count, 0)
    }

    func testDeleteAllReturnsEverything() async throws {
        try await repository.insert(
            ClipboardItem(kind: .text, text: "one", attachmentFileName: "one.png")
        )
        try await repository.insert(ClipboardItem(kind: .text, text: "two"))

        let removed = try await repository.deleteAll()

        XCTAssertEqual(removed.count, 2)
        XCTAssertEqual(removed.compactMap(\.attachmentFileName), ["one.png"])
        let count = try await repository.count()
        XCTAssertEqual(count, 0)
    }

    func testExpiredCleanupKeepsPinnedAndRecentItems() async throws {
        let now = Date()
        let old = now.addingTimeInterval(-48 * 3600)

        let expired = ClipboardItem(kind: .text, text: "expired", createdAt: old)
        let pinned = ClipboardItem(kind: .text, text: "pinned", createdAt: old, isPinned: true)
        let recent = ClipboardItem(kind: .text, text: "recent", createdAt: now)

        try await repository.insert(expired)
        try await repository.insert(pinned)
        try await repository.insert(recent)

        let cutoff = now.addingTimeInterval(-24 * 3600)
        let removed = try await repository.deleteExpired(before: cutoff)

        XCTAssertEqual(removed.map(\.id), [expired.id])

        let remaining = try await repository.items()
        XCTAssertEqual(remaining.compactMap(\.text).sorted(), ["pinned", "recent"])
    }

    func testFilesAndColorRoundTrip() async throws {
        let files = ClipboardItem(
            kind: .files,
            text: "a.txt\nb.txt",
            filePaths: ["/tmp/a.txt", "/tmp/b.txt"]
        )
        let color = ClipboardItem(kind: .color, text: "#FF0000", colorHex: "#FF0000")

        try await repository.insert(files)
        try await repository.insert(color)

        let items = try await repository.items()
        let storedFiles = try XCTUnwrap(items.first(where: { $0.id == files.id }))
        let storedColor = try XCTUnwrap(items.first(where: { $0.id == color.id }))

        XCTAssertEqual(storedFiles.filePaths, ["/tmp/a.txt", "/tmp/b.txt"])
        XCTAssertEqual(storedColor.colorHex, "#FF0000")
    }
}
