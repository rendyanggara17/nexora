@testable import Nexora
import AppKit
import XCTest

final class ClipboardCaptureServiceTests: XCTestCase {
    private var directory: URL!
    private var attachmentStore: ClipboardAttachmentStore!
    private var pasteboard: NSPasteboard!
    private var service: ClipboardCaptureService!

    override func setUpWithError() throws {
        try super.setUpWithError()

        directory = try TestSupport.makeTemporaryDirectory()
        attachmentStore = ClipboardAttachmentStore(directory: directory)
        pasteboard = NSPasteboard(name: NSPasteboard.Name("NexoraTests-\(UUID().uuidString)"))
        pasteboard.clearContents()
        service = ClipboardCaptureService(
            pasteboard: pasteboard,
            attachmentStore: attachmentStore,
            logger: TestLogger()
        )
    }

    override func tearDownWithError() throws {
        pasteboard.releaseGlobally()

        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }

        try super.tearDownWithError()
    }

    func testCapturesPlainText() throws {
        pasteboard.setString("hello world", forType: .string)

        let item = try XCTUnwrap(service.capture())

        XCTAssertEqual(item.kind, .text)
        XCTAssertEqual(item.text, "hello world")
    }

    func testCapturesURL() throws {
        pasteboard.setString("https://example.com/path", forType: .string)

        let item = try XCTUnwrap(service.capture())

        XCTAssertEqual(item.kind, .url)
        XCTAssertEqual(item.text, "https://example.com/path")
    }

    func testCapturesRichTextWithRTF() throws {
        let rtf = "{\\rtf1\\ansi Hello}".data(using: .utf8)!
        pasteboard.setString("Hello", forType: .string)
        pasteboard.setData(rtf, forType: .rtf)

        let item = try XCTUnwrap(service.capture())

        XCTAssertEqual(item.kind, .richText)
        XCTAssertEqual(item.richTextRTF, rtf)
    }

    func testCapturesImageAsAttachment() throws {
        let png = try XCTUnwrap(
            Data(
                base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
            )
        )
        pasteboard.setData(png, forType: .png)

        let item = try XCTUnwrap(service.capture())

        XCTAssertEqual(item.kind, .image)
        let fileName = try XCTUnwrap(item.attachmentFileName)
        XCTAssertEqual(attachmentStore.loadData(fileName: fileName), png)
        XCTAssertEqual(item.byteSize, png.count)
    }

    func testCapturesFileReferences() throws {
        let first = URL(fileURLWithPath: "/tmp/first.txt")
        let second = URL(fileURLWithPath: "/tmp/second.txt")
        pasteboard.writeObjects([first as NSURL, second as NSURL])

        let item = try XCTUnwrap(service.capture())

        XCTAssertEqual(item.kind, .files)
        XCTAssertEqual(item.filePaths, [first.path, second.path])
    }

    func testReturnsNilForUnsupportedContent() {
        pasteboard.clearContents()
        XCTAssertNil(service.capture())
    }

    func testSkipsConcealedContent() {
        pasteboard.setString("nxr_secret", forType: .string)
        pasteboard.setString("", forType: ClipboardCaptureService.concealedType)

        XCTAssertNil(service.capture())
    }

    func testSkipsTransientContent() {
        pasteboard.setString("temporary", forType: .string)
        pasteboard.setString("", forType: ClipboardCaptureService.transientType)

        XCTAssertNil(service.capture())
    }

    func testURLDetectionRequiresSupportedScheme() {
        XCTAssertTrue(ClipboardCaptureService.isSupportedURLString("https://nexora.local"))
        XCTAssertTrue(ClipboardCaptureService.isSupportedURLString("mailto:user@example.com"))
        XCTAssertFalse(ClipboardCaptureService.isSupportedURLString("plain text"))
        XCTAssertFalse(ClipboardCaptureService.isSupportedURLString("https://example.com with space"))
        XCTAssertFalse(ClipboardCaptureService.isSupportedURLString("javascript:alert(1)"))
    }

    func testHexStringConversion() {
        let color = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        XCTAssertEqual(ClipboardCaptureService.hexString(from: color), "#FF0000")
    }
}
