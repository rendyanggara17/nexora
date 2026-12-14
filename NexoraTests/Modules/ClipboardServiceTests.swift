@testable import Nexora
import AppKit
import XCTest

@MainActor
final class ClipboardServiceTests: XCTestCase {
    private var directory: URL!
    private var attachmentDirectory: URL!
    private var database: DatabaseManager!
    private var pasteboard: NSPasteboard!
    private var configuration: ConfigurationManager!
    private var service: ClipboardService!

    override func setUp() async throws {
        try await super.setUp()

        directory = try TestSupport.makeTemporaryDirectory()
        attachmentDirectory = directory.appendingPathComponent("Attachments", isDirectory: true)
        pasteboard = NSPasteboard(name: NSPasteboard.Name("NexoraTests-\(UUID().uuidString)"))
        pasteboard.clearContents()
        configuration = ConfigurationManager(store: InMemoryConfigurationStore())

        database = DatabaseManager(
            databaseURL: directory.appendingPathComponent("test.sqlite"),
            migrations: DatabaseMigrations.all,
            logger: TestLogger()
        )
        try await database.initialize()

        service = ClipboardService(
            logger: TestLogger(),
            database: database,
            configuration: configuration,
            attachmentStore: ClipboardAttachmentStore(directory: attachmentDirectory),
            pasteboard: pasteboard,
            skipOwnApplication: false
        )
    }

    override func tearDown() async throws {
        service.stop()
        await database.close()
        pasteboard.releaseGlobally()

        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }

        try await super.tearDown()
    }

    func testCapturesPasteboardChanges() async throws {
        try await service.start()

        pasteboard.clearContents()
        pasteboard.setString("service-capture", forType: .string)

        await waitUntil { !self.service.items.isEmpty }

        XCTAssertEqual(service.items.first?.text, "service-capture")
        XCTAssertEqual(service.items.first?.kind, .text)
    }

    func testPausedCaptureIgnoresNewContent() async throws {
        try await service.start()
        service.setPaused(true)

        pasteboard.clearContents()
        pasteboard.setString("ignored-while-paused", forType: .string)

        try await Task.sleep(nanoseconds: 1_200_000_000)

        XCTAssertTrue(service.items.isEmpty)
        XCTAssertTrue(service.isPaused)
    }

    func testSearchFiltersCapturedItems() async throws {
        try await service.start()

        pasteboard.clearContents()
        pasteboard.setString("alpha entry", forType: .string)
        await waitUntil { self.service.items.count == 1 }

        pasteboard.clearContents()
        pasteboard.setString("beta entry", forType: .string)
        await waitUntil { self.service.items.count == 2 }

        await service.updateSearch("alpha")

        XCTAssertEqual(service.items.map(\.text), ["alpha entry"])
    }

    func testPinDeleteAndClearHistory() async throws {
        try await service.start()

        pasteboard.clearContents()
        pasteboard.setString("pin-me", forType: .string)
        await waitUntil { self.service.items.count == 1 }

        let item = try XCTUnwrap(service.items.first)
        await service.togglePin(item)
        XCTAssertEqual(service.items.first?.isPinned, true)

        let pinnedItem = try XCTUnwrap(service.items.first)
        await service.delete(pinnedItem)
        XCTAssertTrue(service.items.isEmpty)

        pasteboard.clearContents()
        pasteboard.setString("clear-me", forType: .string)
        await waitUntil { self.service.items.count == 1 }

        await service.clearHistory()
        XCTAssertTrue(service.items.isEmpty)

        let remaining = try await ClipboardRepository(database: database).count()
        XCTAssertEqual(remaining, 0)
    }

    func testRichTextCopyLoadsBodyOnDemand() async throws {
        let repository = ClipboardRepository(database: database)
        let rtf = "{\\rtf1\\ansi Hydrated}".data(using: .utf8)
        try await repository.insert(
            ClipboardItem(kind: .richText, text: "Hydrated", richTextRTF: rtf)
        )

        await service.reload()
        let listed = try XCTUnwrap(service.items.first)
        XCTAssertNil(listed.richTextRTF, "The history list must not retain rich-text blobs")

        await service.copyToPasteboard(listed)

        XCTAssertNil(service.lastErrorMessage)
        XCTAssertEqual(pasteboard.data(forType: .rtf), rtf)
        XCTAssertEqual(pasteboard.string(forType: .string), "Hydrated")
    }

    func testLANReadHydratesOneItemAndCopiesWithoutTouchingNativeList() async throws {
        let repository = ClipboardRepository(database: database)
        let richID = UUID()
        let textID = UUID()
        let rtf = "{\\rtf1\\ansi LAN}".data(using: .utf8)
        try await repository.insert(
            ClipboardItem(id: richID, kind: .richText, text: "LAN rich", richTextRTF: rtf)
        )
        try await repository.insert(
            ClipboardItem(id: textID, kind: .text, text: "LAN plain")
        )

        let listed = await service.itemsForLAN(limit: 10, search: "")
        XCTAssertEqual(listed.count, 2)
        XCTAssertTrue(service.items.isEmpty, "LAN reads must not change the native list")

        let hydrated = await service.itemForLAN(id: richID)
        XCTAssertEqual(hydrated?.richTextRTF, rtf)

        let copied = await service.copyToPasteboardFromLAN(id: textID)
        XCTAssertTrue(copied)
        XCTAssertEqual(pasteboard.string(forType: .string), "LAN plain")
        XCTAssertNil(service.lastErrorMessage)

        let missing = await service.copyToPasteboardFromLAN(id: UUID())
        XCTAssertFalse(missing)
    }

    // MARK: - Helpers

    private func waitUntil(
        timeout: TimeInterval = 4,
        _ condition: @escaping () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)

        while Date() < deadline {
            if condition() {
                return
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}
