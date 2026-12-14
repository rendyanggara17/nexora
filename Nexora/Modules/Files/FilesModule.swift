import Foundation

@MainActor
final class FilesModule: NexoraModule {
    let identifier: ModuleIdentifier = .files
    let title = "Files"
    let systemImage = "folder"
    let availability: ModuleAvailability = .available

    private(set) var service: FilesService?

    func initialize(context: ModuleContext) async throws {
        guard service == nil else { return }

        let service = FilesService(
            logger: context.logger,
            database: context.database,
            configuration: context.configuration
        )
        await service.start()

        self.service = service
        context.logger.info("Files module initialized.")
    }

    func shutdown() async {
        await service?.shutdown()
        service = nil
    }
}

extension AppEnvironment {
    var filesService: FilesService? {
        moduleRegistry.entries.compactMap { $0.module as? FilesModule }.first?.service
    }
}
