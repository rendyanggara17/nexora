@testable import Nexora
import XCTest

/// Exercises the real CoreGraphics gamma path inside the sandboxed test host.
///
/// The tint is applied and restored within the test, so the display is only
/// shifted for a few milliseconds.
@MainActor
final class DisplayServiceTests: XCTestCase {
    func testWarmTablesRoundTripThroughDisplayGamma() throws {
        let service = DisplayService(
            logger: TestLogger(),
            configuration: ConfigurationManager(store: InMemoryConfigurationStore())
        )
        let displayID = CGMainDisplayID()

        guard let baseline = service.captureGammaTable(for: displayID) else {
            throw XCTSkip("This display does not expose a gamma table.")
        }

        let warm = baseline.scaled(forWarmth: 0.5)
        XCTAssertEqual(service.applyGammaTables(warm, to: displayID), .success)

        let shifted = try XCTUnwrap(service.captureGammaTable(for: displayID))
        XCTAssertEqual(shifted.count, baseline.count)
        XCTAssertLessThan(shifted.blue[shifted.count - 1], shifted.green[shifted.count - 1])

        XCTAssertEqual(service.applyGammaTables(baseline, to: displayID), .success)

        let restored = try XCTUnwrap(service.captureGammaTable(for: displayID))
        XCTAssertEqual(restored.blue[restored.count - 1], baseline.blue[baseline.count - 1], accuracy: 0.01)
    }

    func testServiceReadsDisplaysAndKeepsWarmthOffByDefault() {
        let service = DisplayService(
            logger: TestLogger(),
            configuration: ConfigurationManager(store: InMemoryConfigurationStore())
        )

        service.refresh()

        XCTAssertFalse(service.displays.isEmpty)
        XCTAssertFalse(service.isWarmthEnabled)
        XCTAssertFalse(service.options.isEmpty, "Falls back to the display's own sizes")
        XCTAssertNotNil(service.currentMode)
    }

    func testCatalogRegistersDisplayAsAnAvailableModule() {
        let module = ModuleCatalog.all.first { $0.identifier == .display }

        XCTAssertNotNil(module)
        XCTAssertEqual(module?.title, "Display")
        XCTAssertEqual(module?.availability, .available)
    }

    func testActiveFilterKeepsWarmthOffUntilToggledOn() {
        let service = DisplayService(
            logger: TestLogger(),
            configuration: ConfigurationManager(store: InMemoryConfigurationStore())
        )

        service.setWarmth(0.5)
        service.setWhitePoint(0.4)

        XCTAssertEqual(service.activeFilter.warmth, 0, "Warmth only counts while enabled")
        XCTAssertTrue(service.hasActiveFilters, "White point is enough on its own")

        service.setWarmthEnabled(true)

        XCTAssertEqual(service.activeFilter.warmth, 0.5, accuracy: 0.0001)
    }

    func testResetFiltersClearsStateAndConfiguration() {
        let store = InMemoryConfigurationStore()
        let configuration = ConfigurationManager(store: store)
        let service = DisplayService(logger: TestLogger(), configuration: configuration)

        service.setWarmthEnabled(true)
        service.setWarmth(0.6)
        service.setWhitePoint(0.5)

        service.resetFilters()

        XCTAssertFalse(service.isWarmthEnabled)
        XCTAssertEqual(service.warmth, 0)
        XCTAssertEqual(service.whitePoint, 0)
        XCTAssertFalse(service.hasActiveFilters)

        XCTAssertFalse(configuration.isDisplayWarmthEnabled)
        XCTAssertEqual(configuration.displayWarmth, 0)
        XCTAssertEqual(configuration.displayWhitePoint, 0)
    }

    func testAppStaysResidentSoTheMenuBarPanelSurvivesWindowClose() {
        XCTAssertFalse(
            AppDelegate().applicationShouldTerminateAfterLastWindowClosed(.shared),
            "Closing the window keeps the Display panel available"
        )
    }

    /// Re-applies the mode that is already active, so nothing visibly changes
    /// while proving the sandbox allows resolution changes.
    func testSandboxCanReapplyTheCurrentResolution() throws {
        let displayID = CGMainDisplayID()
        let current = try XCTUnwrap(CGDisplayCopyDisplayMode(displayID))

        XCTAssertEqual(CGDisplaySetDisplayMode(displayID, current, nil), .success)
    }
}
