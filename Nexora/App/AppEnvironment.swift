import Foundation
import Observation

enum AppState: Equatable {
    case idle
    case initializing
    case ready
    case failed(String)
}

struct DatabaseInfo: Equatable {
    let fileURL: URL
    let schemaVersion: Int32

    var fileName: String {
        fileURL.lastPathComponent
    }
}

/// Composition root for the Nexora application.
///
/// `AppEnvironment` owns the shared Core services and wires them together
/// explicitly, instead of exposing a global mutable singleton for every service.
@MainActor
@Observable
final class AppEnvironment {
    static let defaultSubsystem = "com.nexora.app"

    let configuration: ConfigurationManager
    let logger: AppLogger
    let database: DatabaseManager
    let moduleRegistry: ModuleRegistry

    private let modules: [any NexoraModule]

    /// Snapshot of the user's module choices taken at launch.
    ///
    /// Reading the live configuration here would let a Settings toggle hide a
    /// sidebar entry while its module kept running. Instead the snapshot is
    /// fixed for the process lifetime, so navigation and the running services
    /// always agree; a change takes effect on the next launch.
    let enabledModuleIdentifiers: Set<ModuleIdentifier>

    private(set) var state: AppState = .idle
    private(set) var databaseInfo: DatabaseInfo?
    private(set) var lanServerService: LANServerService?

    init(
        configuration: ConfigurationManager = ConfigurationManager(),
        databaseURL: URL? = nil,
        modules: [any NexoraModule]? = nil
    ) {
        let logger = AppLogger(
            subsystem: AppEnvironment.defaultSubsystem,
            category: .app,
            minimumLevel: configuration.minimumLogLevel
        )

        self.configuration = configuration
        self.logger = logger
        self.database = DatabaseManager(
            databaseURL: databaseURL ?? AppDirectories.defaultDatabaseURL(),
            migrations: DatabaseMigrations.all,
            logger: logger
        )
        self.moduleRegistry = ModuleRegistry()

        let requestedModules = modules ?? ModuleCatalog.all
        let enabled = Set(
            requestedModules
                .filter { configuration.isModuleEnabled($0.identifier) }
                .map(\.identifier)
        )
        self.enabledModuleIdentifiers = enabled
        self.modules = requestedModules.filter { enabled.contains($0.identifier) }
    }

    var isReady: Bool {
        state == .ready
    }

    /// Whether a sidebar section has a running module. Overview and Settings are
    /// not owned by a toggleable module.
    func isSectionEnabled(_ section: AppSection) -> Bool {
        guard let identifier = section.moduleIdentifier else { return true }
        return enabledModuleIdentifiers.contains(identifier)
    }

    var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String

        switch (version, build) {
        case let (version?, build?):
            return "\(version) (\(build))"
        case let (version?, nil):
            return version
        default:
            return "unknown"
        }
    }

    /// Initializes the Core layer and all registered modules once.
    /// Calling this again while ready is a no-op; a failed start can be retried.
    func start() async {
        switch state {
        case .idle, .failed:
            break
        case .initializing, .ready:
            return
        }

        state = .initializing
        logger.info("Starting Nexora core. Version \(appVersion).")

        do {
            try await database.initialize()

            let schemaVersion = try await database.schemaVersion()
            databaseInfo = DatabaseInfo(fileURL: database.databaseURL, schemaVersion: schemaVersion)

            try registerModulesIfNeeded()

            let context = ModuleContext(
                logger: logger,
                database: database,
                configuration: configuration
            )
            await moduleRegistry.initializeAll(context: context)

            if let devicesService, let deviceAuthService {
                let lanLogger = AppLogger(
                    subsystem: AppEnvironment.defaultSubsystem,
                    category: .lan,
                    minimumLevel: configuration.minimumLogLevel
                )
                let lanService = LANServerService(
                    configuration: configuration,
                    database: database,
                    logger: lanLogger,
                    appVersion: appVersion,
                    moduleRegistry: moduleRegistry,
                    authService: deviceAuthService,
                    devicesService: devicesService
                )
                self.lanServerService = lanService
                await lanService.startIfEnabled()
            }

            await iotService?.startIfEnabled()

            state = .ready
            logger.notice("Nexora core ready with \(moduleRegistry.entries.count) registered modules.")
        } catch {
            logger.error("Nexora core failed to start: \(error.localizedDescription)")
            state = .failed(error.localizedDescription)
        }
    }

    func shutdown() async {
        await lanServerService?.stop()
        lanServerService = nil

        for entry in moduleRegistry.entries {
            await entry.module.shutdown()
        }

        await database.close()
        logger.info("Nexora core stopped.")
    }

    private func registerModulesIfNeeded() throws {
        guard moduleRegistry.entries.isEmpty else { return }

        for module in modules {
            try moduleRegistry.register(module)
        }
    }
}
