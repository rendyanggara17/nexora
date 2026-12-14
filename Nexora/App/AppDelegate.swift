import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The menu bar panel keeps the app useful after the main window closes, so
    /// Nexora stays resident instead of quitting. Quit stays available from the
    /// app menu, Cmd+Q, and the panel footer.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    /// Clicking the Dock icon brings the window back instead of doing nothing.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for window in sender.windows where window.canBecomeMain {
                window.makeKeyAndOrderFront(nil)
                break
            }
        }
        return true
    }
}
