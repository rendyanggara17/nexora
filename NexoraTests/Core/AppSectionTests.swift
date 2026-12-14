@testable import Nexora
import XCTest

final class AppSectionTests: XCTestCase {
    func testGroupsCoverEveryNonOverviewSectionExactlyOnce() {
        let grouped = NavigationGroup.allCases.flatMap(\.sections)
        let expected = AppSection.allCases.filter { $0 != .overview }

        XCTAssertEqual(grouped.count, Set(grouped).count, "A section appears in more than one group.")
        XCTAssertEqual(Set(grouped), Set(expected))
    }

    func testAllSectionsHaveTitlesAndIcons() {
        for section in AppSection.allCases {
            XCTAssertFalse(section.title.isEmpty)
            XCTAssertFalse(section.systemImage.isEmpty)
            XCTAssertFalse(section.summary.isEmpty)
        }
    }

    func testFeaturePhasesFollowTheRoadmapOrder() {
        XCTAssertNil(AppSection.clip.plannedPhase)
        XCTAssertNil(AppSection.files.plannedPhase)
        XCTAssertNil(AppSection.notes.plannedPhase)
        XCTAssertNil(AppSection.devices.plannedPhase)
        XCTAssertNil(AppSection.ai.plannedPhase)
        XCTAssertNil(AppSection.overview.plannedPhase)
    }

    func testOverviewIsTheOnlyUngroupedSection() {
        XCTAssertNil(AppSection.overview.navigationGroup)
        for section in AppSection.allCases where section != .overview {
            XCTAssertNotNil(section.navigationGroup)
        }
    }
}
