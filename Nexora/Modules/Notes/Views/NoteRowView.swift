import SwiftUI

struct NoteRowView: View {
    let note: NoteSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(note.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)

                if note.syncStatus.needsAttention {
                    Image(systemName: note.statusSystemImage)
                        .font(.caption)
                        .foregroundStyle(note.statusColor)
                }
            }

            if !note.snippet.isEmpty {
                Text(note.snippet)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 6) {
                Text(note.displayFolder)
                    .lineLimit(1)

                Text("·")

                Text(note.rowTimestampDescription)
                    .lineLimit(1)
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
