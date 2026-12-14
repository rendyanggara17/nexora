import AppKit

enum ClipboardPasteError: LocalizedError {
    case failed
    case missingAttachment

    var errorDescription: String? {
        switch self {
        case .failed:
            return "The item could not be written to the clipboard."
        case .missingAttachment:
            return "The stored attachment for this item is no longer available."
        }
    }
}

/// Writes a history record back to the pasteboard.
///
/// Phase 2 intentionally does not synthesize Cmd+V; that would require
/// Accessibility permission. Copying to the pasteboard is the supported action.
@MainActor
final class ClipboardPasteService {
    private let attachmentStore: ClipboardAttachmentStore

    init(attachmentStore: ClipboardAttachmentStore) {
        self.attachmentStore = attachmentStore
    }

    func copyToPasteboard(_ item: ClipboardItem, pasteboard: NSPasteboard = .general) throws {
        pasteboard.clearContents()

        switch item.kind {
        case .text:
            pasteboard.setString(item.text ?? "", forType: .string)

        case .url:
            if let text = item.text {
                pasteboard.setString(text, forType: .string)
                pasteboard.setString(text, forType: .URL)
            }

        case .richText:
            if let text = item.text {
                pasteboard.setString(text, forType: .string)
            }
            if let rtf = item.richTextRTF {
                pasteboard.setData(rtf, forType: .rtf)
            }

        case .image:
            guard let fileName = item.attachmentFileName,
                  let data = attachmentStore.loadData(fileName: fileName) else {
                throw ClipboardPasteError.missingAttachment
            }
            guard pasteboard.setData(data, forType: .png) else {
                throw ClipboardPasteError.failed
            }

        case .files:
            let urls = item.filePaths.map { URL(fileURLWithPath: $0) as NSURL }
            guard pasteboard.writeObjects(urls) else {
                throw ClipboardPasteError.failed
            }

        case .color:
            if let hex = item.colorHex {
                pasteboard.setString(hex, forType: .string)
            }
        }
    }
}
