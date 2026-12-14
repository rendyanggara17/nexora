@testable import Nexora
import AppKit
import XCTest

@MainActor
final class ClipboardPasteServiceTests: XCTestCase {
    private var directory: URL!
    private var attachmentStore: ClipboardAttachmentStore!
    private var pasteboard: NSPasteboard!
    private var service: ClipboardPasteService!

    override func setUpWithError() throws {
        try super.setUpWithError()

        directory = try TestSupport.makeTemporaryDirectory()
        attachmentStore = ClipboardAttachmentStore(directory: directory)
        pasteboard = NSPasteboard(name: NSPasteboard.Name("NexoraTests-\(UUID().uuidString)"))
        service = ClipboardPasteService(attachmentStore: attachmentStore)
    }

    override func tearDownWithError() throws {
        pasteboard.releaseGlobally()

        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }

        try super.tearDownWithError()
    }

    func testCopiesText() throws {
        let item = ClipboardItem(kind: .text, text: "copy me")

        try service.copyToPasteboard(item, pasteboard: pasteboard)

        XCTAssertEqual(pasteboard.string(forType: .string), "copy me")
    }

    func testCopiesRichText() throws {
        let rtf = "{\\rtf1\\ansi Rich}".data(using: .utf8)!
        let item = ClipboardItem(kind: .richText, text: "Rich", richTextRTF: rtf)

        try service.copyToPasteboard(item, pasteboard: pasteboard)

        XCTAssertEqual(pasteboard.string(forType: .string), "Rich")
        XCTAssertEqual(pasteboard.data(forType: .rtf), rtf)
    }

    func testCopiesImageAttachment() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let fileName = try attachmentStore.savePNG(png)
        let item = ClipboardItem(kind: .image, attachmentFileName: fileName)

        try service.copyToPasteboard(item, pasteboard: pasteboard)

        XCTAssertEqual(pasteboard.data(forType: .png), png)
    }

    func testMissingImageAttachmentThrows() {
        let item = ClipboardItem(kind: .image, attachmentFileName: "missing.png")

        XCTAssertThrowsError(try service.copyToPasteboard(item, pasteboard: pasteboard)) { error in
            guard let pasteError = error as? ClipboardPasteError,
                  case .missingAttachment = pasteError else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testCopiesFileReferences() throws {
        let url = URL(fileURLWithPath: "/tmp/reference.txt")
        let item = ClipboardItem(kind: .files, filePaths: [url.path])

        try service.copyToPasteboard(item, pasteboard: pasteboard)

        let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL]
        XCTAssertEqual(urls?.map(\.path), [url.path])
    }
}
