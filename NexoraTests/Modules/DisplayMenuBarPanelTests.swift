@testable import Nexora
import AppKit
import SwiftUI
import XCTest

/// Guards the menu bar panel's intrinsic size.
///
/// A `ScrollView` wrapped around the whole panel looked fine in previews but a
/// `MenuBarExtra` window has no height to offer it, so the panel collapsed into
/// an empty white strip. Rendering the real view catches that regression.
@MainActor
final class DisplayMenuBarPanelTests: XCTestCase {
    func testPanelSizesToItsContentInsteadOfCollapsing() {
        let service = DisplayService(
            logger: TestLogger(),
            configuration: ConfigurationManager(store: InMemoryConfigurationStore())
        )
        service.refresh()

        let host = NSHostingView(rootView: DisplayMenuBarPanel(service: service))
        host.layoutSubtreeIfNeeded()

        let size = host.fittingSize
        XCTAssertEqual(size.width, 320, accuracy: 1)
        XCTAssertGreaterThan(size.height, 240, "Panel collapsed instead of sizing to its content")
    }
}
