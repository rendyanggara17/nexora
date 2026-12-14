import Foundation

@MainActor
final class StockModule: NexoraModule {
    let identifier: ModuleIdentifier = .stock
    let title = "Stock"
    let systemImage = "chart.line.uptrend.xyaxis"
    let availability: ModuleAvailability = .available

    private(set) var service: StockService?
    private let store: StockWatchlistStore

    init(store: StockWatchlistStore = StockWatchlistStore()) {
        self.store = store
    }

    func initialize(context: ModuleContext) async throws {
        guard service == nil else { return }

        let service = StockService(
            logger: context.logger,
            configuration: context.configuration,
            store: store
        )
        self.service = service

        context.logger.info(
            "Stock module initialized.",
            metadata: ["portfolios": "\(service.portfolios.count)"]
        )
    }

    func shutdown() async {
        service = nil
    }
}

extension AppEnvironment {
    var stockService: StockService? {
        moduleRegistry.entries.compactMap { $0.module as? StockModule }.first?.service
    }
}
