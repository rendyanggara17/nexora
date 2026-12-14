import Foundation

/// Stores clipboard image attachments on disk, separate from SQLite metadata.
final class ClipboardAttachmentStore {
    let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? AppDirectories.clipboardAttachmentsDirectory()
    }

    func savePNG(_ data: Data, id: UUID = UUID()) throws -> String {
        try ensureDirectory()

        let fileName = "\(id.uuidString).png"
        try data.write(to: url(for: fileName), options: .atomic)
        return fileName
    }

    func url(for fileName: String) -> URL {
        // Only the last path component is used, preventing path traversal.
        directory.appendingPathComponent((fileName as NSString).lastPathComponent, isDirectory: false)
    }

    func loadData(fileName: String) -> Data? {
        try? Data(contentsOf: url(for: fileName))
    }

    func delete(fileName: String) throws {
        let fileURL = url(for: fileName)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try FileManager.default.removeItem(at: fileURL)
    }

    func deleteAll() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    private func ensureDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}
