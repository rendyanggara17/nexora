import Foundation

/// One indexed file-system entry.
///
/// `relativePath` is the stable identity inside the selected root. It keeps the
/// record valid when the Drive mount path changes between launches.
struct IndexedFile: Identifiable, Hashable, Sendable {
    let relativePath: String
    let name: String
    let kind: FileKind
    let mimeType: String?
    let byteSize: Int64
    let modifiedAt: Date
    let isDirectory: Bool
    let availability: FileAvailability
    let offlinePolicy: OfflinePolicy
    let section: FileSection
    let indexedAt: Date
    var isFavorite: Bool

    var id: String { relativePath }

    /// Folder containing the file, relative to the selected root.
    var location: String {
        let parent = (relativePath as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent
    }

    var fileExtension: String? {
        let value = (name as NSString).pathExtension
        return value.isEmpty ? nil : value.lowercased()
    }
}
