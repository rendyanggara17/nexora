import Foundation

/// One entry returned by the LAN share browser.
struct ShareEntry: Codable, Equatable, Sendable {
    let relativePath: String
    let name: String
    let isDirectory: Bool
    let byteSize: Int64
    let modifiedAt: Date
}

enum ShareServiceError: LocalizedError, Equatable {
    case noRoot
    case sharingDisabled
    case invalidPath
    case notFound
    case notAFile
    case notADirectory
    case directoryNotEmpty
    case alreadyExists
    case permissionDenied
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .noRoot:
            return "No shared folder is configured. Choose a folder on the host first."
        case .sharingDisabled:
            return "Sharing is turned off in Settings on the host."
        case .invalidPath:
            return "The requested path is outside the shared folder."
        case .notFound:
            return "The requested item does not exist."
        case .notAFile:
            return "The requested item is not a file."
        case .notADirectory:
            return "The destination parent is not a folder."
        case .directoryNotEmpty:
            return "The folder is not empty. Confirm recursive delete to remove it."
        case .alreadyExists:
            return "An item with that name already exists."
        case .permissionDenied:
            return "A folder rule on the host blocks this action."
        case .tooLarge:
            return "The file exceeds the LAN transfer limit."
        }
    }
}

/// An open file lease for a streamed download.
///
/// The security-scoped access stays active until `cleanup` runs, so the HTTP
/// server can read the file in chunks after the router returns.
struct SharedFileAccess: Sendable {
    let url: URL
    let size: Int64
    let cleanup: @Sendable () -> Void
}

protocol LANShareReading: Sendable {
    func list(relativePath: String) async throws -> [ShareEntry]
    func openFile(relativePath: String) async throws -> SharedFileAccess
    func file(relativePath: String) async throws -> (url: URL, size: Int64)
    func upload(relativePath: String, data: Data, overwrite: Bool) async throws -> ShareEntry
    func upload(relativePath: String, fileURL: URL, overwrite: Bool) async throws -> ShareEntry
    func rename(from sourcePath: String, to destinationPath: String) async throws -> ShareEntry
    func delete(relativePath: String, recursive: Bool) async throws
}

/// Idempotent security-scoped access lifetime shared with the HTTP server.
private final class ShareBookmarkScope: @unchecked Sendable {
    private let lock = NSLock()
    private let root: URL
    private let provider: FilesRootAccessProviding
    private let didStart: Bool
    private var stopped = false

    init(root: URL, provider: FilesRootAccessProviding, didStart: Bool) {
        self.root = root
        self.provider = provider
        self.didStart = didStart
    }

    func stop() {
        lock.lock()
        let shouldStop = didStart && !stopped
        stopped = true
        lock.unlock()

        if shouldStop {
            provider.stopAccessing(root)
        }
    }
}

/// LAN access to the folder the host shares with paired devices.
///
/// A dedicated Share bookmark wins; otherwise the Files root is reused so the
/// feature works without asking for a second permission. Every path is
/// normalized and checked against the resolved root, including symlinks, before
/// any file is listed, read, renamed, or deleted.
actor ShareService: LANShareReading {
    /// Both directions stream from/to disk, so the caps bound abuse rather
    /// than per-connection memory.
    static let maxDownloadBytes: Int64 = 8 * 1024 * 1024 * 1024
    static let maxUploadBytes: Int = 2 * 1024 * 1024 * 1024

    private let explicitRoot: URL?
    private let configuration: ConfigurationManager?
    private let accessProvider: FilesRootAccessProviding
    private let logger: Logging

    init(
        rootURL: URL? = nil,
        configuration: ConfigurationManager? = nil,
        accessProvider: FilesRootAccessProviding = SecurityScopedRootAccessProvider(),
        logger: Logging
    ) {
        self.explicitRoot = rootURL?.standardizedFileURL
        self.configuration = configuration
        self.accessProvider = accessProvider
        self.logger = logger
    }

    func list(relativePath: String) async throws -> [ShareEntry] {
        let (root, isAccessing) = try resolveRoot()
        defer { stopAccessing(root, isAccessing: isAccessing) }

        let policy = accessPolicy()
        let normalizedPath = ShareAccessPolicy.normalize(relativePath)
        guard policy.allows(.read, at: normalizedPath) else {
            throw ShareServiceError.permissionDenied
        }

        let directory = try resolve(relativePath, within: root)
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey]

        let contents: [URL]
        do {
            contents = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles]
            )
        } catch {
            logger.error("LAN share listing failed.", metadata: ["error": error.localizedDescription])
            throw ShareServiceError.notFound
        }

        return contents.compactMap { url -> ShareEntry? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            if values.isSymbolicLink == true { return nil }

            let isDirectory = values.isDirectory ?? false
            return ShareEntry(
                relativePath: relativePathString(for: url, root: root),
                name: url.lastPathComponent,
                isDirectory: isDirectory,
                byteSize: isDirectory ? 0 : Int64(values.fileSize ?? 0),
                modifiedAt: values.contentModificationDate ?? .distantPast
            )
        }
        .sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        .filter { policy.allows(.read, at: $0.relativePath) }
    }

    func openFile(relativePath: String) async throws -> SharedFileAccess {
        let (root, isAccessing) = try resolveRoot()
        let scope = ShareBookmarkScope(root: root, provider: accessProvider, didStart: isAccessing)

        do {
            guard accessPolicy().allows(.read, at: relativePath) else {
                throw ShareServiceError.permissionDenied
            }

            let url = try resolve(relativePath, within: root)
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .isRegularFileKey])

            guard let values else { throw ShareServiceError.notFound }
            guard values.isDirectory != true else { throw ShareServiceError.notAFile }
            guard values.isRegularFile != false else { throw ShareServiceError.notAFile }

            let size = Int64(values.fileSize ?? 0)
            guard size <= Self.maxDownloadBytes else { throw ShareServiceError.tooLarge }

            return SharedFileAccess(url: url, size: size) {
                scope.stop()
            }
        } catch {
            scope.stop()
            throw error
        }
    }

    func file(relativePath: String) async throws -> (url: URL, size: Int64) {
        let access = try await openFile(relativePath: relativePath)
        access.cleanup()
        return (access.url, access.size)
    }

    func upload(relativePath: String, data: Data, overwrite: Bool) async throws -> ShareEntry {
        guard data.count <= Self.maxUploadBytes else { throw ShareServiceError.tooLarge }

        let (root, isAccessing) = try resolveRoot()
        defer { stopAccessing(root, isAccessing: isAccessing) }

        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ShareServiceError.invalidPath }
        guard accessPolicy().allows(.upload, at: trimmed) else {
            throw ShareServiceError.permissionDenied
        }

        let url = try resolve(trimmed, within: root)
        let parent = url.deletingLastPathComponent()

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw ShareServiceError.notFound
        }

        if FileManager.default.fileExists(atPath: url.path) {
            var targetIsDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &targetIsDirectory)
            guard !targetIsDirectory.boolValue else { throw ShareServiceError.notAFile }
            guard overwrite else { throw ShareServiceError.alreadyExists }
        }

        do {
            try data.write(to: url, options: [.atomic])
        } catch {
            logger.error("LAN share upload failed.", metadata: ["error": error.localizedDescription])
            throw ShareServiceError.notFound
        }

        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return ShareEntry(
            relativePath: trimmed,
            name: url.lastPathComponent,
            isDirectory: false,
            byteSize: Int64(values?.fileSize ?? data.count),
            modifiedAt: values?.contentModificationDate ?? Date()
        )
    }

    /// Streams a temporary upload file into the share root without loading it
    /// into memory. The copy goes through a hidden sibling and is moved (or
    /// atomically replaced) so a partial upload never appears as the target.
    func upload(relativePath: String, fileURL: URL, overwrite: Bool) async throws -> ShareEntry {
        let sourceValues = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard let sourceValues, sourceValues.isRegularFile != false else {
            throw ShareServiceError.notFound
        }
        guard Int64(sourceValues.fileSize ?? 0) <= Int64(Self.maxUploadBytes) else {
            throw ShareServiceError.tooLarge
        }

        let (root, isAccessing) = try resolveRoot()
        defer { stopAccessing(root, isAccessing: isAccessing) }

        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ShareServiceError.invalidPath }
        guard accessPolicy().allows(.upload, at: trimmed) else {
            throw ShareServiceError.permissionDenied
        }

        let url = try resolve(trimmed, within: root)
        let parent = url.deletingLastPathComponent()

        var parentIsDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &parentIsDirectory),
              parentIsDirectory.boolValue else {
            throw ShareServiceError.notFound
        }

        let destinationExists = FileManager.default.fileExists(atPath: url.path)
        if destinationExists {
            var targetIsDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &targetIsDirectory)
            guard !targetIsDirectory.boolValue else { throw ShareServiceError.notAFile }
            guard overwrite else { throw ShareServiceError.alreadyExists }
        }

        let staging = parent.appendingPathComponent(
            ".nexora-upload-\(UUID().uuidString).tmp",
            isDirectory: false
        )
        defer { try? FileManager.default.removeItem(at: staging) }

        do {
            try FileManager.default.copyItem(at: fileURL, to: staging)
            if destinationExists {
                do {
                    _ = try FileManager.default.replaceItemAt(url, withItemAt: staging)
                } catch {
                    // Some volumes reject replaceItemAt; fall back to a
                    // delete + move while keeping the staged copy complete.
                    try FileManager.default.removeItem(at: url)
                    try FileManager.default.moveItem(at: staging, to: url)
                }
            } else {
                try FileManager.default.moveItem(at: staging, to: url)
            }
        } catch {
            logger.error("LAN share streamed upload failed.", metadata: ["error": error.localizedDescription])
            throw ShareServiceError.notFound
        }

        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return ShareEntry(
            relativePath: trimmed,
            name: url.lastPathComponent,
            isDirectory: false,
            byteSize: Int64(values?.fileSize ?? 0),
            modifiedAt: values?.contentModificationDate ?? Date()
        )
    }

    // MARK: - Rename and delete

    func rename(from sourcePath: String, to destinationPath: String) async throws -> ShareEntry {
        let (root, isAccessing) = try resolveRoot()
        defer { stopAccessing(root, isAccessing: isAccessing) }

        let policy = accessPolicy()
        guard policy.allows(.manage, at: sourcePath),
              policy.allows(.manage, at: destinationPath) else {
            throw ShareServiceError.permissionDenied
        }

        let source = try resolve(sourcePath, within: root)
        let destination = try resolve(destinationPath, within: root)
        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL

        guard source.path != resolvedRoot.path,
              destination.path != resolvedRoot.path else {
            throw ShareServiceError.invalidPath
        }
        guard source.path != destination.path,
              !destination.path.hasPrefix(source.path + "/") else {
            throw ShareServiceError.invalidPath
        }

        var sourceIsDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: source.path, isDirectory: &sourceIsDirectory) else {
            throw ShareServiceError.notFound
        }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw ShareServiceError.alreadyExists
        }

        let parent = destination.deletingLastPathComponent()
        var parentIsDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &parentIsDirectory),
              parentIsDirectory.boolValue else {
            throw ShareServiceError.notADirectory
        }

        do {
            try FileManager.default.moveItem(at: source, to: destination)
        } catch {
            if FileManager.default.fileExists(atPath: destination.path) {
                throw ShareServiceError.alreadyExists
            }
            logger.error("LAN share rename failed.", metadata: ["error": error.localizedDescription])
            throw ShareServiceError.notFound
        }

        let values = try? destination.resourceValues(
            forKeys: [.fileSizeKey, .contentModificationDateKey]
        )
        return ShareEntry(
            relativePath: relativePathString(for: destination, root: root),
            name: destination.lastPathComponent,
            isDirectory: sourceIsDirectory.boolValue,
            byteSize: sourceIsDirectory.boolValue ? 0 : Int64(values?.fileSize ?? 0),
            modifiedAt: values?.contentModificationDate ?? Date()
        )
    }

    func delete(relativePath: String, recursive: Bool) async throws {
        let (root, isAccessing) = try resolveRoot()
        defer { stopAccessing(root, isAccessing: isAccessing) }

        guard accessPolicy().allows(.manage, at: relativePath) else {
            throw ShareServiceError.permissionDenied
        }

        let url = try resolve(relativePath, within: root)
        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL
        guard url.path != resolvedRoot.path else { throw ShareServiceError.invalidPath }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw ShareServiceError.notFound
        }

        if isDirectory.boolValue, !recursive {
            guard let children = try? FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil,
                options: []
            ) else {
                throw ShareServiceError.notFound
            }
            guard children.isEmpty else {
                throw ShareServiceError.directoryNotEmpty
            }
        }

        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            logger.error("LAN share delete failed.", metadata: ["error": error.localizedDescription])
            throw ShareServiceError.notFound
        }
    }

    // MARK: - Root resolution

    private func accessPolicy() -> ShareAccessPolicy {
        configuration?.shareAccessPolicy ?? .allowAll
    }

    private func resolveRoot() throws -> (URL, Bool) {
        if let explicitRoot {
            return (explicitRoot, false)
        }

        guard let configuration else { throw ShareServiceError.noRoot }
        guard configuration.isShareEnabled else { throw ShareServiceError.sharingDisabled }

        // A dedicated Share folder wins; otherwise reuse the Files root so the
        // feature works without asking for a second folder permission.
        let bookmarks = [
            configuration.shareRootBookmarkData,
            configuration.filesRootBookmarkData
        ].compactMap { $0 }

        guard !bookmarks.isEmpty else { throw ShareServiceError.noRoot }

        for bookmark in bookmarks {
            do {
                let resolved = try accessProvider.resolveBookmark(bookmark)
                let root = resolved.url.standardizedFileURL
                let isAccessing = accessProvider.startAccessing(root)
                return (root, isAccessing)
            } catch {
                logger.error(
                    "LAN share could not reopen a folder bookmark.",
                    metadata: ["error": error.localizedDescription]
                )
            }
        }

        throw ShareServiceError.noRoot
    }

    private func stopAccessing(_ root: URL, isAccessing: Bool) {
        guard isAccessing else { return }
        accessProvider.stopAccessing(root)
    }

    // MARK: - Path validation

    private func resolve(_ relativePath: String, within root: URL) throws -> URL {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.hasPrefix("/"), !trimmed.contains("\0") else {
            throw ShareServiceError.invalidPath
        }

        let components = trimmed.split(separator: "/", omittingEmptySubsequences: true)
        guard !components.contains("..") else {
            throw ShareServiceError.invalidPath
        }

        let rootStandardized = root.standardizedFileURL
        let candidate = trimmed.isEmpty
            ? rootStandardized
            : rootStandardized.appendingPathComponent(trimmed).standardizedFileURL

        guard isContained(candidate, in: rootStandardized) else {
            throw ShareServiceError.invalidPath
        }

        let resolvedCandidate = candidate.resolvingSymlinksInPath().standardizedFileURL
        let resolvedRoot = rootStandardized.resolvingSymlinksInPath().standardizedFileURL
        guard isContained(resolvedCandidate, in: resolvedRoot) else {
            throw ShareServiceError.invalidPath
        }

        return resolvedCandidate
    }

    private func isContained(_ url: URL, in root: URL) -> Bool {
        url.path == root.path || url.path.hasPrefix(root.path + "/")
    }

    private func relativePathString(for url: URL, root: URL) -> String {
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard path.hasPrefix(rootPath + "/") else { return url.lastPathComponent }
        return String(path.dropFirst(rootPath.count + 1))
    }
}
