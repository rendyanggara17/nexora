@testable import Nexora
import XCTest

@MainActor
final class NotesServiceTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var source: FakeNotesSource!
    private var service: NotesService!

    override func setUp() async throws {
        try await super.setUp()

        directory = try TestSupport.makeTemporaryDirectory()
        database = DatabaseManager(
            databaseURL: directory.appendingPathComponent("test.sqlite"),
            migrations: DatabaseMigrations.all,
            logger: TestLogger()
        )
        try await database.initialize()

        source = FakeNotesSource(
            folders: [
                NoteFolderSnapshot(sourceID: "folder-1", name: "Work", accountName: "iCloud"),
                NoteFolderSnapshot(sourceID: "folder-2", name: "Personal", accountName: "iCloud")
            ]
        )
        service = NotesService(
            logger: TestLogger(),
            database: database,
            source: source,
            isSourceApplicationRunning: { true }
        )
        await service.start()
    }

    override func tearDown() async throws {
        await service.shutdown()
        await database.close()

        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }

        try await super.tearDown()
    }

    func testSyncCachesNotesAndFolders() async throws {
        await source.setNotes([
            snapshot(id: "note-1", title: "Plan", body: "Body of plan"),
            snapshot(id: "note-2", title: "Grocery", body: "Body of grocery", folderID: "folder-2", folderName: "Personal")
        ])

        await service.sync()

        XCTAssertEqual(service.notes.count, 2)
        XCTAssertEqual(service.folders.count, 2)
        XCTAssertEqual(service.syncState.permission, .granted)
        XCTAssertEqual(service.syncState.noteCount, 2)
        XCTAssertNotNil(service.syncState.lastSyncedAt)
        let plan = try await cachedNote(for: "note-1")
        XCTAssertEqual(plan.plainText, "Body of plan")
    }

    func testSyncUpdatesRemoteEditsForSyncedNotes() async throws {
        await source.setNotes([snapshot(id: "note-1", title: "Plan", body: "Body of plan")])
        await service.sync()

        await source.setNote(
            snapshot(id: "note-1", title: "Plan v2", body: "Body of plan v2", modifiedAt: 1_200)
        )
        await service.sync()

        let note = try await cachedNote()
        XCTAssertEqual(note.title, "Plan v2")
        XCTAssertEqual(note.plainText, "Body of plan v2")
        XCTAssertEqual(note.syncStatus, .synced)
    }

    func testSaveWritesLocalEditsWhenRemoteIsUnchanged() async throws {
        await source.setNotes([snapshot(id: "note-1", title: "Plan", body: "Body of plan")])
        await service.sync()

        let cached = try await cachedNote()
        let outcome = await service.save(cached, title: "My Plan", body: "My body")

        XCTAssertEqual(outcome, .saved)

        let note = try await cachedNote()
        XCTAssertEqual(note.title, "My Plan")
        XCTAssertEqual(note.plainText, "My body")
        XCTAssertEqual(note.syncStatus, .synced)

        let calls = await source.updateCalls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.title, "My Plan")
        XCTAssertTrue(calls.first?.contentHTML.contains("My body") == true)
    }

    func testSaveDetectsConflictAndPreservesDraft() async throws {
        await source.setNotes([snapshot(id: "note-1", title: "Plan", body: "Body of plan")])
        await service.sync()

        await source.setNote(
            snapshot(id: "note-1", title: "Plan from Apple", body: "Apple body", modifiedAt: 2_000)
        )

        let cached = try await cachedNote()
        let outcome = await service.save(cached, title: "My Plan", body: "My body")

        XCTAssertEqual(outcome, .conflict)

        let note = try await cachedNote()
        XCTAssertEqual(note.syncStatus, .conflict)
        XCTAssertEqual(note.title, "My Plan")
        XCTAssertEqual(note.plainText, "My body")
        XCTAssertEqual(note.remoteTitle, "Plan from Apple")
        XCTAssertEqual(note.remotePlainText, "Apple body")
        XCTAssertNotNil(note.lastErrorMessage)

        let calls = await source.updateCalls
        XCTAssertTrue(calls.isEmpty)
    }

    func testResolveConflictKeepLocalPushesDraft() async throws {
        try await makeConflict()

        let conflicted = try await cachedNote()
        XCTAssertEqual(conflicted.syncStatus, .conflict)

        let outcome = await service.resolveConflict(conflicted, keepLocal: true)
        XCTAssertEqual(outcome, .saved)

        let note = try await cachedNote()
        XCTAssertEqual(note.syncStatus, .synced)
        XCTAssertEqual(note.title, "My Plan")
        XCTAssertEqual(note.plainText, "My body")

        let calls = await source.updateCalls
        XCTAssertEqual(calls.last?.title, "My Plan")
    }

    func testResolveConflictUseRemoteReplacesLocalCopy() async throws {
        try await makeConflict()

        let conflicted = try await cachedNote()
        let outcome = await service.resolveConflict(conflicted, keepLocal: false)
        XCTAssertEqual(outcome, .saved)

        let note = try await cachedNote()
        XCTAssertEqual(note.syncStatus, .synced)
        XCTAssertEqual(note.title, "Plan from Apple")
        XCTAssertEqual(note.plainText, "Apple body")
        XCTAssertNil(note.remoteTitle)

        let calls = await source.updateCalls
        XCTAssertTrue(calls.isEmpty)
    }

    func testPermissionDeniedIsRecorded() async throws {
        await source.setError(.permissionDenied)

        await service.sync()

        XCTAssertTrue(service.permissionDenied)
        XCTAssertEqual(service.syncState.permission, .denied)
        XCTAssertNotNil(service.lastErrorMessage)
        XCTAssertTrue(service.notes.isEmpty)
    }

    func testSyncPrunesNotesDeletedInAppleNotes() async throws {
        await source.setNotes([
            snapshot(id: "note-1", title: "Plan"),
            snapshot(id: "note-2", title: "Grocery")
        ])
        await service.sync()
        XCTAssertEqual(service.notes.count, 2)

        await source.removeNote(sourceID: "note-2")
        await service.sync()

        XCTAssertEqual(service.notes.map(\.sourceNoteID), ["note-1"])
    }

    func testLocallyModifiedNoteDeletedInSourceIsRemoved() async throws {
        await source.setNotes([snapshot(id: "note-1", title: "Plan")])
        await service.sync()

        let cached = try await cachedNote()
        var local = cached
        local.syncStatus = .localModified
        local.plainText = "Local body"

        let repository = NotesRepository(database: database)
        try await repository.upsert([local])

        await source.removeNote(sourceID: "note-1")
        await service.sync()

        XCTAssertTrue(service.notes.isEmpty)
        XCTAssertEqual(service.syncState.noteCount, 0)
        let remaining = try await repository.count()
        XCTAssertEqual(remaining, 0)
    }

    func testConflictedNoteDeletedInSourceIsRemoved() async throws {
        try await makeConflict()
        XCTAssertEqual(service.notes.first?.syncStatus, .conflict)

        await source.removeNote(sourceID: "note-1")
        await service.sync()

        XCTAssertTrue(service.notes.isEmpty)
        XCTAssertEqual(service.syncState.noteCount, 0)
    }

    func testCreateNoteAddsNoteToCache() async throws {
        let created = await service.createNote(
            title: "New note",
            body: "Hello from Nexora",
            folderID: "folder-1"
        )

        XCTAssertTrue(created)

        let note = try await cachedNote()
        XCTAssertEqual(note.title, "New note")
        XCTAssertEqual(note.plainText, "Hello from Nexora")
        XCTAssertEqual(note.folderName, "Work")
        XCTAssertEqual(note.syncStatus, .synced)

        let calls = await source.createCalls
        XCTAssertEqual(calls, 1)
    }

    func testSelectLoadsBodyOnDemand() async throws {
        await source.setNotes([snapshot(id: "note-1", title: "Plan", body: "Body of plan")])
        await service.sync()

        XCTAssertNil(service.selectedNote, "The list must not preload note bodies")

        let summary = try XCTUnwrap(service.notes.first)
        await service.select(summary.id)
        XCTAssertEqual(service.selectedNote?.plainText, "Body of plan")

        await service.select(nil)
        XCTAssertNil(service.selectedNote)
    }

    func testReloadRefreshesSelectedNoteWhenItChanges() async throws {
        await source.setNotes([snapshot(id: "note-1", title: "Plan", body: "v1")])
        await service.sync()

        let summary = try XCTUnwrap(service.notes.first)
        await service.select(summary.id)
        XCTAssertEqual(service.selectedNote?.plainText, "v1")

        // Reloading an unchanged row must keep the selection intact.
        await service.updateSearch("")
        XCTAssertEqual(service.selectedNote?.plainText, "v1")

        await source.setNote(
            snapshot(id: "note-1", title: "Plan", body: "v2", modifiedAt: 2_000)
        )
        await service.sync()

        XCTAssertEqual(service.selectedNote?.plainText, "v2")
    }

    func testSyncFetchesBodiesOnlyForChangedNotes() async throws {
        await source.setNotes([
            snapshot(id: "note-1", title: "Plan"),
            snapshot(id: "note-2", title: "Grocery")
        ])

        await service.sync()
        let afterFirstSync = await source.fetchNoteCalls
        XCTAssertEqual(afterFirstSync, 2, "New notes need one body read each")

        await service.sync()
        let afterUnchangedSync = await source.fetchNoteCalls
        XCTAssertEqual(afterUnchangedSync, afterFirstSync, "Unchanged notes must not read bodies")

        await source.setNote(
            snapshot(id: "note-1", title: "Plan v2", body: "Changed", modifiedAt: 2_000)
        )
        await service.sync()
        let afterChangedSync = await source.fetchNoteCalls
        XCTAssertEqual(afterChangedSync, afterFirstSync + 1, "Only the changed note reads a body")
    }

    func testAutoSyncWaitsForManualPermission() async throws {
        await source.setNotes([snapshot(id: "note-1", title: "Plan")])

        await service.autoSyncTick()

        let summaryCalls = await source.fetchSummaryCalls
        XCTAssertEqual(summaryCalls, 0, "Auto-sync must not prompt before a manual sync grants access")
        XCTAssertTrue(service.notes.isEmpty)
    }

    func testAutoSyncRefreshesCacheAfterFirstSync() async throws {
        await source.setNotes([snapshot(id: "note-1", title: "Plan")])
        await service.sync()
        XCTAssertEqual(service.syncState.permission, .granted)

        await source.setNotes([
            snapshot(id: "note-1", title: "Plan"),
            snapshot(id: "note-2", title: "Grocery", modifiedAt: 1_500)
        ])
        await service.autoSyncTick()

        XCTAssertEqual(service.syncState.noteCount, 2)
        XCTAssertTrue(service.notes.contains { $0.title == "Grocery" })
    }

    func testAutoSyncSkipsWhenAppleNotesIsNotRunning() async throws {
        let offlineSource = FakeNotesSource(
            notes: [snapshot(id: "note-1", title: "Plan")]
        )
        let offlineService = NotesService(
            logger: TestLogger(),
            database: database,
            source: offlineSource,
            isSourceApplicationRunning: { false }
        )
        await offlineService.start()

        // A manual sync may launch Notes, but the timer must stay idle.
        await offlineService.sync()
        let callsAfterManualSync = await offlineSource.fetchSummaryCalls

        await offlineSource.setNotes([
            snapshot(id: "note-1", title: "Plan"),
            snapshot(id: "note-2", title: "Grocery", modifiedAt: 1_500)
        ])
        await offlineService.autoSyncTick()

        let callsAfterTick = await offlineSource.fetchSummaryCalls
        XCTAssertEqual(callsAfterTick, callsAfterManualSync)
        await offlineService.shutdown()
    }

    func testSyncAndBrowseNeverWriteToAppleNotes() async throws {
        await source.setNotes([
            snapshot(id: "note-1", title: "Plan"),
            snapshot(id: "note-2", title: "Grocery")
        ])

        // Sync, browse, search, and select are read-only paths. Only an
        // explicit save/create/resolve action may write to Apple Notes.
        await service.sync()
        let summary = try XCTUnwrap(service.notes.first)
        await service.select(summary.id)
        await service.updateSearch("Plan")
        await service.sync()

        let creates = await source.createCalls
        let updates = await source.updateCalls
        XCTAssertEqual(creates, 0, "Sync must never create notes in Apple Notes")
        XCTAssertTrue(updates.isEmpty, "Sync must never modify notes in Apple Notes")
    }

    func testSearchAndFolderSelection() async throws {
        await source.setNotes([
            snapshot(id: "note-1", title: "Plan", body: "Roadmap"),
            snapshot(id: "note-2", title: "Grocery", body: "Milk and eggs", folderID: "folder-2", folderName: "Personal")
        ])
        await service.sync()

        await service.updateSearch("eggs")
        XCTAssertEqual(service.notes.map(\.sourceNoteID), ["note-2"])

        await service.updateSearch("")
        await service.selectFolder("folder-2")
        XCTAssertEqual(service.notes.map(\.sourceNoteID), ["note-2"])
        XCTAssertEqual(service.selectedFolderID, "folder-2")

        await service.selectFolder(nil)
        XCTAssertEqual(service.notes.count, 2)
    }

    func testSyncUpdatesModifiedAtFromSource() async throws {
        await source.setNotes([snapshot(id: "note-1", title: "Plan", body: "Body of plan", modifiedAt: 1_000)])
        await service.sync()

        let initial = try await cachedNote()
        XCTAssertEqual(initial.modifiedAt, Date(timeIntervalSince1970: 1_000))

        await source.setNote(snapshot(id: "note-1", title: "Plan v2", body: "Body v2", modifiedAt: 5_000))
        await service.sync()

        let refreshed = try await cachedNote()
        XCTAssertEqual(refreshed.modifiedAt, Date(timeIntervalSince1970: 5_000))
        XCTAssertEqual(refreshed.sourceModifiedAt, Date(timeIntervalSince1970: 5_000))
    }

    func testRefreshFromSourceRefusesUnresolvedConflict() async throws {
        try await makeConflict()

        let conflicted = try await cachedNote()
        XCTAssertEqual(conflicted.syncStatus, .conflict)

        let outcome = await service.refreshFromSource(conflicted)
        XCTAssertEqual(outcome, .failed)

        let unchanged = try await cachedNote()
        XCTAssertEqual(unchanged.syncStatus, .conflict)
        XCTAssertEqual(unchanged.plainText, "My body")
        XCTAssertNotNil(service.lastErrorMessage)
    }

    func testResolveConflictKeepLocalPushesEditedContent() async throws {
        try await makeConflict()

        // Simulate the editor sending the latest on-screen draft with the
        // resolution, not the stale cached copy.
        var edited = try await cachedNote()
        edited.title = "Edited before resolve"
        edited.plainText = "Edited body before resolve"

        let outcome = await service.resolveConflict(edited, keepLocal: true)
        XCTAssertEqual(outcome, .saved)

        let note = try await cachedNote()
        XCTAssertEqual(note.title, "Edited before resolve")
        XCTAssertEqual(note.plainText, "Edited body before resolve")
        XCTAssertEqual(note.syncStatus, .synced)

        let calls = await source.updateCalls
        XCTAssertEqual(calls.last?.title, "Edited before resolve")
        XCTAssertTrue(calls.last?.contentHTML.contains("Edited body before resolve") == true)
    }

    func testResolveConflictKeepLocalRejectsEmptyTitle() async throws {
        try await makeConflict()

        var edited = try await cachedNote()
        edited.title = "   "

        let outcome = await service.resolveConflict(edited, keepLocal: true)
        XCTAssertEqual(outcome, .failed)
        XCTAssertEqual(service.notes.first?.syncStatus, .conflict)

        let calls = await source.updateCalls
        XCTAssertTrue(calls.isEmpty)
    }

    func testClearCacheResetsFolderSelection() async throws {
        await source.setNotes([
            snapshot(id: "note-1", title: "Plan", body: "Roadmap"),
            snapshot(id: "note-2", title: "Grocery", body: "Milk", folderID: "folder-2", folderName: "Personal")
        ])
        await service.sync()
        await service.selectFolder("folder-2")
        XCTAssertEqual(service.selectedFolderID, "folder-2")

        await service.clearCache()

        XCTAssertNil(service.selectedFolderID)
        XCTAssertTrue(service.notes.isEmpty)
        XCTAssertTrue(service.folders.isEmpty)
        XCTAssertEqual(service.syncState.noteCount, 0)
    }

    // MARK: - Helpers

    private func makeConflict() async throws {
        await source.setNotes([snapshot(id: "note-1", title: "Plan", body: "Body of plan")])
        await service.sync()

        await source.setNote(
            snapshot(id: "note-1", title: "Plan from Apple", body: "Apple body", modifiedAt: 2_000)
        )

        let cached = try await cachedNote()
        let outcome = await service.save(cached, title: "My Plan", body: "My body")
        XCTAssertEqual(outcome, .conflict)
    }

    private func cachedNote(for sourceID: String? = nil) async throws -> Note {
        let summary: NoteSummary
        if let sourceID {
            summary = try XCTUnwrap(service.notes.first { $0.sourceNoteID == sourceID })
        } else {
            summary = try XCTUnwrap(service.notes.first)
        }
        let note = await service.note(id: summary.id)
        return try XCTUnwrap(note)
    }

    private func snapshot(
        id: String,
        title: String,
        body: String = "Body",
        folderID: String = "folder-1",
        folderName: String = "Work",
        modifiedAt: TimeInterval = 1_000
    ) -> NoteSnapshot {
        NoteSnapshot(
            sourceID: id,
            title: title,
            contentHTML: "<div>\(body)</div>",
            folderID: folderID,
            folderName: folderName,
            createdAt: Date(timeIntervalSince1970: 900),
            modifiedAt: Date(timeIntervalSince1970: modifiedAt)
        )
    }
}

actor FakeNotesSource: NotesSourceProviding {
    private var foldersStorage: [NoteFolderSnapshot]
    private var notesStorage: [NoteSnapshot]
    private var thrownError: NotesSourceError?
    private var createCount = 0

    private(set) var updateCalls: [(sourceID: String, title: String, contentHTML: String)] = []
    private(set) var fetchNotesCalls = 0
    private(set) var fetchNoteCalls = 0
    private(set) var fetchSummaryCalls = 0

    init(folders: [NoteFolderSnapshot] = [], notes: [NoteSnapshot] = []) {
        foldersStorage = folders
        notesStorage = notes
    }

    var createCalls: Int {
        createCount
    }

    func setNotes(_ notes: [NoteSnapshot]) {
        notesStorage = notes
    }

    func setNote(_ note: NoteSnapshot) {
        if let index = notesStorage.firstIndex(where: { $0.sourceID == note.sourceID }) {
            notesStorage[index] = note
        } else {
            notesStorage.append(note)
        }
    }

    func removeNote(sourceID: String) {
        notesStorage.removeAll { $0.sourceID == sourceID }
    }

    func setError(_ error: NotesSourceError?) {
        thrownError = error
    }

    func fetchFolders() async throws -> [NoteFolderSnapshot] {
        if let thrownError { throw thrownError }
        return foldersStorage
    }

    func fetchNoteSummaries() async throws -> [NoteSnapshotSummary] {
        if let thrownError { throw thrownError }
        fetchSummaryCalls += 1
        return notesStorage.map {
            NoteSnapshotSummary(
                sourceID: $0.sourceID,
                title: $0.title,
                folderID: $0.folderID,
                folderName: $0.folderName,
                createdAt: $0.createdAt,
                modifiedAt: $0.modifiedAt
            )
        }
    }

    func fetchNotes() async throws -> [NoteSnapshot] {
        if let thrownError { throw thrownError }
        fetchNotesCalls += 1
        return notesStorage
    }

    func fetchNote(sourceID: String) async throws -> NoteSnapshot? {
        if let thrownError { throw thrownError }
        fetchNoteCalls += 1
        return notesStorage.first { $0.sourceID == sourceID }
    }

    func createNote(
        title: String,
        contentHTML: String,
        folderID: String?,
        folderName: String?
    ) async throws -> NoteSnapshot {
        if let thrownError { throw thrownError }

        createCount += 1
        let resolvedFolderName = folderName
            ?? foldersStorage.first(where: { $0.sourceID == folderID })?.name

        let snapshot = NoteSnapshot(
            sourceID: "created-\(createCount)",
            title: title,
            contentHTML: contentHTML,
            folderID: folderID,
            folderName: resolvedFolderName,
            createdAt: Date(timeIntervalSince1970: 2_000),
            modifiedAt: Date(timeIntervalSince1970: 2_000)
        )
        notesStorage.append(snapshot)
        return snapshot
    }

    func updateNote(sourceID: String, title: String, contentHTML: String) async throws -> NoteSnapshot {
        if let thrownError { throw thrownError }

        updateCalls.append((sourceID, title, contentHTML))

        guard let index = notesStorage.firstIndex(where: { $0.sourceID == sourceID }) else {
            throw NotesSourceError.noteNotFound
        }

        let current = notesStorage[index]
        let updated = NoteSnapshot(
            sourceID: current.sourceID,
            title: title,
            contentHTML: contentHTML,
            folderID: current.folderID,
            folderName: current.folderName,
            createdAt: current.createdAt,
            modifiedAt: current.modifiedAt.addingTimeInterval(60)
        )
        notesStorage[index] = updated
        return updated
    }
}
