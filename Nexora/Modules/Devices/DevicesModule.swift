import Foundation

@MainActor
final class DevicesModule: NexoraModule {
    let identifier: ModuleIdentifier = .devices
    let title = "Devices"
    let systemImage = "desktopcomputer"
    let availability: ModuleAvailability = .available

    private(set) var service: DevicesService?
    private(set) var authService: DeviceAuthService?

    func initialize(context: ModuleContext) async throws {
        guard service == nil else { return }

        let repository = DevicesRepository(database: context.database)
        let service = DevicesService(logger: context.logger, repository: repository)
        await service.start()

        self.service = service
        self.authService = DeviceAuthService(repository: repository, logger: context.logger)
        context.logger.info("Devices module initialized.")
    }

    func shutdown() async {
        await service?.shutdown()
        service = nil
        authService = nil
    }
}

extension AppEnvironment {
    var devicesService: DevicesService? {
        moduleRegistry.entries.compactMap { $0.module as? DevicesModule }.first?.service
    }

    var deviceAuthService: DeviceAuthService? {
        moduleRegistry.entries.compactMap { $0.module as? DevicesModule }.first?.authService
    }
}
