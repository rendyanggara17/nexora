import Foundation

enum ClipboardKind: String, CaseIterable, Codable, Sendable {
    case text
    case richText
    case url
    case image
    case files
    case color

    var title: String {
        switch self {
        case .text: return "Text"
        case .richText: return "Rich Text"
        case .url: return "Link"
        case .image: return "Image"
        case .files: return "Files"
        case .color: return "Color"
        }
    }

    var systemImage: String {
        switch self {
        case .text: return "text.alignleft"
        case .richText: return "textformat"
        case .url: return "link"
        case .image: return "photo"
        case .files: return "doc.on.doc"
        case .color: return "paintpalette"
        }
    }
}
