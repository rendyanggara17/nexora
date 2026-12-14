import AppKit
import Observation

/// Owns the Notes workflow: Apple Notes sync, cache browsing, editing,
/// conflict detection, and the actions exposed to the UI.
///
/// Apple Notes remains the source of truth. The service never reads the private
/// Notes database and never touches Apple Notes unless the user asks to sync or
/// to save a note.
///
/// Memory profile:
/// - The list holds `NoteSummary` rows (title, folder, snippet) only.
/// - Full note bodies are loaded on demand for the selected note.
/// - Sync reads metadata for every note but fetches only changed bodies.
@MainActor
@Observable
final class NotesService {
    static let fetchLimit = 500

    private(set) var notes: [NoteSummary] = []
    private(set) var folders: [NoteFolder] = []
    private(set) var syncState: NoteSyncState = .empty
    private(set) var selectedFolderID: String?
    private(set) var searchQuery = ""
    private(set) var isSyncing = false
    private(set) var isSaving = false
    private(set) var lastErrorMessage: String?

    /// Full body of the note shown in the editor. `nil` until a note is
    /// selected; the list never keeps bodies in memory.
    private(set) var selectedNoteID: UUID?
    private(set) var selectedNote: Note?

    private let logger: Logging
    private let repository: NotesRepository
    private let source: any NotesSourceProviding
    private let isSourceApplicationRunning: () -> Bool
    private var didStart = false
    private var autoSyncTask: Task<Void, Never>?

    init(
        logger: Logging,
        database: DatabaseManager,
        source: any NotesSourceProviding = AppleNotesAdapter(),
        isSourceApplicationRunning: @escaping () -> Bool = NotesService.isAppleNotesRunning
    ) {
        self.logger = logger
        self.repository = NotesRepository(database: database)
        self.source = source
        self.isSourceApplicationRunning = isSourceApplicationRunning
    }

    // MARK: - Derived state

    var permissionDenied: Bool {
        syncState.isPermissionDenied
    }

    var lastSyncedDescription: String {
        guard let date = syncState.lastSyncedAt else { return "Never" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    // MARK: - Lifecycle

    /// Loads the cache only. Apple Notes is not contacted automatically so the
    /// app never triggers an Automation prompt or a slow sync at launch.
    func start() async {
        guard !didStart else { return }
        didStart = true
        await reload()
    }

    func shutdown() async {
        stopAutoSync()
        didStart = false
        selectedNote = nil
        selectedNoteID = nil
    }

    func clearError() {
        lastErrorMessage = nil
    }

    // MARK: - Loading

    func reload() async {
        do {
            let summaries = try await repository.summaries(
                query: NoteQuery(
                    folderID: selectedFolderID,
                    search: searchQuery,
                    limit: Self.fetchLimit
                )
            )
            notes = summaries
            folders = try await repository.folders()
            syncState = try await repository.state()

            if let selectedNoteID,
               let summary = summaries.first(where: { $0.id == selectedNoteID }) {
                // Keep the already loaded body when the row has not changed.
                // Search, folder changes, and auto-sync all call reload(); a
                // large note must not be decoded again for an unchanged row.
                if !Self.isCurrent(selectedNote, matching: summary) {
                    selectedNote = try await repository.note(id: selectedNoteID)
                }
            } else {
                self.selectedNoteID = nil
                selectedNote = nil
            }
        } catch {
            lastErrorMessage = "The notes cache could not be loaded."
            logger.error("Failed to load the notes cache: \(error.localizedDescription)")
        }
    }

    func updateSearch(_ query: String) async {
        searchQuery = query
        await reload()
    }

    func selectFolder(_ folderID: String?) async {
        guard selectedFolderID != folderID else { return }
        selectedFolderID = folderID
        await reload()
    }

    /// Loads the full body for the note the user selected.
    func select(_ id: UUID?) async {
        selectedNoteID = id
        guard let id else {
            selectedNote = nil
            return
        }

        do {
            selectedNote = try await repository.note(id: id)
        } catch {
            selectedNote = nil
            lastErrorMessage = "The note could not be opened."
            logger.error("Failed to open a cached note: \(error.localizedDescription)")
        }
    }

    /// Loads one full note on demand. Used by the AI module, which only needs
    /// the text of the note the user picked.
    func note(id: UUID) async -> Note? {
        do {
            return try await repository.note(id: id)
        } catch {
            logger.error("Failed to load a note on demand: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Sync

    func sync() async {
        guard !isSyncing else { return }

        isSyncing = true
        lastErrorMessage = nil
        defer { isSyncing = false }

        do {
            let folderSnapshots = try await source.fetchFolders()
            try await repository.replaceFolders(folderSnapshots)

            // Metadata first: this never reads note bodies.
            let summaries = try await source.fetchNoteSummaries()
            let existing = try await repository.syncInfos()
            let now = Date()

            var bySourceID = Dictionary(
                existing.map { ($0.sourceNoteID, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            // Upsert in bounded batches so an initial sync of a large library
            // never holds every note body in memory at once.
            let batchSize = 25
            var pending: [Note] = []
            var fetchedBodies = 0

            for summary in summaries {
                guard let cached = bySourceID[summary.sourceID] else {
                    // New note: fetch only its body.
                    guard let snapshot = try await source.fetchNote(sourceID: summary.sourceID) else {
                        continue
                    }
                    fetchedBodies += 1
                    let note = await Self.note(
                        from: snapshot,
                        id: UUID(),
                        revision: 1,
                        lastSyncedAt: now
                    )
                    pending.append(note)
                    if pending.count >= batchSize {
                        try await repository.upsert(pending)
                        pending.removeAll(keepingCapacity: true)
                    }
                    bySourceID[summary.sourceID] = Self.syncInfo(for: note)
                    continue
                }

                switch cached.syncStatus {
                case .synced:
                    // Unchanged notes cost one metadata row and no body read.
                    guard summary.modifiedAt > cached.sourceModifiedAt.addingTimeInterval(0.5) else {
                        continue
                    }
                    guard let snapshot = try await source.fetchNote(sourceID: summary.sourceID) else {
                        continue
                    }
                    fetchedBodies += 1
                    let note = await Self.note(
                        from: snapshot,
                        id: cached.id,
                        revision: cached.revision,
                        lastSyncedAt: now
                    )
                    pending.append(note)
                    if pending.count >= batchSize {
                        try await repository.upsert(pending)
                        pending.removeAll(keepingCapacity: true)
                    }
                    bySourceID[summary.sourceID] = Self.syncInfo(for: note)

                case .localModified, .conflict:
                    // Preserve the local draft only when the source also
                    // changed. Bodies are read on this rare path only.
                    guard summary.modifiedAt > cached.sourceModifiedAt.addingTimeInterval(0.5) else {
                        continue
                    }
                    guard let cachedNote = try await repository.note(id: cached.id),
                          let remote = try await source.fetchNote(sourceID: summary.sourceID) else {
                        continue
                    }
                    fetchedBodies += 1
                    let conflict = Self.conflict(
                        from: cachedNote,
                        remote: remote,
                        message: "Apple Notes changed this note after your local edit."
                    )
                    pending.append(conflict)
                    if pending.count >= batchSize {
                        try await repository.upsert(pending)
                        pending.removeAll(keepingCapacity: true)
                    }
                }
            }

            let remoteIDs = Set(summaries.map(\.sourceID))

            // Apple Notes is the source of truth: a note that is no longer
            // returned by the source is removed from the cache, even if it had
            // local edits or an unresolved conflict. Deleted notes remain in
            // Apple Notes' own Recently Deleted folder, so the source still
            // holds the recovery copy.
            let removedIDs = existing
                .filter { !remoteIDs.contains($0.sourceNoteID) }
                .map(\.id)

            if !pending.isEmpty {
                try await repository.upsert(pending)
            }
            try await repository.delete(ids: removedIDs)
            if !removedIDs.isEmpty {
                logger.info("Removed \(removedIDs.count) cached note(s) deleted in Apple Notes.")
            }

            let count = try await repository.count()
            let newState = NoteSyncState(
                lastSyncedAt: now,
                noteCount: count,
                permission: .granted,
                lastErrorMessage: nil
            )
            try await repository.updateState(newState)

            await reload()
            logger.info(
                "Apple Notes sync finished. Source notes: \(summaries.count). Bodies fetched: \(fetchedBodies). Cached notes: \(count)."
            )
        } catch {
            await record(error: error, action: "sync Apple Notes")
        }
    }

    // MARK: - Automatic refresh

    /// Starts (or restarts) the periodic cache refresh. An `.off` interval
    /// cancels the timer.
    func startAutoSync(every interval: NotesAutoSyncInterval) {
        autoSyncTask?.cancel()
        autoSyncTask = nil

        guard let seconds = interval.seconds else {
            logger.info("Notes auto-sync disabled.")
            return
        }

        logger.info("Notes auto-sync scheduled every \(Int(seconds)) seconds.")
        autoSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(seconds))
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                await self.autoSyncTick()
            }
        }
    }

    func stopAutoSync() {
        autoSyncTask?.cancel()
        autoSyncTask = nil
    }

    /// One automatic refresh tick.
    ///
    /// It does nothing until a manual sync has been granted Automation access,
    /// so simply opening the app never triggers a permission prompt. It also
    /// skips while a sync/save runs, while an unresolved conflict is open, and
    /// when Apple Notes is not running: scripting it would launch the app, and
    /// a timer must not do that behind the user's back.
    func autoSyncTick() async {
        guard !isSyncing, !isSaving else { return }
        guard syncState.permission == .granted else { return }
        guard isSourceApplicationRunning() else { return }
        if selectedNote?.syncStatus == .conflict { return }
        await sync()
    }

    nonisolated static func isAppleNotesRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Notes").isEmpty
    }

    /// Pulls the current source version of a single note. Used when the user
    /// explicitly wants to review what is in Apple Notes.
    func refreshFromSource(_ note: Note) async -> NoteSaveOutcome {
        guard !isSaving else { return .failed }

        // Reloading would discard the local draft stored with a conflict. The
        // user must resolve it explicitly instead.
        guard note.syncStatus != .conflict else {
            lastErrorMessage = "This note has a conflict. Choose Keep My Version or Use Apple Notes Version first."
            return .failed
        }

        isSaving = true
        defer { isSaving = false }

        do {
            guard let snapshot = try await source.fetchNote(sourceID: note.sourceNoteID) else {
                var missing = note
                missing.syncStatus = .conflict
                missing.remoteTitle = nil
                missing.remoteContentHTML = nil
                missing.remoteModifiedAt = nil
                missing.lastErrorMessage = "This note no longer exists in Apple Notes. Its local copy was preserved."
                try await repository.upsert([missing])
                await recordSourceSuccess()
                await reload()
                return .conflict
            }

            let updated = await Self.applying(snapshot: snapshot, to: note)
            try await repository.upsert([updated])
            await recordSourceSuccess()
            await reload()
            return .saved
        } catch {
            await record(error: error, action: "refresh note from Apple Notes")
            return .failed
        }
    }

    // MARK: - Editing

    /// Saves a local edit to Apple Notes after verifying that the source note
    /// has not changed since the last sync.
    func save(_ note: Note, title: String, body: String) async -> NoteSaveOutcome {
        guard !isSaving else { return .failed }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            lastErrorMessage = "A note title is required."
            return .failed
        }

        isSaving = true
        lastErrorMessage = nil
        defer { isSaving = false }

        do {
            let localDraft = Self.localDraft(from: note, title: trimmedTitle, body: body)

            guard let remote = try await source.fetchNote(sourceID: note.sourceNoteID) else {
                let conflict = Self.conflict(
                    from: localDraft,
                    remote: nil,
                    message: "This note no longer exists in Apple Notes. Its local copy was preserved."
                )
                try await repository.upsert([conflict])
                await recordSourceSuccess()
                await reload()
                return .conflict
            }

            if remote.modifiedAt > note.sourceModifiedAt.addingTimeInterval(0.5) {
                let conflict = Self.conflict(
                    from: localDraft,
                    remote: remote,
                    message: "Apple Notes changed this note after your local edit."
                )
                try await repository.upsert([conflict])
                await recordSourceSuccess()
                await reload()
                return .conflict
            }

            let updatedSnapshot = try await source.updateNote(
                sourceID: note.sourceNoteID,
                title: trimmedTitle,
                contentHTML: localDraft.contentHTML
            )

            var updated = localDraft
            updated.title = updatedSnapshot.title
            updated.contentHTML = updatedSnapshot.contentHTML
            updated.plainText = await NoteContentTransformer.plainTextOffMain(
                fromHTML: updatedSnapshot.contentHTML
            )
            updated.folderID = updatedSnapshot.folderID
            updated.folderName = updatedSnapshot.folderName
            updated.sourceModifiedAt = updatedSnapshot.modifiedAt
            updated.modifiedAt = updatedSnapshot.modifiedAt
            updated.syncStatus = .synced
            updated.lastSyncedAt = Date()
            updated.remoteTitle = nil
            updated.remoteContentHTML = nil
            updated.remoteModifiedAt = nil
            updated.lastErrorMessage = nil

            try await repository.upsert([updated])
            await recordSourceSuccess()
            await reload()
            logger.info("Saved a note to Apple Notes.")
            return .saved
        } catch {
            await record(error: error, action: "save a note to Apple Notes")
            return .failed
        }
    }

    @discardableResult
    func createNote(title: String, body: String, folderID: String?) async -> Bool {
        guard !isSaving else { return false }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            lastErrorMessage = "A note title is required."
            return false
        }

        isSaving = true
        lastErrorMessage = nil
        defer { isSaving = false }

        do {
            let folder = folders.first(where: { $0.id == folderID })
            let contentHTML = NoteContentTransformer.html(fromPlainText: body)
            let snapshot = try await source.createNote(
                title: trimmedTitle,
                contentHTML: contentHTML,
                folderID: folderID,
                folderName: folder?.name
            )

            let note = await Self.note(
                from: snapshot,
                id: UUID(),
                revision: 1,
                lastSyncedAt: Date()
            )

            try await repository.upsert([note])
            await recordSourceSuccess()
            await reload()
            logger.info("Created a note in Apple Notes.")
            return true
        } catch {
            await record(error: error, action: "create a note in Apple Notes")
            return false
        }
    }

    // MARK: - Conflicts

    /// Resolves a stored conflict by either pushing the local version to Apple
    /// Notes or replacing the local cache with the preserved source version.
    func resolveConflict(_ note: Note, keepLocal: Bool) async -> NoteSaveOutcome {
        guard note.syncStatus == .conflict else { return .failed }
        guard !isSaving else { return .failed }

        isSaving = true
        lastErrorMessage = nil
        defer { isSaving = false }

        if !keepLocal {
            guard let remoteTitle = note.remoteTitle,
                  let remoteHTML = note.remoteContentHTML,
                  let remoteModifiedAt = note.remoteModifiedAt else {
                lastErrorMessage = "The Apple Notes version is no longer available. Sync again to reload it."
                return .failed
            }

            var updated = note
            updated.title = remoteTitle
            updated.contentHTML = remoteHTML
            updated.plainText = await NoteContentTransformer.plainTextOffMain(fromHTML: remoteHTML)
            updated.sourceModifiedAt = remoteModifiedAt
            updated.modifiedAt = remoteModifiedAt
            updated.syncStatus = .synced
            updated.lastSyncedAt = Date()
            updated.remoteTitle = nil
            updated.remoteContentHTML = nil
            updated.remoteModifiedAt = nil
            updated.lastErrorMessage = nil

            do {
                try await repository.upsert([updated])
                await reload()
                logger.info("Resolved a note conflict in favour of Apple Notes.")
                return .saved
            } catch {
                await record(error: error, action: "resolve a note conflict")
                return .failed
            }
        }

        let trimmedTitle = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            lastErrorMessage = "A note title is required."
            return .failed
        }

        do {
            guard let remote = try await source.fetchNote(sourceID: note.sourceNoteID) else {
                lastErrorMessage = "The note no longer exists in Apple Notes. The local copy was preserved."
                return .failed
            }

            guard let reviewedRemoteAt = note.remoteModifiedAt else {
                let conflict = Self.conflict(
                    from: note,
                    remote: remote,
                    message: "This note reappeared in Apple Notes. Review the source version before keeping your local copy."
                )
                try await repository.upsert([conflict])
                await reload()
                return .conflict
            }

            if remote.modifiedAt > reviewedRemoteAt.addingTimeInterval(0.5) {
                let conflict = Self.conflict(
                    from: note,
                    remote: remote,
                    message: "Apple Notes changed again. Review the new version before keeping your local copy."
                )
                try await repository.upsert([conflict])
                await reload()
                return .conflict
            }

            let contentHTML = NoteContentTransformer.html(fromPlainText: note.plainText)
            let snapshot = try await source.updateNote(
                sourceID: note.sourceNoteID,
                title: trimmedTitle,
                contentHTML: contentHTML
            )

            let updated = await Self.applying(snapshot: snapshot, to: note)
            try await repository.upsert([updated])
            await recordSourceSuccess()
            await reload()
            logger.info("Resolved a note conflict by keeping the local version.")
            return .saved
        } catch {
            await record(error: error, action: "resolve a note conflict")
            return .failed
        }
    }

    // MARK: - Maintenance

    func clearCache() async {
        do {
            try await repository.clearNotes()
            selectedFolderID = nil
            selectedNoteID = nil
            selectedNote = nil
            await reload()
            logger.info("Notes cache cleared.")
        } catch {
            lastErrorMessage = "The notes cache could not be cleared."
            logger.error("Failed to clear the notes cache: \(error.localizedDescription)")
        }
    }

    func openAutomationSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        ) else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Private helpers

    private static func isCurrent(_ note: Note?, matching summary: NoteSummary) -> Bool {
        guard let note, note.id == summary.id else { return false }
        return note.title == summary.title
            && note.folderID == summary.folderID
            && note.folderName == summary.folderName
            && note.modifiedAt == summary.modifiedAt
            && note.syncStatus == summary.syncStatus
    }

    private static func note(
        from snapshot: NoteSnapshot,
        id: UUID,
        revision: Int,
        lastSyncedAt: Date
    ) async -> Note {
        let plainText = await NoteContentTransformer.plainTextOffMain(
            fromHTML: snapshot.contentHTML
        )

        return Note(
            id: id,
            source: .appleNotes,
            sourceNoteID: snapshot.sourceID,
            title: snapshot.title,
            contentHTML: snapshot.contentHTML,
            plainText: plainText,
            folderID: snapshot.folderID,
            folderName: snapshot.folderName,
            createdAt: snapshot.createdAt,
            modifiedAt: snapshot.modifiedAt,
            sourceModifiedAt: snapshot.modifiedAt,
            revision: revision,
            syncStatus: .synced,
            lastSyncedAt: lastSyncedAt
        )
    }

    private static func syncInfo(for note: Note) -> NoteSyncInfo {
        NoteSyncInfo(
            id: note.id,
            sourceNoteID: note.sourceNoteID,
            syncStatus: note.syncStatus,
            sourceModifiedAt: note.sourceModifiedAt,
            revision: note.revision
        )
    }

    private static func localDraft(from note: Note, title: String, body: String) -> Note {
        let contentHTML = NoteContentTransformer.html(fromPlainText: body)

        var draft = note
        draft.title = title
        draft.contentHTML = contentHTML
        // The editor only works with plain text, so the draft body already is
        // the canonical plain text. No HTML round trip is needed.
        draft.plainText = body
        draft.modifiedAt = Date()
        draft.revision += 1
        draft.syncStatus = .localModified
        return draft
    }

    private static func conflict(from note: Note, remote: NoteSnapshot?, message: String) -> Note {
        var conflict = note
        conflict.syncStatus = .conflict
        conflict.remoteTitle = remote?.title
        conflict.remoteContentHTML = remote?.contentHTML
        conflict.remoteModifiedAt = remote?.modifiedAt
        conflict.lastErrorMessage = message
        return conflict
    }

    private static func applying(snapshot: NoteSnapshot, to note: Note) async -> Note {
        var updated = note
        updated.title = snapshot.title
        updated.contentHTML = snapshot.contentHTML
        updated.plainText = await NoteContentTransformer.plainTextOffMain(
            fromHTML: snapshot.contentHTML
        )
        updated.folderID = snapshot.folderID
        updated.folderName = snapshot.folderName
        updated.createdAt = snapshot.createdAt
        updated.sourceModifiedAt = snapshot.modifiedAt
        updated.modifiedAt = snapshot.modifiedAt
        updated.syncStatus = .synced
        updated.lastSyncedAt = Date()
        updated.remoteTitle = nil
        updated.remoteContentHTML = nil
        updated.remoteModifiedAt = nil
        updated.lastErrorMessage = nil
        return updated
    }

    private func recordSourceSuccess() async {
        var state = syncState
        state.permission = .granted
        state.noteCount = (try? await repository.count()) ?? state.noteCount
        state.lastErrorMessage = nil
        syncState = state
        try? await repository.updateState(state)
    }

    private func record(error: Error, action: String) async {
        lastErrorMessage = error.localizedDescription
        logger.error("Failed to \(action): \(error.localizedDescription)")

        var state = syncState
        if let sourceError = error as? NotesSourceError, sourceError == .permissionDenied {
            state.permission = .denied
        }
        state.noteCount = (try? await repository.count()) ?? state.noteCount
        state.lastErrorMessage = error.localizedDescription
        syncState = state
        try? await repository.updateState(state)
    }
}
