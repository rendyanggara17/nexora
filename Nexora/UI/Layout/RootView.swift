import SwiftUI

struct RootView: View {
    let environment: AppEnvironment

    @State private var selection: AppSection? = .overview

    var body: some View {
        content
            .frame(minWidth: 960, minHeight: 600)
            .preferredColorScheme(environment.configuration.theme.colorScheme)
            .task {
                await environment.start()
            }
    }

    @ViewBuilder
    private var content: some View {
        switch environment.state {
        case .idle, .initializing:
            InitializationView()
        case .failed(let message):
            InitializationFailureView(message: message) {
                Task {
                    await environment.start()
                }
            }
        case .ready:
            NavigationSplitView {
                SidebarView(selection: $selection, environment: environment)
            } detail: {
                detailView
            }
        }
    }

    @ViewBuilder
    private var detailView: some View {
        switch selection ?? .overview {
        case .overview:
            DashboardView(environment: environment)
        case .clip:
            ClipboardView(environment: environment)
        case .files:
            FilesView(environment: environment)
        case .notes:
            NotesView(environment: environment)
        case .devices:
            DevicesView(environment: environment)
        case .home:
            HomeView(environment: environment)
        case .ai:
            AIView(environment: environment)
        case .display:
            DisplayView(environment: environment)
        case .stock:
            StockView(environment: environment)
        case .settings:
            SettingsView(environment: environment)
        }
    }
}
