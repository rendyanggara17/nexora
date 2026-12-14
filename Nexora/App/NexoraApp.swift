import SwiftUI

/// Identifiers for windows the app opens programmatically.
enum NexoraWindow {
    static let main = "main"
}

@main
struct NexoraApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var environment = AppEnvironment()

    var body: some Scene {
        WindowGroup(id: NexoraWindow.main) {
            RootView(environment: environment)
        }
        .defaultSize(width: 1080, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        MenuBarExtra(
            "Nexora",
            systemImage: "display",
            isInserted: .constant(environment.isSectionEnabled(.display))
        ) {
            DisplayMenuBarPanel(environment: environment)
        }
        .menuBarExtraStyle(.window)
    }
}
