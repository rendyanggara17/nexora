import Foundation

enum AppDirectories {
    /// Default location of the active SQLite database.
    ///
    /// The path is resolved through macOS APIs, never hardcoded. Inside the app
    /// sandbox this resolves to the container's Application Support directory.
    static func defaultDatabaseURL() -> URL {
        applicationSupportDirectory()
            .appendingPathComponent("Nexora", isDirectory: true)
            .appendingPathComponent("nexora.sqlite", isDirectory: false)
    }

    /// Local attachment storage for clipboard images.
    /// Kept separate from the SQLite database, per the data ownership rules.
    static func clipboardAttachmentsDirectory() -> URL {
        applicationSupportDirectory()
            .appendingPathComponent("Nexora", isDirectory: true)
            .appendingPathComponent("Attachments/Clipboard", isDirectory: true)
    }

    /// Editable watchlist definitions for the Stock module.
    ///
    /// A plain JSON file so the user can add tickers with any text editor
    /// without a Settings UI; the module reloads it on demand.
    static func stockWatchlistsURL() -> URL {
        applicationSupportDirectory()
            .appendingPathComponent("Nexora", isDirectory: true)
            .appendingPathComponent("stock-watchlists.json", isDirectory: false)
    }

    static func applicationSupportDirectory() -> URL {
        if let url = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) {
            return url
        }

        // Controlled fallback: the application must still start if the
        // standard directory cannot be resolved.
        return FileManager.default.temporaryDirectory
    }
}
