@testable import Nexora
import XCTest

final class NotesRepositoryTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var repository: NotesRepository!

    override func setUp() async throws {
        try await super.setUp()

        directory = try TestSupport.makeTemporaryDirectory()
        database = DatabaseManager(
            databaseURL: directory.appendingPathComponent("test.sqlite"),
            migrations: DatabaseMigrations.all,
            logger: TestLogger()
        )
        try await database.initialize()
        repository = NotesRepository(database: database)
    }

    override func tearDown() async throws {
        await database.close()

        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }

        try await super.tearDown()
    }

    func testUpsertAndFetchRoundTrip() async throws {
        let note = makeNote()

        try await repository.upsert([note])

        let loaded = try await repository.notes(query: NoteQuery())
        XCTAssertEqual(loaded.count, 1)

        let stored = try XCTUnwrap(loaded.first)
        XCTAssertEqual(stored.id, note.id)
        XCTAssertEqual(stored.sourceNoteID, note.sourceNoteID)
        XCTAssertEqual(stored.title, "Plan")
        XCTAssertEqual(stored.plainText, "Body text")
        XCTAssertEqual(stored.folderID, "folder-1")
        XCTAssertEqual(stored.folderName, "Work")
        XCTAssertEqual(stored.revision, 2)
        XCTAssertEqual(stored.syncStatus, .synced)
        XCTAssertEqual(stored.lastSyncedAt, note.lastSyncedAt)
    }

    func testUpsertBySourceNoteIDDoesNotDuplicate() async throws {
        try await repository.upsert([makeNote()])

        var updated = makeNote(id: UUID())
        updated.title = "Updated plan"

        try await repository.upsert([updated])

        let count = try await repository.count()
        XCTAssertEqual(count, 1)

        let refreshed = try await repository.note(sourceID: "apple-note-1")
        let stored = try XCTUnwrap(refreshed)
        XCTAssertEqual(stored.title, "Updated plan")
    }

    func testFolderFilterAndSearch() async throws {
        var work = makeNote()
        work.title = "Quarterly plan"
        work.plainText = "Budget and roadmap"

        var personal = makeNote(id: UUID(), sourceID: "apple-note-2", folderID: "folder-2", folderName: "Personal")
        personal.title = "Grocery list"
        personal.plainText = "Milk and eggs"

        try await repository.upsert([work, personal])

        let workOnly = try await repository.notes(query: NoteQuery(folderID: "folder-1"))
        XCTAssertEqual(workOnly.map(\.title), ["Quarterly plan"])

        let search = try await repository.notes(query: NoteQuery(search: "eggs"))
        XCTAssertEqual(search.map(\.title), ["Grocery list"])

        let escaped = try await repository.notes(query: NoteQuery(search: "%"))
        XCTAssertTrue(escaped.isEmpty)
    }

    func testSummariesExcludeBodiesAndTruncateSnippet() async throws {
        var longNote = makeNote()
        longNote.plainText = String(repeating: "a", count: 400)

        try await repository.upsert([longNote])

        let summaries = try await repository.summaries(query: NoteQuery())
        let summary = try XCTUnwrap(summaries.first)

        XCTAssertEqual(summary.id, longNote.id)
        XCTAssertEqual(summary.sourceNoteID, longNote.sourceNoteID)
        XCTAssertEqual(summary.title, "Plan")
        XCTAssertEqual(summary.syncStatus, .synced)
        XCTAssertEqual(summary.snippet, String(repeating: "a", count: 200))
    }

    func testSyncInfosExcludeBodies() async throws {
        var note = makeNote()
        note.plainText = String(repeating: "b", count: 10_000)

        try await repository.upsert([note])

        let infos = try await repository.syncInfos()
        let info = try XCTUnwrap(infos.first)

        XCTAssertEqual(info.id, note.id)
        XCTAssertEqual(info.sourceNoteID, note.sourceNoteID)
        XCTAssertEqual(info.syncStatus, .synced)
        XCTAssertEqual(info.revision, 2)
        XCTAssertEqual(info.sourceModifiedAt, note.sourceModifiedAt)
    }

    func testReplaceFoldersStoresAccounts() async throws {
        try await repository.replaceFolders([
            NoteFolderSnapshot(sourceID: "folder-1", name: "Work", accountName: "iCloud"),
            NoteFolderSnapshot(sourceID: "folder-2", name: "Personal", accountName: nil)
        ])

        let folders = try await repository.folders()
        XCTAssertEqual(folders.count, 2)
        XCTAssertEqual(folders.first?.name, "Personal")
        XCTAssertNil(folders.first?.accountName)
        XCTAssertEqual(folders.last?.accountName, "iCloud")
    }

    func testStateDefaultsAndUpdates() async throws {
        let initial = try await repository.state()
        XCTAssertEqual(initial.noteCount, 0)
        XCTAssertEqual(initial.permission, .unknown)
        XCTAssertNil(initial.lastSyncedAt)

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        try await repository.updateState(
            NoteSyncState(
                lastSyncedAt: now,
                noteCount: 4,
                permission: .granted,
                lastErrorMessage: nil
            )
        )

        let updated = try await repository.state()
        XCTAssertEqual(updated.noteCount, 4)
        XCTAssertEqual(updated.permission, .granted)
        XCTAssertEqual(updated.lastSyncedAt, now)
    }

    func testDeleteAndClearNotes() async throws {
        var second = makeNote(id: UUID(), sourceID: "apple-note-2")
        second.folderID = "folder-2"

        try await repository.upsert([makeNote(), second])
        let initialCount = try await repository.count()
        XCTAssertEqual(initialCount, 2)

        try await repository.delete(ids: [second.id])
        let remainingCount = try await repository.count()
        XCTAssertEqual(remainingCount, 1)

        try await repository.updateState(
            NoteSyncState(lastSyncedAt: Date(), noteCount: 1, permission: .granted, lastErrorMessage: nil)
        )

        try await repository.clearNotes()

        let clearedCount = try await repository.count()
        XCTAssertEqual(clearedCount, 0)
        let state = try await repository.state()
        XCTAssertEqual(state.noteCount, 0)
        XCTAssertNil(state.lastSyncedAt)
        XCTAssertEqual(state.permission, .granted)
    }

    // MARK: - Helpers

    private func makeNote(
        id: UUID = UUID(),
        sourceID: String = "apple-note-1",
        folderID: String = "folder-1",
        folderName: String = "Work"
    ) -> Note {
        Note(
            id: id,
            source: .appleNotes,
            sourceNoteID: sourceID,
            title: "Plan",
            contentHTML: "<div>Body text</div>",
            plainText: "Body text",
            folderID: folderID,
            folderName: folderName,
            createdAt: Date(timeIntervalSince1970: 1_600_000_000),
            modifiedAt: Date(timeIntervalSince1970: 1_600_000_100),
            sourceModifiedAt: Date(timeIntervalSince1970: 1_600_000_100),
            revision: 2,
            syncStatus: .synced,
            lastSyncedAt: Date(timeIntervalSince1970: 1_600_000_200)
        )
    }
}
