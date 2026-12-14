import AppKit
import SwiftUI

struct ClipboardPreviewView: View {
    let item: ClipboardItem?
    let attachmentURL: URL?
    let isCopied: Bool
    let onCopy: (ClipboardItem) -> Void
    let onTogglePin: (ClipboardItem) -> Void
    let onDelete: (ClipboardItem) -> Void

    var body: some View {
        Group {
            if let item {
                VStack(alignment: .leading, spacing: 0) {
                    header(for: item)
                    Divider()
                    ScrollView {
                        content(for: item)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(20)
                    }
                    Divider()
                    actions(for: item)
                }
            } else {
                ContentUnavailableView {
                    Label("Select an item", systemImage: "doc.on.clipboard")
                } description: {
                    Text("Choose a clipboard record to preview its contents.")
                }
            }
        }
    }

    private func header(for item: ClipboardItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label(item.kind.title, systemImage: item.kind.systemImage)
                .font(.headline)

            Spacer()

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .foregroundStyle(.orange)
            }

            Text(item.createdAt.formatted(date: .abbreviated, time: .shortened))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private func content(for item: ClipboardItem) -> some View {
        switch item.kind {
        case .text, .richText:
            Text(item.text ?? "")
                .font(.body)
                .textSelection(.enabled)

        case .url:
            VStack(alignment: .leading, spacing: 10) {
                Text(item.text ?? "")
                    .textSelection(.enabled)

                if let text = item.text, let url = URL(string: text) {
                    Link("Open Link", destination: url)
                }
            }

        case .image:
            if let attachmentURL {
                ClipboardImagePreview(url: attachmentURL)
            } else {
                Text("Attachment unavailable.")
                    .foregroundStyle(.secondary)
            }

        case .files:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(item.filePaths, id: \.self) { path in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "doc")
                            .foregroundStyle(.secondary)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(URL(fileURLWithPath: path).lastPathComponent)
                                .lineLimit(1)

                            Text(path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                    }
                }
            }

        case .color:
            VStack(alignment: .leading, spacing: 10) {
                if let hex = item.colorHex, let color = NSColor(hexString: hex) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: color))
                        .frame(height: 120)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(.quaternary, lineWidth: 1)
                        )
                }

                Text(item.colorHex ?? "")
                    .font(.body.monospaced())
                    .textSelection(.enabled)
            }
        }
    }

    private func actions(for item: ClipboardItem) -> some View {
        HStack(spacing: 12) {
            Button {
                onCopy(item)
            } label: {
                Label(
                    isCopied ? "Copied" : "Copy",
                    systemImage: isCopied ? "checkmark" : "doc.on.doc"
                )
            }
            .buttonStyle(.borderedProminent)

            Button {
                onTogglePin(item)
            } label: {
                Label(
                    item.isPinned ? "Unpin" : "Pin",
                    systemImage: item.isPinned ? "pin.slash" : "pin"
                )
            }

            Spacer()

            Button(role: .destructive) {
                onDelete(item)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

private struct ClipboardImagePreview: View {
    let url: URL

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .task(id: url) {
            image = NSImage(contentsOf: url)
        }
    }
}

private extension NSColor {
    convenience init?(hexString: String) {
        var hex = hexString.trimmingCharacters(in: .whitespacesAndNewlines)

        if hex.hasPrefix("#") {
            hex.removeFirst()
        }

        guard hex.count == 6, let value = UInt32(hex, radix: 16) else {
            return nil
        }

        let red = CGFloat((value >> 16) & 0xFF) / 255
        let green = CGFloat((value >> 8) & 0xFF) / 255
        let blue = CGFloat(value & 0xFF) / 255

        self.init(srgbRed: red, green: green, blue: blue, alpha: 1)
    }
}
