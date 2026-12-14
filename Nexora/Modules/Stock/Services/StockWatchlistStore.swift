import AppKit
import Foundation

/// Reads and writes the editable watchlist JSON.
///
/// The file lives in Application Support so it survives rebuilds and can be
/// edited with any text editor. On first run the documented defaults are
/// written to disk, which also gives the user a template to extend.
struct StockWatchlistStore {
    let fileURL: URL

    init(fileURL: URL = AppDirectories.stockWatchlistsURL()) {
        self.fileURL = fileURL
    }

    func load() throws -> StockWatchlistDocument {
        let manager = FileManager.default

        guard manager.fileExists(atPath: fileURL.path) else {
            let document = StockWatchlistDocument.default
            try save(document)
            return document
        }

        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        do {
            return try decoder.decode(StockWatchlistDocument.self, from: data).normalized()
        } catch {
            throw StockError.service(
                "stock-watchlists.json could not be read: \(error.localizedDescription)"
            )
        }
    }

    func save(_ document: StockWatchlistDocument) throws {
        let manager = FileManager.default
        try manager.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]

        let data = try encoder.encode(document.normalized())
        try data.write(to: fileURL, options: .atomic)
    }

    func revealInFinder() {
        let manager = FileManager.default
        if !manager.fileExists(atPath: fileURL.path) {
            try? save(.default)
        }
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }
}
