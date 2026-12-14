import Foundation

/// One dated group in the notes list.
struct NoteTimelineSection: Identifiable, Equatable {
    let id: String
    let title: String
    var notes: [NoteSummary]
}

/// Groups body-free note summaries the way Apple Notes does.
///
/// Timeline grouping only touches `NoteSummary` rows, so the list never loads
/// note bodies just to decide which section a note belongs to.
enum NoteTimeline {
    static func sections(
        from notes: [NoteSummary],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [NoteTimelineSection] {
        guard !notes.isEmpty else { return [] }

        let sorted = notes.sorted { lhs, rhs in
            if lhs.modifiedAt != rhs.modifiedAt {
                return lhs.modifiedAt > rhs.modifiedAt
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        let startOfToday = calendar.startOfDay(for: now)
        let currentYear = calendar.component(.year, from: now)

        var sections: [NoteTimelineSection] = []
        sections.reserveCapacity(8)

        for note in sorted {
            let bucket = bucket(
                for: note.modifiedAt,
                startOfToday: startOfToday,
                currentYear: currentYear,
                calendar: calendar
            )

            if let index = sections.firstIndex(where: { $0.id == bucket.id }) {
                sections[index].notes.append(note)
            } else {
                sections.append(
                    NoteTimelineSection(id: bucket.id, title: bucket.title, notes: [note])
                )
            }
        }

        return sections
    }

    private struct Bucket {
        let id: String
        let title: String
    }

    private static func bucket(
        for date: Date,
        startOfToday: Date,
        currentYear: Int,
        calendar: Calendar
    ) -> Bucket {
        let noteDay = calendar.startOfDay(for: date)
        let daysAgo = max(
            0,
            calendar.dateComponents([.day], from: noteDay, to: startOfToday).day ?? 0
        )

        switch daysAgo {
        case 0:
            return Bucket(id: "today", title: "Today")
        case 1:
            return Bucket(id: "yesterday", title: "Yesterday")
        case 2...7:
            return Bucket(id: "previous-7-days", title: "Previous 7 Days")
        case 8...30:
            return Bucket(id: "previous-30-days", title: "Previous 30 Days")
        default:
            return monthBucket(for: date, currentYear: currentYear, calendar: calendar)
        }
    }

    private static func monthBucket(
        for date: Date,
        currentYear: Int,
        calendar: Calendar
    ) -> Bucket {
        let components = calendar.dateComponents([.year, .month], from: date)
        let year = components.year ?? currentYear
        let month = components.month ?? 1
        let monthIndex = min(max(month - 1, 0), calendar.monthSymbols.count - 1)
        let monthName = calendar.monthSymbols[monthIndex]
        let title = year == currentYear ? monthName : "\(monthName) \(year)"

        return Bucket(id: "month-\(year)-\(month)", title: title)
    }
}
