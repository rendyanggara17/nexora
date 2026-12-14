import Foundation

extension ClipboardItem {
    var displayTitle: String {
        switch kind {
        case .text, .richText, .url:
            return firstLine ?? kind.title
        case .image:
            return "Image"
        case .files:
            return filePaths.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Files"
        case .color:
            return colorHex ?? kind.title
        }
    }

    var displayDetail: String {
        switch kind {
        case .files:
            return filePaths.count == 1 ? "1 file" : "\(filePaths.count) files"
        default:
            return kind.title
        }
    }

    var relativeTimestamp: String {
        createdAt.formatted(.relative(presentation: .named))
    }

    private var firstLine: String? {
        guard let text else { return nil }
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }
}
