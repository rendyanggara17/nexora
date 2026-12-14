import Foundation

@MainActor
final class ClipModule: NexoraModule {
    let identifier: ModuleIdentifier = .clipboard
    let title = "Clip"
    let systemImage = "doc.on.clipboard"
    let availability: ModuleAvailability = .available

    private(set) var service: ClipboardService?

    func initialize(context: ModuleContext) async throws {
        guard service == nil else { return }

        let service = ClipboardService(
            logger: context.logger,
            database: context.database,
            configuration: context.configuration
        )
        try await service.start()

        self.service = service
        context.logger.info("Clip module initialized.")
    }

    func shutdown() async {
        service?.stop()
        service = nil
    }
}

extension AppEnvironment {
    var clipboardService: ClipboardService? {
        moduleRegistry.entries.compactMap { $0.module as? ClipModule }.first?.service
    }
}
