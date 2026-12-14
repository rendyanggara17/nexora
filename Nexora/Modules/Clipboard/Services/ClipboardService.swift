import AppKit
import Observation

/// Owns the clipboard history workflow: capture, persistence, retention
/// cleanup, and user actions exposed to the UI.
@MainActor
@Observable
final class ClipboardService {
    static let fetchLimit = 200
    static let cleanupInterval: TimeInterval = 600

    private(set) var items: [ClipboardItem] = []
    private(set) var isPaused = false
    private(set) var lastErrorMessage: String?

    let attachmentStore: ClipboardAttachmentStore

    private let configuration: ConfigurationManager
    private let logger: Logging
    private let repository: ClipboardRepository
    private let captureService: ClipboardCaptureService
    private let pasteService: ClipboardPasteService
    private let pasteboard: NSPasteboard
    private let skipOwnApplication: Bool

    private var monitor: ClipboardMonitor?
    private var cleanupTimer: Timer?
    private var searchQuery = ""

    init(
        logger: Logging,
        database: DatabaseManager,
        configuration: ConfigurationManager,
        attachmentStore: ClipboardAttachmentStore = ClipboardAttachmentStore(),
        pasteboard: NSPasteboard = .general,
        skipOwnApplication: Bool = true
    ) {
        self.logger = logger
        self.configuration = configuration
        self.attachmentStore = attachmentStore
        self.pasteboard = pasteboard
        self.skipOwnApplication = skipOwnApplication
        self.repository = ClipboardRepository(database: database)
        self.captureService = ClipboardCaptureService(
            pasteboard: pasteboard,
            attachmentStore: attachmentStore,
            logger: logger
        )
        self.pasteService = ClipboardPasteService(attachmentStore: attachmentStore)
    }

    // MARK: - Lifecycle

    func start() async throws {
        await reload()
        await cleanupExpiredItems()
        startMonitoring()
        startCleanupTimer()
    }

    func stop() {
        monitor?.stop()
        monitor = nil
        cleanupTimer?.invalidate()
        cleanupTimer = nil
    }

    func togglePause() {
        setPaused(!isPaused)
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        if paused {
            monitor?.pause()
        } else {
            monitor?.resume()
        }
    }

    // MARK: - History

    func updateSearch(_ query: String) async {
        searchQuery = query
        await reload()
    }

    func reload() async {
        do {
            items = try await repository.items(limit: Self.fetchLimit, search: searchQuery)
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = "Could not load clipboard history."
            logger.error("Failed to load clipboard history: \(error.localizedDescription)")
        }
    }

    func delete(_ item: ClipboardItem) async {
        do {
            let removed = try await repository.delete(id: item.id)
            if let fileName = removed?.attachmentFileName {
                try? attachmentStore.delete(fileName: fileName)
            }
            await reload()
        } catch {
            report(error, action: "delete a clipboard item")
        }
    }

    func togglePin(_ item: ClipboardItem) async {
        do {
            try await repository.setPinned(!item.isPinned, id: item.id)
            await reload()
        } catch {
            report(error, action: "update a clipboard item")
        }
    }

    func clearHistory() async {
        do {
            _ = try await repository.deleteAll()
            try? attachmentStore.deleteAll()

            await reload()
        } catch {
            report(error, action: "clear clipboard history")
        }
    }

    func copyToPasteboard(_ item: ClipboardItem) async {
        do {
            try pasteService.copyToPasteboard(
                await itemLoadingRichText(item),
                pasteboard: pasteboard
            )
            logger.debug("Copied a clipboard item back to the pasteboard.")
        } catch {
            report(error, action: "copy the item")
        }
    }

    // MARK: - LAN sharing

    /// Reads history for a paired LAN client without touching the app's own
    /// search state, so a remote request never changes what the native UI shows.
    func itemsForLAN(limit: Int, search: String) async -> [ClipboardItem] {
        do {
            return try await repository.items(limit: limit, search: search)
        } catch {
            logger.error("Failed to load clipboard history for LAN: \(error.localizedDescription)")
            return []
        }
    }

    /// Loads one item with its rich-text payload, but only when the caller
    /// explicitly asks for a single record.
    func itemForLAN(id: UUID) async -> ClipboardItem? {
        guard var item = try? await repository.item(id: id) else { return nil }
        if item.kind == .richText, item.richTextRTF == nil {
            item.richTextRTF = try? await repository.richText(id: id)
        }
        return item
    }

    /// Copies a stored item to the Mac pasteboard on behalf of a LAN client.
    ///
    /// The monitor is told to ignore the resulting change so the same item is
    /// not captured again as a duplicate history entry.
    func copyToPasteboardFromLAN(id: UUID) async -> Bool {
        guard let item = await itemForLAN(id: id) else { return false }
        do {
            try pasteService.copyToPasteboard(item, pasteboard: pasteboard)
            monitor?.ignoreNextChange()
            logger.info("A LAN client copied a clipboard item to the Mac pasteboard.")
            return true
        } catch {
            logger.error("Failed to copy a LAN clipboard item: \(error.localizedDescription)")
            return false
        }
    }

    func cleanupExpiredItems() async {
        let hours = max(1, configuration.clipboardRetentionHours)
        let cutoff = Date().addingTimeInterval(-Double(hours) * 3600)

        do {
            let expired = try await repository.deleteExpired(before: cutoff)
            guard !expired.isEmpty else { return }

            for item in expired {
                if let fileName = item.attachmentFileName {
                    try? attachmentStore.delete(fileName: fileName)
                }
            }

            logger.info("Removed \(expired.count) expired clipboard item(s).")
            await reload()
        } catch {
            logger.error("Clipboard retention cleanup failed: \(error.localizedDescription)")
        }
    }

    func attachmentURL(for item: ClipboardItem) -> URL? {
        item.attachmentFileName.map { attachmentStore.url(for: $0) }
    }

    // MARK: - Private

    /// The history list omits rich-text blobs to keep the array small, so the
    /// payload is fetched for exactly one item when it is copied back.
    private func itemLoadingRichText(_ item: ClipboardItem) async -> ClipboardItem {
        guard item.kind == .richText, item.richTextRTF == nil else { return item }

        var hydrated = item
        hydrated.richTextRTF = try? await repository.richText(id: item.id)
        return hydrated
    }

    private func startMonitoring() {
        let monitor = ClipboardMonitor(
            pasteboard: pasteboard,
            configuration: configuration,
            captureService: captureService,
            logger: logger,
            skipOwnApplication: skipOwnApplication
        )
        monitor.onCapture = { [weak self] item in
            self?.persist(item)
        }
        monitor.start()

        if isPaused {
            monitor.pause()
        }

        self.monitor = monitor
    }

    private func startCleanupTimer() {
        cleanupTimer?.invalidate()

        let timer = Timer(timeInterval: Self.cleanupInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.cleanupExpiredItems()
            }
        }
        cleanupTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func persist(_ item: ClipboardItem) {
        Task { [weak self] in
            guard let self else { return }

            do {
                try await self.repository.insert(item)
                await self.reload()
            } catch {
                self.logger.error("Failed to store clipboard item: \(error.localizedDescription)")
                if let fileName = item.attachmentFileName {
                    try? self.attachmentStore.delete(fileName: fileName)
                }
            }
        }
    }

    private func report(_ error: Error, action: String) {
        lastErrorMessage = error.localizedDescription
        logger.error("Failed to \(action): \(error.localizedDescription)")
    }
}
