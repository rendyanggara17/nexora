import Foundation

struct DashboardModule: NexoraModule {
    let identifier: ModuleIdentifier = .dashboard
    let title = "Dashboard"
    let systemImage = "square.grid.2x2"
    let availability: ModuleAvailability = .available
    let canBeDisabled = false

    func initialize(context: ModuleContext) async throws {
        context.logger.debug("Dashboard module initialized (Phase 1 shell).")
    }
}
