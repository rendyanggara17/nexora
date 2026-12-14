import Foundation

@MainActor
final class NotesModule: NexoraModule {
    let identifier: ModuleIdentifier = .notes
    let title = "Notes"
    let systemImage = "note.text"
    let availability: ModuleAvailability = .available

    private(set) var service: NotesService?

    func initialize(context: ModuleContext) async throws {
        guard service == nil else { return }

        let service = NotesService(
            logger: context.logger,
            database: context.database
        )
        await service.start()
        service.startAutoSync(every: context.configuration.notesAutoSyncInterval)

        self.service = service
        context.logger.info("Notes module initialized.")
    }

    func shutdown() async {
        await service?.shutdown()
        service = nil
    }
}

extension AppEnvironment {
    var notesService: NotesService? {
        moduleRegistry.entries.compactMap { $0.module as? NotesModule }.first?.service
    }
}
