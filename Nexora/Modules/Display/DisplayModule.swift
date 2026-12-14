import Foundation

@MainActor
final class DisplayModule: NexoraModule {
    let identifier: ModuleIdentifier = .display
    let title = "Display"
    let systemImage = "display"
    let availability: ModuleAvailability = .available

    private(set) var service: DisplayService?

    func initialize(context: ModuleContext) async throws {
        guard service == nil else { return }

        let service = DisplayService(
            logger: context.logger,
            configuration: context.configuration
        )
        service.start()

        self.service = service
        context.logger.info("Display module initialized.")
    }

    func shutdown() async {
        service?.stop()
        service = nil
    }
}

extension AppEnvironment {
    var displayService: DisplayService? {
        moduleRegistry.entries.compactMap { $0.module as? DisplayModule }.first?.service
    }
}
