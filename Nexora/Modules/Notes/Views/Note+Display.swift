import SwiftUI

extension NoteSummary {
    var displayFolder: String {
        folderName ?? "Notes"
    }

    var modifiedDescription: String {
        modifiedAt.formatted(date: .abbreviated, time: .shortened)
    }

    /// Compact timestamp used under a row inside a dated section, matching the
    /// Apple Notes pattern: time for today, "Yesterday" for yesterday, the
    /// weekday for the last week, then a short date.
    var rowTimestampDescription: String {
        let calendar = Calendar.current
        let now = Date()

        if calendar.isDateInToday(modifiedAt) {
            return modifiedAt.formatted(date: .omitted, time: .shortened)
        }

        if calendar.isDateInYesterday(modifiedAt) {
            return "Yesterday"
        }

        let daysAgo = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: modifiedAt),
            to: calendar.startOfDay(for: now)
        ).day ?? 0

        if (2...7).contains(daysAgo) {
            return modifiedAt.formatted(.dateTime.weekday(.wide))
        }

        if calendar.component(.year, from: modifiedAt) == calendar.component(.year, from: now) {
            return modifiedAt.formatted(.dateTime.month(.abbreviated).day())
        }

        return modifiedAt.formatted(.dateTime.year().month(.abbreviated).day())
    }

    var statusColor: Color {
        switch syncStatus {
        case .synced: return .green
        case .localModified: return .blue
        case .conflict: return .orange
        }
    }

    var statusSystemImage: String {
        switch syncStatus {
        case .synced: return "checkmark.circle.fill"
        case .localModified: return "square.and.pencil"
        case .conflict: return "exclamationmark.triangle.fill"
        }
    }
}

extension Note {
    var snippet: String {
        NoteContentTransformer.snippet(fromPlainText: plainText)
    }

    var displayFolder: String {
        folderName ?? "Notes"
    }

    var modifiedDescription: String {
        modifiedAt.formatted(date: .abbreviated, time: .shortened)
    }

    var lastSyncedDescription: String? {
        lastSyncedAt?.formatted(date: .abbreviated, time: .shortened)
    }

    var remotePlainText: String? {
        guard let remoteContentHTML else { return nil }
        return NoteContentTransformer.plainText(fromHTML: remoteContentHTML)
    }

    var statusColor: Color {
        switch syncStatus {
        case .synced: return .green
        case .localModified: return .blue
        case .conflict: return .orange
        }
    }

    var statusSystemImage: String {
        switch syncStatus {
        case .synced: return "checkmark.circle.fill"
        case .localModified: return "square.and.pencil"
        case .conflict: return "exclamationmark.triangle.fill"
        }
    }
}
