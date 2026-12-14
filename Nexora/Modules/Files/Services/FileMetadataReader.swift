import Foundation

/// Reads one file-system entry into an indexable record.
///
/// Only metadata keys are requested. File contents are never read, so indexing
/// a streamed Google Drive folder does not download the files.
struct FileMetadataReader: Sendable {
    static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey,
        .isPackageKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
        .totalFileAllocatedSizeKey,
        .contentModificationDateKey,
        .contentTypeKey,
        .isUbiquitousItemKey,
        .ubiquitousItemDownloadingStatusKey
    ]

    static let resourceKeySet = Set(resourceKeys)

    func record(for url: URL, relativeTo root: URL) -> IndexedFile? {
        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: Self.resourceKeySet)
        } catch {
            return nil
        }

        // Symlinks can escape the selected root and packages are opaque.
        if values.isSymbolicLink == true || values.isPackage == true {
            return nil
        }

        let relativePath = Self.relativePath(of: url, from: root)
        guard !relativePath.isEmpty else { return nil }

        let isDirectory = values.isDirectory ?? false
        let byteSize = Int64(values.fileSize ?? 0)
        let contentType = values.contentType

        return IndexedFile(
            relativePath: relativePath,
            name: url.lastPathComponent,
            kind: FileKind.resolve(contentType: contentType, isDirectory: isDirectory),
            mimeType: contentType?.preferredMIMEType,
            byteSize: byteSize,
            modifiedAt: values.contentModificationDate ?? .distantPast,
            isDirectory: isDirectory,
            availability: FileAvailability.resolve(values: values, byteSize: byteSize, isDirectory: isDirectory),
            offlinePolicy: OfflinePolicyResolver.policy(for: relativePath),
            section: FileSection.resolve(relativePath: relativePath),
            indexedAt: Date(),
            isFavorite: false
        )
    }

    static func relativePath(of url: URL, from root: URL) -> String {
        let rootPath = root.standardizedFileURL.path
        let filePath = url.standardizedFileURL.path

        guard filePath.hasPrefix(rootPath) else { return "" }

        var relative = String(filePath.dropFirst(rootPath.count))
        while relative.hasPrefix("/") {
            relative.removeFirst()
        }
        return relative
    }
}

extension FileAvailability {
    static func resolve(
        values: URLResourceValues,
        byteSize: Int64,
        isDirectory: Bool
    ) -> FileAvailability {
        // Directory availability is not meaningful in the UI.
        if isDirectory {
            return .unknown
        }

        if values.isUbiquitousItem == true, let status = values.ubiquitousItemDownloadingStatus {
            switch status {
            case URLUbiquitousItemDownloadingStatus.notDownloaded:
                return .cloud
            case URLUbiquitousItemDownloadingStatus.downloaded, URLUbiquitousItemDownloadingStatus.current:
                return .local
            default:
                return .unknown
            }
        }

        // File Provider streamed items are dataless: they report a logical size
        // but no allocated blocks. This is a heuristic, not a Drive API call.
        if byteSize > 0, let allocated = values.totalFileAllocatedSize, allocated == 0 {
            return .cloud
        }

        return .local
    }
}
