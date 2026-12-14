@testable import Nexora
import XCTest

final class DisplayGammaTests: XCTestCase {
    func testZeroWarmthLeavesTheTableUntouched() {
        let base = DisplayGammaTables.linear(capacity: 64)

        XCTAssertEqual(base.scaled(forWarmth: 0), base)
    }

    func testWarmthPullsBlueDownFurtherThanGreen() {
        let base = DisplayGammaTables.linear(capacity: 8)

        let warm = base.scaled(forWarmth: 1)

        let last = warm.count - 1
        XCTAssertEqual(warm.red[last], 1, accuracy: 0.0001)
        XCTAssertEqual(warm.green[last], 1 - Float(DisplayWarmth.maximumGreenReduction), accuracy: 0.0001)
        XCTAssertEqual(warm.blue[last], 1 - Float(DisplayWarmth.maximumBlueReduction), accuracy: 0.0001)
        XCTAssertLessThan(warm.blue.last!, warm.green.last!)
    }

    func testWarmthIsClampedToOne() {
        let base = DisplayGammaTables.linear(capacity: 8)

        XCTAssertEqual(base.scaled(forWarmth: 4), base.scaled(forWarmth: 1))
        XCTAssertEqual(base.scaled(forWarmth: -2), base)
    }

    func testLinearTableRunsFromBlackToWhite() {
        let table = DisplayGammaTables.linear(capacity: 16)

        XCTAssertEqual(table.count, 16)
        XCTAssertEqual(table.red[0], 0, accuracy: 0.0001)
        XCTAssertEqual(table.red[table.count - 1], 1, accuracy: 0.0001)
        XCTAssertTrue(table.isNeutral)
        XCTAssertTrue(table.isValid)
    }

    func testTablesWithMismatchedChannelsAreInvalid() {
        let table = DisplayGammaTables(red: [0, 1], green: [0], blue: [0, 1])

        XCTAssertEqual(table.count, 0)
        XCTAssertFalse(table.isValid)
    }

    func testScaledTableNeverExceedsOne() {
        let bright = DisplayGammaTables(
            red: [0.4, 1.2],
            green: [0.4, 1.2],
            blue: [0.4, 1.2]
        )

        let warm = bright.scaled(forWarmth: 0.5)

        XCTAssertLessThanOrEqual(warm.red.max() ?? 0, 1)
        XCTAssertLessThanOrEqual(warm.green.max() ?? 0, 1)
        XCTAssertLessThanOrEqual(warm.blue.max() ?? 0, 1)
    }

    func testPercentLabelRounds() {
        XCTAssertEqual(DisplayWarmth.percentLabel(for: 0), "0%")
        XCTAssertEqual(DisplayWarmth.percentLabel(for: 0.354), "35%")
        XCTAssertEqual(DisplayWarmth.percentLabel(for: 2), "100%")
    }

    func testPresetLevelsStartAtTenPercentAndStepByTen() {
        XCTAssertEqual(DisplayPresets.levels.count, 10)
        XCTAssertEqual(DisplayPresets.levels.first ?? 0, 0.1, accuracy: 0.0001)
        XCTAssertEqual(DisplayPresets.levels.last ?? 0, 1.0, accuracy: 0.0001)
        XCTAssertEqual(
            DisplayPresets.levels.map(DisplayWarmth.percentLabel),
            ["10%", "20%", "30%", "40%", "50%", "60%", "70%", "80%", "90%", "100%"]
        )
    }

    // MARK: - Reduce White Point

    func testWhitePointScalesAllChannelsEquallyAndKeepsBlack() {
        let base = DisplayGammaTables.linear(capacity: 16)

        let reduced = base.applying(DisplayFilter(whitePoint: 1))

        XCTAssertEqual(reduced.red[0], 0, accuracy: 0.0001)
        XCTAssertEqual(reduced.green[0], 0, accuracy: 0.0001)
        XCTAssertEqual(reduced.blue[0], 0, accuracy: 0.0001)

        let last = reduced.count - 1
        let expected = 1 - DisplayFilter.maximumWhitePointReduction
        XCTAssertEqual(Double(reduced.red[last]), expected, accuracy: 0.0001)
        XCTAssertEqual(Double(reduced.green[last]), expected, accuracy: 0.0001)
        XCTAssertEqual(Double(reduced.blue[last]), expected, accuracy: 0.0001)
    }

    func testWhitePointKeepsTheChannelBalance() {
        let base = DisplayGammaTables.linear(capacity: 16)

        let reduced = base.applying(DisplayFilter(whitePoint: 0.4))

        XCTAssertEqual(reduced.red, reduced.green)
        XCTAssertEqual(reduced.green, reduced.blue)
    }

    func testWhitePointReachesTheSameDepthAsTheOldDimControl() {
        let base = DisplayGammaTables.linear(capacity: 16)

        let reduced = base.applying(DisplayFilter(whitePoint: 1))
        let last = reduced.count - 1

        XCTAssertEqual(
            Double(reduced.red[last]),
            1 - DisplayFilter.maximumWhitePointReduction,
            accuracy: 0.0001
        )
        XCTAssertEqual(DisplayFilter.maximumWhitePointReduction, 0.8, accuracy: 0.0001)
    }

    func testFiltersComposeMultiplicatively() {
        let base = DisplayGammaTables.linear(capacity: 16)

        let combined = base.applying(DisplayFilter(warmth: 0.5, whitePoint: 0.5))
        let last = combined.count - 1

        XCTAssertLessThan(Double(combined.blue[last]), Double(combined.green[last]))
        XCTAssertLessThan(Double(combined.green[last]), Double(combined.red[last]))
        XCTAssertLessThanOrEqual(Double(combined.red[last]), 1)
    }

    func testEmptyFilterReturnsTheSameTable() {
        let base = DisplayGammaTables.linear(capacity: 32)

        XCTAssertEqual(base.applying(DisplayFilter()), base)
        XCTAssertFalse(DisplayFilter().isActive)
        XCTAssertTrue(DisplayFilter(whitePoint: 0.2).isActive)
        XCTAssertTrue(DisplayFilter(warmth: 0.2).isActive)
    }

    func testFilterClampsOutOfRangeStrengths() {
        let base = DisplayGammaTables.linear(capacity: 8)

        XCTAssertEqual(
            base.applying(DisplayFilter(whitePoint: 9)),
            base.applying(DisplayFilter(whitePoint: 1))
        )
        XCTAssertEqual(
            base.applying(DisplayFilter(whitePoint: -3)),
            base.applying(DisplayFilter(whitePoint: 0))
        )
    }
}
