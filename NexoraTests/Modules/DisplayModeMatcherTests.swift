@testable import Nexora
import XCTest

final class DisplayModeMatcherTests: XCTestCase {
    func testOffersRequestedPresetsInOrder() {
        let modes = [
            mode(3840, 2160, pixel: 3840, refresh: 60),
            mode(3360, 1890, pixel: 6720, refresh: 60),
            mode(3008, 1692, pixel: 6016, refresh: 60),
            mode(2560, 1440, pixel: 5120, refresh: 60),
            mode(2304, 1296, pixel: 4608, refresh: 60)
        ]

        let options = DisplayModeMatcher.options(from: modes)

        XCTAssertEqual(
            options.map(\.preset.title),
            ["3840 × 2160", "3360 × 1890", "3008 × 1692", "2560 × 1440", "2304 × 1296"]
        )
        XCTAssertEqual(options.first?.isHiDPI, false, "Native 4K has one pixel per point")
        XCTAssertEqual(options.dropFirst().map(\.isHiDPI), [true, true, true, true])
    }

    func testSkipsPresetsTheDisplayDoesNotReport() {
        let modes = [mode(2560, 1440, pixel: 5120, refresh: 60)]

        let options = DisplayModeMatcher.options(from: modes)

        XCTAssertEqual(options.map(\.preset.title), ["2560 × 1440"])
    }

    func testPrefersHiDPIWhenPointSizeIsDuplicated() {
        let modes = [
            mode(1920, 1080, pixel: 1920, refresh: 60),
            mode(1920, 1080, pixel: 3840, refresh: 60)
        ]

        let options = DisplayModeMatcher.options(
            from: modes,
            presets: [DisplayResolutionPreset(pointWidth: 1920, pointHeight: 1080)]
        )

        XCTAssertEqual(options.first?.mode.pixelWidth, 3840)
        XCTAssertEqual(options.first?.isHiDPI, true)
    }

    func testPrefersHighestRefreshRateAtTheSameSize() {
        let modes = [
            mode(2560, 1440, pixel: 5120, refresh: 60),
            mode(2560, 1440, pixel: 5120, refresh: 120)
        ]

        let options = DisplayModeMatcher.options(from: modes)

        XCTAssertEqual(options.first?.mode.refreshRate, 120)
    }

    func testFallbackKeepsOneModePerPointSizeAndSortsLargestFirst() {
        let modes = [
            mode(1800, 1169, pixel: 3600, refresh: 120),
            mode(1800, 1169, pixel: 3600, refresh: 60),
            mode(1800, 1169, pixel: 1800, refresh: 60),
            mode(1512, 982, pixel: 3024, refresh: 60)
        ]

        let options = DisplayModeMatcher.allPointSizes(from: modes)

        XCTAssertEqual(options.map(\.preset.title), ["1800 × 1169", "1512 × 982"])
        XCTAssertEqual(options.first?.mode.refreshRate, 120)
        XCTAssertEqual(options.first?.isHiDPI, true)
    }

    func testInsertsCurrentModeWhenItIsNotAPreset() {
        let current = mode(1920, 1080, pixel: 3840, refresh: 60)
        let options = DisplayModeMatcher.options(
            from: [mode(2560, 1440, pixel: 5120, refresh: 60)]
        )

        let merged = DisplayModeMatcher.insertingCurrent(current, into: options)

        XCTAssertEqual(merged.map(\.preset.title), ["1920 × 1080", "2560 × 1440"])
        XCTAssertEqual(merged.first?.mode, current)
    }

    func testDoesNotDuplicateCurrentModeAlreadyListed() {
        let current = mode(2560, 1440, pixel: 5120, refresh: 60)
        let options = DisplayModeMatcher.options(from: [current])

        let merged = DisplayModeMatcher.insertingCurrent(
            mode(2560, 1440, pixel: 5120, refresh: 59.94),
            into: options
        )

        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first?.preset.title, "2560 × 1440")
    }

    func testEmptyInputProducesNoOptions() {
        XCTAssertTrue(DisplayModeMatcher.options(from: []).isEmpty)
        XCTAssertTrue(DisplayModeMatcher.allPointSizes(from: []).isEmpty)
    }

    private func mode(
        _ width: Int,
        _ height: Int,
        pixel: Int,
        refresh: Double
    ) -> DisplayModeDescriptor {
        DisplayModeDescriptor(
            pointWidth: width,
            pointHeight: height,
            pixelWidth: pixel,
            pixelHeight: Int(Double(pixel) * Double(height) / Double(width)),
            refreshRate: refresh
        )
    }
}
