import Foundation

enum FileSort: Sendable {
    case name
    case modifiedDescending
}

/// Minimum size for entries shown in the Files table.
///
/// Folders are never filtered out: their byte size is not meaningful and
/// hiding them would make the list harder to browse. `.all` keeps everything.
enum FileSizeFilter: Int, CaseIterable, Identifiable, Sendable {
    case all = 0
    case atLeast1KB = 1_024
    case atLeast4KB = 4_096
    case atLeast16KB = 16_384
    case atLeast64KB = 65_536
    case atLeast1MB = 1_048_576

    var id: Int { rawValue }

    /// `nil` means no size filter is applied.
    var minimumBytes: Int64? {
        self == .all ? nil : Int64(rawValue)
    }

    var title: String {
        switch self {
        case .all: return "All sizes"
        case .atLeast1KB: return "1 KB and larger"
        case .atLeast4KB: return "4 KB and larger"
        case .atLeast16KB: return "16 KB and larger"
        case .atLeast64KB: return "64 KB and larger"
        case .atLeast1MB: return "1 MB and larger"
        }
    }
}

/// Explicit repository query. Keeping it independent from SwiftUI means the
/// persistence layer has no knowledge of the Files navigation.
struct FileQuery: Sendable {
    var section: FileSection?
    var favoritesOnly: Bool
    var search: String
    var sort: FileSort
    var limit: Int
    /// When set, files below this size are skipped. Folders are kept.
    var minimumBytes: Int64? = nil
}

struct FileIndexState: Equatable, Sendable {
    var rootPath: String?
    var lastIndexedAt: Date?
    var fileCount: Int

    static let empty = FileIndexState(rootPath: nil, lastIndexedAt: nil, fileCount: 0)
}

struct FileIndexStats: Equatable, Sendable {
    var total: Int
    var files: Int
    var folders: Int
    var cloudOnly: Int
    var favorites: Int

    static let empty = FileIndexStats(
        total: 0,
        files: 0,
        folders: 0,
        cloudOnly: 0,
        favorites: 0
    )
}

struct FileIndexProgress: Equatable, Sendable {
    var scannedCount: Int = 0
    var isCancelling: Bool = false
}
