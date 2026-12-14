import Foundation

@MainActor
final class AIModule: NexoraModule {
    let identifier: ModuleIdentifier = .ai
    let title = "AI"
    let systemImage = "sparkles"
    let availability: ModuleAvailability = .available

    private(set) var service: AIService?

    func initialize(context: ModuleContext) async throws {
        guard service == nil else { return }

        let aiLogger = AppLogger(
            subsystem: AppEnvironment.defaultSubsystem,
            category: .ai,
            minimumLevel: context.configuration.minimumLogLevel
        )
        let service = AIService(
            logger: aiLogger,
            configuration: context.configuration
        )
        self.service = service
        context.logger.info("AI module initialized.")
    }

    func shutdown() async {
        await service?.shutdown()
        service = nil
    }
}

extension AppEnvironment {
    var aiService: AIService? {
        moduleRegistry.entries.compactMap { $0.module as? AIModule }.first?.service
    }
}
