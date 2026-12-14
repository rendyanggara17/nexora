import AppKit
import Observation

/// Owns the Files workflow: root selection, indexing, browsing, search, and the
/// user actions exposed by the UI.
///
/// Google Drive for desktop remains the synchronization engine. This service
/// only reads metadata and never uploads, downloads, or mutates Drive content.
@MainActor
@Observable
final class FilesService {
    static let displayLimit = 2_000
    static let recentLimit = 500

    private(set) var files: [IndexedFile] = []
    private(set) var stats = FileIndexStats.empty
    private(set) var indexState = FileIndexState.empty
    private(set) var section: FilesSection = .overview
    private(set) var searchQuery = ""
    private(set) var sizeFilter: FileSizeFilter = .all
    private(set) var isIndexing = false
    private(set) var progress = FileIndexProgress()
    private(set) var lastErrorMessage: String?
    private(set) var rootURL: URL?
    private(set) var rootDisplayPath: String?

    private let logger: Logging
    private let configuration: ConfigurationManager
    private let repository: FileIndexRepository
    private let indexer: FileIndexer
    private let accessProvider: FilesRootAccessProviding

    private var indexTask: Task<Void, Never>?
    private var isAccessingRoot = false
    private var didStart = false

    init(
        logger: Logging,
        database: DatabaseManager,
        configuration: ConfigurationManager,
        indexer: FileIndexer = FileIndexer(),
        accessProvider: FilesRootAccessProviding = SecurityScopedRootAccessProvider()
    ) {
        self.logger = logger
        self.configuration = configuration
        self.indexer = indexer
        self.accessProvider = accessProvider
        self.repository = FileIndexRepository(database: database)
        self.sizeFilter = FileSizeFilter(rawValue: configuration.filesMinimumSizeBytes) ?? .all
    }

    var hasRoot: Bool {
        rootURL != nil
    }

    var lastIndexedDescription: String {
        indexState.lastIndexedAt?.formatted(date: .abbreviated, time: .shortened) ?? "Never"
    }

    // MARK: - Lifecycle

    func start() async {
        guard !didStart else { return }
        didStart = true

        restoreRootIfNeeded()
        await reload()

        if rootURL != nil, indexState.lastIndexedAt == nil, indexTask == nil {
            refreshIndex()
        }
    }

    func shutdown() async {
        indexTask?.cancel()
        let task = indexTask
        await task?.value
        indexTask = nil

        if let rootURL, isAccessingRoot {
            accessProvider.stopAccessing(rootURL)
            isAccessingRoot = false
        }

        rootURL = nil
        rootDisplayPath = nil
    }

    private func restoreRootIfNeeded() {
        guard let bookmark = configuration.filesRootBookmarkData else { return }

        do {
            let resolved = try accessProvider.resolveBookmark(bookmark)
            updateRoot(resolved.url)

            if resolved.isStale, let refreshed = try? accessProvider.makeBookmark(for: resolved.url) {
                configuration.filesRootBookmarkData = refreshed
                logger.info("Refreshed a stale Files bookmark.")
            }
        } catch {
            lastErrorMessage = "The saved folder could not be reopened. Choose it again."
            logger.error("Failed to restore the Files bookmark.", metadata: ["error": error.localizedDescription])
            configuration.filesRootBookmarkData = nil
            configuration.filesRootDisplayPath = nil
        }
    }

    // MARK: - Root selection

    func chooseRoot() {
        let panel = NSOpenPanel()
        panel.title = "Choose Google Drive Folder"
        panel.message = "Select the Google Drive folder Nexora should index. Google Drive for desktop keeps syncing the files."
        panel.prompt = "Use Folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false

        if let rootURL {
            panel.directoryURL = rootURL
        }

        guard panel.runModal() == .OK, let url = panel.url else { return }

        Task {
            await setRoot(url)
        }
    }

    func setRoot(_ url: URL) async {
        let standardized = url.standardizedFileURL

        do {
            let bookmark = try accessProvider.makeBookmark(for: standardized)
            configuration.filesRootBookmarkData = bookmark
            configuration.filesRootDisplayPath = displayPath(for: standardized)

            cancelIndex()
            await waitForIndexTask()

            updateRoot(standardized)
            try? await repository.clear()
            await reload()

            lastErrorMessage = nil
            logger.info("Files root selected.")
            await refreshIndexAndWait()
        } catch {
            lastErrorMessage = "Nexora could not save access to this folder: \(error.localizedDescription)"
            logger.error("Failed to bookmark the Files root.", metadata: ["error": error.localizedDescription])
        }
    }

    func disconnectRoot() async {
        cancelIndex()
        await waitForIndexTask()

        if let rootURL, isAccessingRoot {
            accessProvider.stopAccessing(rootURL)
            isAccessingRoot = false
        }

        rootURL = nil
        rootDisplayPath = nil
        configuration.filesRootBookmarkData = nil
        configuration.filesRootDisplayPath = nil
        searchQuery = ""

        do {
            try await repository.clear()
        } catch {
            lastErrorMessage = "The local index could not be cleared: \(error.localizedDescription)"
            logger.error("Failed to clear the Files index.", metadata: ["error": error.localizedDescription])
        }

        await reload()
    }

    private func updateRoot(_ url: URL) {
        if let oldRoot = rootURL, isAccessingRoot {
            accessProvider.stopAccessing(oldRoot)
        }

        rootURL = url
        rootDisplayPath = displayPath(for: url)
        isAccessingRoot = accessProvider.startAccessing(url)
        configuration.filesRootDisplayPath = displayPath(for: url)
    }

    private func displayPath(for url: URL) -> String {
        let path = url.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path

        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }

    // MARK: - Indexing

    func refreshIndex() {
        guard indexTask == nil else { return }

        guard let rootURL else {
            lastErrorMessage = "Choose a folder before indexing."
            return
        }

        lastErrorMessage = nil
        indexTask = Task { [weak self] in
            guard let self else { return }
            await self.performIndex(root: rootURL)
            self.indexTask = nil
        }
    }

    /// Starts an index run (if needed) and waits for it. Used by explicit user
    /// actions and by tests that need deterministic completion.
    func refreshIndexAndWait() async {
        refreshIndex()
        let task = indexTask
        await task?.value
    }

    func cancelIndex() {
        guard indexTask != nil else { return }
        progress = FileIndexProgress(scannedCount: progress.scannedCount, isCancelling: true)
        indexTask?.cancel()
    }

    private func waitForIndexTask() async {
        let task = indexTask
        await task?.value
        indexTask = nil
    }

    private func performIndex(root: URL) async {
        isIndexing = true
        progress = FileIndexProgress()
        defer {
            isIndexing = false
            progress = FileIndexProgress()
        }

        var token: Int64?

        do {
            let scanToken = try await repository.beginIndex()
            token = scanToken

            var scanned = 0
            for try await batch in indexer.scan(root: root) {
                try Task.checkCancellation()
                try await repository.upsert(batch, scanToken: scanToken)
                scanned += batch.count
                progress = FileIndexProgress(scannedCount: scanned)
            }

            try await repository.finishIndex(
                rootPath: root.path,
                token: scanToken,
                fileCount: scanned,
                indexedAt: Date()
            )

            logger.info("File index completed. Entries: \(scanned).")
            await reload()
        } catch is CancellationError {
            if let token {
                try? await repository.abortIndex(token: token)
            }
            logger.info("File indexing cancelled.")
            await reload()
        } catch {
            if let token {
                try? await repository.abortIndex(token: token)
            }
            lastErrorMessage = "Indexing failed: \(error.localizedDescription)"
            logger.error("File indexing failed.", metadata: ["error": error.localizedDescription])
            await reload()
        }
    }

    func clearIndex() async {
        do {
            try await repository.clear()
            await reload()
            logger.info("Files index cleared.")
        } catch {
            lastErrorMessage = "The local index could not be cleared: \(error.localizedDescription)"
            logger.error("Failed to clear the Files index.", metadata: ["error": error.localizedDescription])
        }
    }

    // MARK: - Browsing

    func select(_ newSection: FilesSection) {
        guard section != newSection else { return }
        section = newSection
        Task { await reload() }
    }

    func updateSearch(_ query: String) async {
        searchQuery = query
        await reload()
    }

    /// Applies the "shown" size filter and remembers it across launches.
    func updateSizeFilter(_ filter: FileSizeFilter) async {
        guard sizeFilter != filter else { return }
        sizeFilter = filter
        configuration.filesMinimumSizeBytes = filter.rawValue
        await reload()
    }

    func reload() async {
        do {
            files = try await repository.files(query: makeQuery())
            stats = try await repository.stats()
            indexState = try await repository.state()
        } catch {
            lastErrorMessage = "The file index could not be loaded."
            logger.error("Failed to load the Files index.", metadata: ["error": error.localizedDescription])
        }
    }

    func toggleFavorite(_ file: IndexedFile) async {
        do {
            try await repository.setFavorite(!file.isFavorite, relativePath: file.relativePath)
            await reload()
        } catch {
            lastErrorMessage = "The favorite could not be updated."
            logger.error("Failed to update a favorite.", metadata: ["error": error.localizedDescription])
        }
    }

    func clearError() {
        lastErrorMessage = nil
    }

    // MARK: - File actions

    func url(for file: IndexedFile) -> URL? {
        rootURL?.appendingPathComponent(file.relativePath, isDirectory: file.isDirectory)
    }

    func open(_ file: IndexedFile) {
        guard let url = url(for: file) else { return }
        NSWorkspace.shared.open(url)
    }

    func reveal(_ file: IndexedFile) {
        guard let url = url(for: file) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func copyPath(_ file: IndexedFile) {
        guard let url = url(for: file) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(url.path, forType: .string)
    }

    // MARK: - Query mapping

    private func makeQuery() -> FileQuery {
        switch section {
        case .overview:
            return FileQuery(
                section: nil,
                favoritesOnly: false,
                search: searchQuery,
                sort: .name,
                limit: Self.displayLimit,
                minimumBytes: sizeFilter.minimumBytes
            )
        case .shared:
            return FileQuery(
                section: .shared,
                favoritesOnly: false,
                search: searchQuery,
                sort: .name,
                limit: Self.displayLimit,
                minimumBytes: sizeFilter.minimumBytes
            )
        case .personal:
            return FileQuery(
                section: .personal,
                favoritesOnly: false,
                search: searchQuery,
                sort: .name,
                limit: Self.displayLimit,
                minimumBytes: sizeFilter.minimumBytes
            )
        case .devices:
            return FileQuery(
                section: .devices,
                favoritesOnly: false,
                search: searchQuery,
                sort: .name,
                limit: Self.displayLimit,
                minimumBytes: sizeFilter.minimumBytes
            )
        case .recent:
            return FileQuery(
                section: nil,
                favoritesOnly: false,
                search: searchQuery,
                sort: .modifiedDescending,
                limit: Self.recentLimit,
                minimumBytes: sizeFilter.minimumBytes
            )
        case .favorites:
            return FileQuery(
                section: nil,
                favoritesOnly: true,
                search: searchQuery,
                sort: .name,
                limit: Self.displayLimit,
                minimumBytes: sizeFilter.minimumBytes
            )
        }
    }
}
