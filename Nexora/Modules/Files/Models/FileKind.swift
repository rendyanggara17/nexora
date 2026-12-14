import Foundation
import UniformTypeIdentifiers

/// Coarse file category used for icons and grouping without exposing raw UTTypes
/// to the database or the UI.
enum FileKind: String, CaseIterable, Sendable {
    case folder
    case document
    case image
    case video
    case audio
    case archive
    case sourceCode
    case spreadsheet
    case presentation
    case other

    var title: String {
        switch self {
        case .folder: return "Folder"
        case .document: return "Document"
        case .image: return "Image"
        case .video: return "Video"
        case .audio: return "Audio"
        case .archive: return "Archive"
        case .sourceCode: return "Source"
        case .spreadsheet: return "Spreadsheet"
        case .presentation: return "Presentation"
        case .other: return "File"
        }
    }

    var systemImage: String {
        switch self {
        case .folder: return "folder"
        case .document: return "doc.text"
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "music.note"
        case .archive: return "archivebox"
        case .sourceCode: return "chevron.left.forwardslash.chevron.right"
        case .spreadsheet: return "tablecells"
        case .presentation: return "rectangle.on.rectangle"
        case .other: return "doc"
        }
    }

    static func resolve(contentType: UTType?, isDirectory: Bool) -> FileKind {
        if isDirectory {
            return .folder
        }

        guard let contentType else {
            return .other
        }

        if contentType.conforms(to: .image) { return .image }
        if contentType.conforms(to: .movie) || contentType.conforms(to: .video) { return .video }
        if contentType.conforms(to: .audio) { return .audio }
        if contentType.conforms(to: .archive) { return .archive }
        if contentType.conforms(to: .sourceCode) { return .sourceCode }
        if contentType.conforms(to: .spreadsheet) { return .spreadsheet }
        if contentType.conforms(to: .presentation) { return .presentation }
        if contentType.conforms(to: .pdf) || contentType.conforms(to: .text) { return .document }

        return .other
    }
}
