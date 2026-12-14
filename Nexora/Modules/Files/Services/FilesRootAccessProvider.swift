import Foundation

/// Abstraction over security-scoped bookmark APIs.
///
/// The protocol keeps `FilesService` testable: unit tests use a fake provider
/// instead of creating sandbox bookmarks, which require a user-selected URL.
protocol FilesRootAccessProviding: Sendable {
    func makeBookmark(for url: URL) throws -> Data
    func resolveBookmark(_ data: Data) throws -> (url: URL, isStale: Bool)
    @discardableResult
    func startAccessing(_ url: URL) -> Bool
    func stopAccessing(_ url: URL)
}

/// Production implementation backed by app-scoped security-scoped bookmarks.
///
/// Requires the `com.apple.security.files.user-selected.read-write` and
/// `com.apple.security.files.bookmarks.app-scope` entitlements.
struct SecurityScopedRootAccessProvider: FilesRootAccessProviding {
    func makeBookmark(for url: URL) throws -> Data {
        try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    func resolveBookmark(_ data: Data) throws -> (url: URL, isStale: Bool) {
        var isStale = false
        let url = try URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        return (url, isStale)
    }

    @discardableResult
    func startAccessing(_ url: URL) -> Bool {
        url.startAccessingSecurityScopedResource()
    }

    func stopAccessing(_ url: URL) {
        url.stopAccessingSecurityScopedResource()
    }
}
