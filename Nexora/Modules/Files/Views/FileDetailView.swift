import SwiftUI

struct FileDetailView: View {
    let file: IndexedFile?
    let url: URL?
    let onOpen: (IndexedFile) -> Void
    let onReveal: (IndexedFile) -> Void
    let onCopyPath: (IndexedFile) -> Void
    let onToggleFavorite: (IndexedFile) -> Void

    var body: some View {
        Group {
            if let file {
                content(file)
            } else {
                ContentUnavailableView {
                    Label("Select a file", systemImage: "doc.text.magnifyingglass")
                } description: {
                    Text("Choose an entry to inspect its metadata.")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func content(_ file: IndexedFile) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(file)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !file.isDirectory {
                        previewSection(file)
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        detailRow("Kind", value: file.typeDescription)
                        detailRow("Size", value: file.sizeDescription)
                        detailRow("Modified", value: file.modifiedDescription)
                        detailRow("Location", value: file.location)
                        detailRow("Availability", value: file.availability.title)
                        detailRow("Offline policy", value: file.offlinePolicy.title)
                        if let mimeType = file.mimeType {
                            detailRow("MIME type", value: mimeType)
                        }
                        detailRow(
                            "Indexed",
                            value: file.indexedAt.formatted(date: .abbreviated, time: .shortened)
                        )
                    }
                }
                .padding(18)
            }

            Divider()
            actions(file)
        }
    }

    private func header(_ file: IndexedFile) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: file.kind.systemImage)
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: 40, height: 40)
                .background(
                    .quaternary.opacity(0.4),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(file.name)
                    .font(.headline)
                    .lineLimit(2)
                    .textSelection(.enabled)

                Text("\(file.section.title) · \(file.availability.title)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            Button {
                onToggleFavorite(file)
            } label: {
                Image(systemName: file.isFavorite ? "star.fill" : "star")
                    .foregroundStyle(file.isFavorite ? .yellow : .secondary)
            }
            .buttonStyle(.borderless)
            .help(file.isFavorite ? "Remove from favorites" : "Add to favorites")
        }
        .padding(18)
    }

    @ViewBuilder
    private func previewSection(_ file: IndexedFile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Preview")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                if file.availability == .cloud {
                    Text("cloud")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Spacer(minLength: 0)
            }

            if let url, FileManager.default.fileExists(atPath: url.path) {
                FileQuickLookPreview(url: url)
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(.quaternary, lineWidth: 1)
                    }
            } else {
                ContentUnavailableView {
                    Label("Preview unavailable", systemImage: "icloud.slash")
                } description: {
                    Text("Download this file in Google Drive, then select it again.")
                }
                .frame(maxWidth: .infinity)
                .frame(height: 180)
                .background(
                    .quaternary.opacity(0.35),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
            }
        }
    }

    private func detailRow(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)

            Text(value)
                .font(.callout)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func actions(_ file: IndexedFile) -> some View {
        HStack(spacing: 10) {
            Button {
                onOpen(file)
            } label: {
                Label("Open", systemImage: "arrow.up.right.square")
            }
            .buttonStyle(.borderedProminent)

            Button {
                onReveal(file)
            } label: {
                Label("Reveal", systemImage: "folder")
            }

            Button {
                onCopyPath(file)
            } label: {
                Label("Copy Path", systemImage: "doc.on.doc")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }
}
