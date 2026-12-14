import Foundation

enum FileIndexError: LocalizedError {
    case unreadableRoot

    var errorDescription: String? {
        switch self {
        case .unreadableRoot:
            return "The selected folder could not be read. Check that it still exists and that access was granted."
        }
    }
}

/// Streams batches of indexed records from a folder.
///
/// Enumeration runs on a detached task and yields fixed-size batches so a large
/// Drive tree never has to be held in memory at once.
struct FileIndexer: Sendable {
    static let defaultBatchSize = 500

    let batchSize: Int
    private let metadataReader = FileMetadataReader()

    init(batchSize: Int = FileIndexer.defaultBatchSize) {
        self.batchSize = max(1, batchSize)
    }

    func scan(root: URL) -> AsyncThrowingStream<[IndexedFile], Error> {
        let batchSize = self.batchSize
        let metadataReader = self.metadataReader

        return AsyncThrowingStream { continuation in
            let task = Task.detached(priority: .utility) {
                do {
                    let fileManager = FileManager.default

                    guard let enumerator = fileManager.enumerator(
                        at: root,
                        includingPropertiesForKeys: FileMetadataReader.resourceKeys,
                        options: [.skipsHiddenFiles, .skipsPackageDescendants],
                        errorHandler: { _, _ in
                            // A single unreadable entry must not abort the scan.
                            true
                        }
                    ) else {
                        throw FileIndexError.unreadableRoot
                    }

                    var batch: [IndexedFile] = []
                    batch.reserveCapacity(batchSize)

                    while let url = enumerator.nextObject() as? URL {
                        try Task.checkCancellation()

                        guard let record = metadataReader.record(for: url, relativeTo: root) else {
                            continue
                        }

                        batch.append(record)

                        if batch.count >= batchSize {
                            continuation.yield(batch)
                            batch.removeAll(keepingCapacity: true)
                        }
                    }

                    if !batch.isEmpty {
                        continuation.yield(batch)
                    }

                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}
