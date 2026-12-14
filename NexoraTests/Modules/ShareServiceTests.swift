@testable import Nexora
import XCTest

final class ShareServiceTests: XCTestCase {
    private var root: URL!
    private var outside: URL!
    private var service: ShareService!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = try TestSupport.makeTemporaryDirectory()
        root = base.appendingPathComponent("Shared", isDirectory: true)
        outside = base.appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)

        try Data("hello".utf8).write(to: root.appendingPathComponent("hello.txt"))
        try Data("secret".utf8).write(to: outside.appendingPathComponent("secret.txt"))

        let docs = root.appendingPathComponent("Docs", isDirectory: true)
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        try Data("readme".utf8).write(to: docs.appendingPathComponent("readme.md"))
        try Data("hidden".utf8).write(to: root.appendingPathComponent(".hidden"))

        service = ShareService(rootURL: root, logger: TestLogger())
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
        try super.tearDownWithError()
    }

    func testListRootReturnsDirectoriesFirstAndHidesHiddenFiles() async throws {
        let entries = try await service.list(relativePath: "")

        XCTAssertEqual(entries.map(\.name), ["Docs", "hello.txt"])
        XCTAssertEqual(entries.first?.relativePath, "Docs")
        XCTAssertEqual(entries.first?.isDirectory, true)
        XCTAssertFalse(entries.contains { $0.name == ".hidden" })
        XCTAssertFalse(entries.contains { $0.relativePath.hasPrefix("/") })
    }

    func testListSubdirectoryUsesRelativePaths() async throws {
        let entries = try await service.list(relativePath: "Docs")

        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.relativePath, "Docs/readme.md")
        XCTAssertEqual(entries.first?.byteSize, 6)
    }

    func testDownloadReturnsFileURLAndSize() async throws {
        let result = try await service.file(relativePath: "hello.txt")

        XCTAssertEqual(result.size, 5)
        XCTAssertEqual(try String(contentsOf: result.url, encoding: .utf8), "hello")
    }

    func testOpenFileKeepsContentReadableUntilCleanup() async throws {
        let access = try await service.openFile(relativePath: "hello.txt")

        XCTAssertEqual(access.size, 5)
        XCTAssertEqual(try String(contentsOf: access.url, encoding: .utf8), "hello")
        access.cleanup()
        // Cleanup is idempotent so a disconnect race cannot double-release the
        // security-scoped access.
        access.cleanup()
    }

    func testUploadFromFileCopiesAndKeepsStagingOutOfTheShare() async throws {
        let staged = root.deletingLastPathComponent().appendingPathComponent("staged.bin")
        let payload = Data(repeating: 0x42, count: 64 * 1024)
        try payload.write(to: staged)

        let entry = try await service.upload(
            relativePath: "Docs/streamed.bin",
            fileURL: staged,
            overwrite: false
        )

        XCTAssertEqual(entry.relativePath, "Docs/streamed.bin")
        XCTAssertEqual(entry.byteSize, Int64(payload.count))
        XCTAssertEqual(
            try Data(contentsOf: root.appendingPathComponent("Docs/streamed.bin")),
            payload
        )

        let docs = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Docs").path)
        XCTAssertFalse(docs.contains { $0.hasPrefix(".nexora-upload-") })

        do {
            _ = try await service.upload(
                relativePath: "Docs/streamed.bin",
                fileURL: staged,
                overwrite: false
            )
            XCTFail("Expected alreadyExists")
        } catch let error as ShareServiceError {
            XCTAssertEqual(error, .alreadyExists)
        }
    }

    func testPathTraversalAndAbsolutePathsAreRejected() async throws {
        await assertInvalidPath("../Outside/secret.txt")
        await assertInvalidPath("Docs/../../Outside/secret.txt")
        await assertInvalidPath("/etc/passwd")
    }

    func testSymlinkEscapingRootIsRejected() async throws {
        let link = root.appendingPathComponent("escape.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside.appendingPathComponent("secret.txt"))

        await assertInvalidPath("escape.txt")
    }

    func testDirectoryDownloadAndMissingPathAreRejected() async throws {
        do {
            _ = try await service.file(relativePath: "Docs")
            XCTFail("Expected notAFile")
        } catch let error as ShareServiceError {
            XCTAssertEqual(error, .notAFile)
        }

        do {
            _ = try await service.file(relativePath: "missing.txt")
            XCTFail("Expected notFound")
        } catch let error as ShareServiceError {
            XCTAssertEqual(error, .notFound)
        }
    }

    func testDedicatedShareBookmarkWinsOverFilesRoot() async throws {
        let base = root.deletingLastPathComponent()
        let filesRoot = base.appendingPathComponent("FilesRoot", isDirectory: true)
        let dedicatedRoot = base.appendingPathComponent("DedicatedShare", isDirectory: true)
        try FileManager.default.createDirectory(at: filesRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dedicatedRoot, withIntermediateDirectories: true)
        try Data("files".utf8).write(to: filesRoot.appendingPathComponent("from-files.txt"))
        try Data("shared".utf8).write(to: dedicatedRoot.appendingPathComponent("from-share.txt"))

        let filesBookmark = Data("files-bookmark".utf8)
        let shareBookmark = Data("share-bookmark".utf8)
        let configuration = ConfigurationManager(store: InMemoryConfigurationStore())
        configuration.filesRootBookmarkData = filesBookmark
        configuration.shareRootBookmarkData = shareBookmark

        let provider = MappingBookmarkProvider(
            roots: [filesBookmark: filesRoot, shareBookmark: dedicatedRoot]
        )
        let dedicatedService = ShareService(
            configuration: configuration,
            accessProvider: provider,
            logger: TestLogger()
        )

        let entries = try await dedicatedService.list(relativePath: "")
        XCTAssertEqual(entries.map(\.name), ["from-share.txt"])
    }

    func testUploadWritesFileAndRequiresExplicitOverwrite() async throws {
        let entry = try await service.upload(
            relativePath: "Docs/uploaded.txt",
            data: Data("first".utf8),
            overwrite: false
        )
        XCTAssertEqual(entry.relativePath, "Docs/uploaded.txt")
        XCTAssertEqual(entry.byteSize, 5)
        XCTAssertEqual(
            try String(contentsOf: root.appendingPathComponent("Docs/uploaded.txt"), encoding: .utf8),
            "first"
        )

        do {
            _ = try await service.upload(
                relativePath: "Docs/uploaded.txt",
                data: Data("second".utf8),
                overwrite: false
            )
            XCTFail("Expected alreadyExists")
        } catch let error as ShareServiceError {
            XCTAssertEqual(error, .alreadyExists)
        }

        let replaced = try await service.upload(
            relativePath: "Docs/uploaded.txt",
            data: Data("replaced".utf8),
            overwrite: true
        )
        XCTAssertEqual(replaced.byteSize, 8)
    }

    func testUploadRejectsTraversalAndMissingParent() async throws {
        do {
            _ = try await service.upload(relativePath: "../escape.txt", data: Data("x".utf8), overwrite: false)
            XCTFail("Expected invalidPath")
        } catch let error as ShareServiceError {
            XCTAssertEqual(error, .invalidPath)
        }

        do {
            _ = try await service.upload(relativePath: "Missing/file.txt", data: Data("x".utf8), overwrite: false)
            XCTFail("Expected notFound")
        } catch let error as ShareServiceError {
            XCTAssertEqual(error, .notFound)
        }
    }

    func testRenameMovesFileAndRefusesExistingDestination() async throws {
        let entry = try await service.rename(from: "hello.txt", to: "Docs/greeting.txt")

        XCTAssertEqual(entry.relativePath, "Docs/greeting.txt")
        XCTAssertEqual(entry.name, "greeting.txt")
        XCTAssertFalse(entry.isDirectory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("hello.txt").path))
        XCTAssertEqual(
            try String(contentsOf: root.appendingPathComponent("Docs/greeting.txt"), encoding: .utf8),
            "hello"
        )

        do {
            _ = try await service.rename(from: "Docs/greeting.txt", to: "Docs/readme.md")
            XCTFail("Expected alreadyExists")
        } catch let error as ShareServiceError {
            XCTAssertEqual(error, .alreadyExists)
        }
    }

    func testRenameDirectoryAndRejectNestedDestination() async throws {
        let entry = try await service.rename(from: "Docs", to: "Archive")
        XCTAssertTrue(entry.isDirectory)
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent("Archive/readme.md").path
            )
        )

        do {
            _ = try await service.rename(from: "Archive", to: "Archive/Inner")
            XCTFail("Expected invalidPath")
        } catch let error as ShareServiceError {
            XCTAssertEqual(error, .invalidPath)
        }
    }

    func testDeleteFileAndEmptyDirectory() async throws {
        try await service.delete(relativePath: "hello.txt", recursive: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("hello.txt").path))

        try await service.delete(relativePath: "Docs/readme.md", recursive: false)
        try await service.delete(relativePath: "Docs", recursive: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Docs").path))
    }

    func testDeleteNonEmptyDirectoryRequiresRecursive() async throws {
        do {
            try await service.delete(relativePath: "Docs", recursive: false)
            XCTFail("Expected directoryNotEmpty")
        } catch let error as ShareServiceError {
            XCTAssertEqual(error, .directoryNotEmpty)
        }

        try await service.delete(relativePath: "Docs", recursive: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Docs").path))
    }

    func testDeleteRejectsRootAndTraversal() async throws {
        do {
            try await service.delete(relativePath: "", recursive: true)
            XCTFail("Expected invalidPath for root")
        } catch let error as ShareServiceError {
            XCTAssertEqual(error, .invalidPath)
        }

        do {
            try await service.delete(relativePath: "../Outside/secret.txt", recursive: true)
            XCTFail("Expected invalidPath for traversal")
        } catch let error as ShareServiceError {
            XCTAssertEqual(error, .invalidPath)
        }

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: outside.appendingPathComponent("secret.txt").path)
        )
    }

    func testDeleteCannotRemoveSymlinkedRoot() async throws {
        let base = root.deletingLastPathComponent()
        let real = base.appendingPathComponent("RealRoot", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: real.appendingPathComponent("keep.txt"))

        let alias = base.appendingPathComponent("AliasRoot")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
        let aliasService = ShareService(rootURL: alias, logger: TestLogger())

        do {
            try await aliasService.delete(relativePath: "", recursive: true)
            XCTFail("Expected invalidPath for symlinked root")
        } catch let error as ShareServiceError {
            XCTAssertEqual(error, .invalidPath)
        }

        do {
            _ = try await aliasService.rename(from: "", to: "Moved")
            XCTFail("Expected invalidPath when renaming the root")
        } catch let error as ShareServiceError {
            XCTAssertEqual(error, .invalidPath)
        }

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: real.appendingPathComponent("keep.txt").path)
        )
    }

    func testDisabledSharingRejectsListingEvenWithBookmark() async throws {
        let bookmark = Data("share-bookmark".utf8)
        let configuration = ConfigurationManager(store: InMemoryConfigurationStore())
        configuration.shareRootBookmarkData = bookmark
        configuration.isShareEnabled = false

        let provider = MappingBookmarkProvider(roots: [bookmark: root])
        let disabledService = ShareService(
            configuration: configuration,
            accessProvider: provider,
            logger: TestLogger()
        )

        do {
            _ = try await disabledService.list(relativePath: "")
            XCTFail("Expected sharingDisabled")
        } catch let error as ShareServiceError {
            XCTAssertEqual(error, .sharingDisabled)
        }
    }

    func testFolderRulesRestrictListDownloadUploadAndManage() async throws {
        let privateDir = root.appendingPathComponent("Docs/Private", isDirectory: true)
        try FileManager.default.createDirectory(at: privateDir, withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: privateDir.appendingPathComponent("secret.txt"))

        let bookmark = Data("policy-bookmark".utf8)
        let configuration = ConfigurationManager(store: InMemoryConfigurationStore())
        configuration.shareRootBookmarkData = bookmark
        configuration.shareAccessPolicy = ShareAccessPolicy(rules: [
            ShareFolderRule(path: "Docs", canRead: true, canUpload: false, canManage: false),
            ShareFolderRule(path: "Docs/Private", canRead: false, canUpload: false, canManage: false)
        ])

        let provider = MappingBookmarkProvider(roots: [bookmark: root])
        let restricted = ShareService(
            configuration: configuration,
            accessProvider: provider,
            logger: TestLogger()
        )

        let rootEntries = try await restricted.list(relativePath: "")
        XCTAssertTrue(rootEntries.contains { $0.name == "hello.txt" })
        XCTAssertTrue(rootEntries.contains { $0.name == "Docs" })

        let docsEntries = try await restricted.list(relativePath: "Docs")
        XCTAssertTrue(docsEntries.contains { $0.name == "readme.md" })
        XCTAssertFalse(docsEntries.contains { $0.name == "Private" })

        let readme = try await restricted.file(relativePath: "Docs/readme.md")
        XCTAssertEqual(try String(contentsOf: readme.url, encoding: .utf8), "readme")

        await assertPermissionDenied {
            _ = try await restricted.file(relativePath: "Docs/Private/secret.txt")
        }
        await assertPermissionDenied {
            _ = try await restricted.upload(
                relativePath: "Docs/new.txt",
                data: Data("x".utf8),
                overwrite: false
            )
        }
        await assertPermissionDenied {
            _ = try await restricted.rename(from: "Docs/readme.md", to: "Docs/moved.md")
        }
        await assertPermissionDenied {
            try await restricted.delete(relativePath: "Docs/readme.md", recursive: false)
        }

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: root.appendingPathComponent("Docs/readme.md").path)
        )
    }

    private func assertPermissionDenied(_ operation: () async throws -> Void) async {
        do {
            try await operation()
            XCTFail("Expected permissionDenied")
        } catch let error as ShareServiceError {
            XCTAssertEqual(error, .permissionDenied)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    private func assertInvalidPath(_ path: String) async {
        do {
            _ = try await service.file(relativePath: path)
            XCTFail("Expected invalidPath for \(path)")
        } catch let error as ShareServiceError {
            XCTAssertEqual(error, .invalidPath, "Expected invalidPath for \(path)")
        } catch {
            XCTFail("Unexpected error for \(path): \(error)")
        }
    }
}

private final class MappingBookmarkProvider: FilesRootAccessProviding, @unchecked Sendable {
    private let roots: [Data: URL]

    init(roots: [Data: URL]) {
        self.roots = roots
    }

    func makeBookmark(for url: URL) throws -> Data {
        Data(url.path.utf8)
    }

    func resolveBookmark(_ data: Data) throws -> (url: URL, isStale: Bool) {
        guard let url = roots[data] else {
            throw NSError(domain: "MappingBookmarkProvider", code: 1)
        }
        return (url, false)
    }

    @discardableResult
    func startAccessing(_ url: URL) -> Bool {
        true
    }

    func stopAccessing(_ url: URL) {}
}
