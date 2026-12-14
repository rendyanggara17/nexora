import Foundation

/// A removed clipboard record.
///
/// Cleanup only needs the attachment name, so deletion never loads note-sized
/// text or rich-text blobs back into memory just to remove files.
struct ClipboardDeletedItem: Identifiable, Equatable, Sendable {
    let id: UUID
    let attachmentFileName: String?
}

/// A single clipboard history record.
///
/// Images live in local attachment storage and only the file name is kept here.
struct ClipboardItem: Identifiable, Equatable, Sendable {
    let id: UUID
    var kind: ClipboardKind
    var text: String?
    var richTextRTF: Data?
    var filePaths: [String]
    var colorHex: String?
    var attachmentFileName: String?
    var byteSize: Int
    var sourceAppName: String?
    var sourceAppBundleID: String?
    var createdAt: Date
    var isPinned: Bool

    init(
        id: UUID = UUID(),
        kind: ClipboardKind,
        text: String? = nil,
        richTextRTF: Data? = nil,
        filePaths: [String] = [],
        colorHex: String? = nil,
        attachmentFileName: String? = nil,
        byteSize: Int = 0,
        sourceAppName: String? = nil,
        sourceAppBundleID: String? = nil,
        createdAt: Date = Date(),
        isPinned: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.richTextRTF = richTextRTF
        self.filePaths = filePaths
        self.colorHex = colorHex
        self.attachmentFileName = attachmentFileName
        self.byteSize = byteSize
        self.sourceAppName = sourceAppName
        self.sourceAppBundleID = sourceAppBundleID
        self.createdAt = createdAt
        self.isPinned = isPinned
    }
}
