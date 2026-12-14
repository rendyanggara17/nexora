import Foundation

@MainActor
final class HomeModule: NexoraModule {
    let identifier: ModuleIdentifier = .home
    let title = "Home"
    let systemImage = "house"
    let availability: ModuleAvailability = .available

    private(set) var service: IoTService?

    func initialize(context: ModuleContext) async throws {
        guard service == nil else { return }

        let repository = IoTRepository(database: context.database)
        let service = IoTService(
            logger: context.logger,
            configuration: context.configuration,
            repository: repository
        )

        self.service = service
        context.logger.info("Home module initialized.")
    }

    func shutdown() async {
        await service?.shutdown()
        service = nil
    }
}

extension AppEnvironment {
    var iotService: IoTService? {
        moduleRegistry.entries.compactMap { $0.module as? HomeModule }.first?.service
    }
}
