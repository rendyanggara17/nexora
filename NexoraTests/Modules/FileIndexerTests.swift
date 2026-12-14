@testable import Nexora
import XCTest

final class FileIndexerTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()

        root = try TestSupport.makeTemporaryDirectory()
        let fileManager = FileManager.default

        try fileManager.createDirectory(
            at: root.appendingPathComponent("Shared/Documents", isDirectory: true),
            withIntermediateDirectories: true
        )
        try fileManager.createDirectory(
            at: root.appendingPathComponent("Personal/Work", isDirectory: true),
            withIntermediateDirectories: true
        )
        try fileManager.createDirectory(
            at: root.appendingPathComponent("Devices/iPhone", isDirectory: true),
            withIntermediateDirectories: true
        )
        try fileManager.createDirectory(
            at: root.appendingPathComponent("Loose", isDirectory: true),
            withIntermediateDirectories: true
        )
        try fileManager.createDirectory(
            at: root.appendingPathComponent(".hidden", isDirectory: true),
            withIntermediateDirectories: true
        )

        try Data("%PDF-1.4 test".utf8).write(to: root.appendingPathComponent("Shared/Documents/report.pdf"))
        try Data("# plan".utf8).write(to: root.appendingPathComponent("Personal/Work/plan.md"))
        try Data([0xFF, 0xD8, 0xFF]).write(to: root.appendingPathComponent("Devices/iPhone/photo.jpg"))
        try Data("notes".utf8).write(to: root.appendingPathComponent("Loose/notes.txt"))
        try Data("secret".utf8).write(to: root.appendingPathComponent(".hidden/secret.txt"))

        try? fileManager.createSymbolicLink(
            at: root.appendingPathComponent("Loose/link.txt"),
            withDestinationURL: root.appendingPathComponent("Loose/notes.txt")
        )
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
        try super.tearDownWithError()
    }

    func testScanCollectsMetadataInBoundedBatches() async throws {
        let indexer = FileIndexer(batchSize: 2)

        var records: [IndexedFile] = []
        var batchSizes: [Int] = []

        for try await batch in indexer.scan(root: root) {
            batchSizes.append(batch.count)
            records.append(contentsOf: batch)
        }

        XCTAssertFalse(batchSizes.isEmpty)
        XCTAssertTrue(batchSizes.allSatisfy { $0 <= 2 })

        // Four top-level directories, three nested directories, four files and
        // a symlink that must be skipped. Hidden entries are not indexed.
        XCTAssertEqual(records.count, 11)
        XCTAssertFalse(records.contains(where: { $0.relativePath.contains(".hidden") }))
        XCTAssertFalse(records.contains(where: { $0.name == "link.txt" }))
    }

    func testRecordMetadataForDocument() async throws {
        let indexer = FileIndexer(batchSize: 50)
        let records = try await collect(indexer)

        let report = try XCTUnwrap(records.first(where: { $0.relativePath == "Shared/Documents/report.pdf" }))
        XCTAssertEqual(report.kind, .document)
        XCTAssertEqual(report.mimeType, "application/pdf")
        XCTAssertEqual(report.section, .shared)
        XCTAssertEqual(report.offlinePolicy, .alwaysOffline)
        XCTAssertEqual(report.byteSize, Int64(Data("%PDF-1.4 test".utf8).count))
        XCTAssertFalse(report.isDirectory)
        XCTAssertEqual(report.availability, .local)
        XCTAssertNotEqual(report.modifiedAt, .distantPast)
    }

    func testRecordMetadataForImageAndFolder() async throws {
        let indexer = FileIndexer(batchSize: 50)
        let records = try await collect(indexer)

        let photo = try XCTUnwrap(records.first(where: { $0.relativePath == "Devices/iPhone/photo.jpg" }))
        XCTAssertEqual(photo.kind, .image)
        XCTAssertEqual(photo.section, .devices)
        XCTAssertEqual(photo.offlinePolicy, .onDemand)

        let documents = try XCTUnwrap(records.first(where: { $0.relativePath == "Shared/Documents" }))
        XCTAssertTrue(documents.isDirectory)
        XCTAssertEqual(documents.kind, .folder)
        XCTAssertEqual(documents.availability, .unknown)
    }

    func testRelativePathRejectsURLsOutsideRoot() {
        let outside = URL(fileURLWithPath: "/tmp/outside.txt")
        XCTAssertEqual(FileMetadataReader.relativePath(of: outside, from: root), "")
    }

    // MARK: - Helpers

    private func collect(_ indexer: FileIndexer) async throws -> [IndexedFile] {
        var records: [IndexedFile] = []
        for try await batch in indexer.scan(root: root) {
            records.append(contentsOf: batch)
        }
        return records
    }
}
