@testable import Nexora
import XCTest

final class NoteTimelineTests: XCTestCase {
    private var calendar: Calendar!
    private var now: Date!

    override func setUp() {
        super.setUp()

        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        now = date(2026, 12, 13, 12)
    }

    func testGroupsTodayYesterdayPreviousWindowsAndMonths() {
        let notes = [
            summary(title: "September note", modifiedAt: date(2026, 9, 10)),
            summary(title: "Today note", modifiedAt: date(2026, 12, 13, 9)),
            summary(title: "Yesterday note", modifiedAt: date(2026, 12, 12, 9)),
            summary(title: "Five days ago", modifiedAt: date(2026, 12, 8, 9)),
            summary(title: "Twenty days ago", modifiedAt: date(2026, 11, 23, 9)),
            summary(title: "Last July", modifiedAt: date(2025, 7, 4, 9))
        ]

        let sections = NoteTimeline.sections(from: notes, now: now, calendar: calendar)

        XCTAssertEqual(
            sections.map(\.title),
            [
                "Today",
                "Yesterday",
                "Previous 7 Days",
                "Previous 30 Days",
                "September",
                "July 2025"
            ]
        )
        XCTAssertEqual(
            sections.map { $0.notes.map(\.title) },
            [
                ["Today note"],
                ["Yesterday note"],
                ["Five days ago"],
                ["Twenty days ago"],
                ["September note"],
                ["Last July"]
            ]
        )
    }

    func testWindowBoundariesUseCalendarDays() {
        let notes = [
            summary(title: "7 days", modifiedAt: date(2026, 12, 6, 23)),
            summary(title: "8 days", modifiedAt: date(2026, 12, 5, 1)),
            summary(title: "30 days", modifiedAt: date(2026, 11, 13, 23)),
            summary(title: "31 days", modifiedAt: date(2026, 11, 12, 1))
        ]

        let sections = NoteTimeline.sections(from: notes, now: now, calendar: calendar)

        XCTAssertEqual(
            sections.map(\.title),
            ["Previous 7 Days", "Previous 30 Days", "November"]
        )
        XCTAssertEqual(sections[0].notes.map(\.title), ["7 days"])
        XCTAssertEqual(sections[1].notes.map(\.title), ["8 days", "30 days"])
        XCTAssertEqual(sections[2].notes.map(\.title), ["31 days"])
    }

    func testNotesAreSortedNewestFirstInsideEachSection() {
        let notes = [
            summary(title: "Older", modifiedAt: date(2026, 12, 13, 8)),
            summary(title: "Newest", modifiedAt: date(2026, 12, 13, 11)),
            summary(title: "Middle", modifiedAt: date(2026, 12, 13, 9))
        ]

        let sections = NoteTimeline.sections(from: notes, now: now, calendar: calendar)

        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections[0].notes.map(\.title), ["Newest", "Middle", "Older"])
    }

    func testFutureDatesStayInTodayAndEmptyInputHasNoSections() {
        let notes = [
            summary(title: "Tomorrow", modifiedAt: date(2026, 12, 14, 9)),
            summary(title: "Today", modifiedAt: date(2026, 12, 13, 9))
        ]

        let sections = NoteTimeline.sections(from: notes, now: now, calendar: calendar)

        XCTAssertEqual(sections.map(\.title), ["Today"])
        XCTAssertEqual(sections[0].notes.map(\.title), ["Tomorrow", "Today"])
        XCTAssertTrue(NoteTimeline.sections(from: [], now: now, calendar: calendar).isEmpty)
    }

    // MARK: - Helpers

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9) -> Date {
        calendar.date(
            from: DateComponents(year: year, month: month, day: day, hour: hour)
        )!
    }

    private func summary(title: String, modifiedAt: Date) -> NoteSummary {
        let id = UUID()
        return NoteSummary(
            id: id,
            sourceNoteID: "source-\(id.uuidString)",
            title: title,
            folderID: nil,
            folderName: nil,
            modifiedAt: modifiedAt,
            syncStatus: .synced,
            snippet: ""
        )
    }
}
