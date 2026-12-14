import Foundation
import Observation

/// Coordinates the Phase 5B HTTPS LAN server lifecycle, TLS identity,
/// Bonjour advertisement, reachable IP:port URLs, and bounded audit logging.
@MainActor
@Observable
final class LANServerService {
    enum State: Equatable {
        case stopped
        case starting
        case running(port: UInt16)
        case failed(String)

        var label: String {
            switch self {
            case .stopped: return "Stopped"
            case .starting: return "Starting"
            case .running(let port): return "Running on port \(port)"
            case .failed: return "Failed"
            }
        }
    }

    static let maxAuditEvents = 100

    private(set) var state: State = .stopped
    private(set) var lanAddresses: [String] = []
    private(set) var tlsSnapshot: TLSIdentitySnapshot?
    private(set) var auditEvents: [LANAuditEvent] = []
    private(set) var lastErrorMessage: String?

    let bonjourServiceName: String

    private let configuration: ConfigurationManager
    private let database: DatabaseManager
    private let logger: AppLogger
    private let appVersion: String
    private let moduleRegistry: ModuleRegistry
    private let authService: any DeviceAuthenticating
    private let devicesService: DevicesService
    private let identityManager: TLSIdentityManager
    private let rateLimiter: PairingRateLimiter

    private var server: LANHTTPServer?
    private var cachedIdentity: LoadedTLSIdentity?

    init(
        configuration: ConfigurationManager,
        database: DatabaseManager,
        logger: AppLogger,
        appVersion: String,
        moduleRegistry: ModuleRegistry,
        authService: any DeviceAuthenticating,
        devicesService: DevicesService,
        identityStore: any TLSIdentityStoring = KeychainTLSIdentityStore()
    ) {
        self.configuration = configuration
        self.database = database
        self.logger = logger
        self.appVersion = appVersion
        self.moduleRegistry = moduleRegistry
        self.authService = authService
        self.devicesService = devicesService
        self.identityManager = TLSIdentityManager(store: identityStore, logger: logger)
        self.rateLimiter = PairingRateLimiter()
        self.bonjourServiceName = Host.current().localizedName ?? "Nexora Host"
        self.lanAddresses = LANAddressUtilities.activeLANIPv4Addresses()
    }

    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    var activePort: UInt16? {
        if case .running(let port) = state { return port }
        return nil
    }

    var endpointURLs: [String] {
        let port = activePort ?? UInt16(configuration.lanServerPort)
        switch configuration.lanServerBindScope {
        case .loopbackOnly:
            return ["https://127.0.0.1:\(port)"]
        case .lan:
            let hosts = lanAddresses.isEmpty ? ["127.0.0.1"] : lanAddresses
            return hosts.map { "https://\($0):\(port)" }
        }
    }

    // MARK: - Lifecycle

    func startIfEnabled() async {
        refreshNetworkAddresses()

        guard configuration.isLANServerEnabled else {
            state = .stopped
            return
        }

        await start()
    }

    func setEnabled(_ enabled: Bool) async {
        configuration.isLANServerEnabled = enabled
        if enabled {
            await start()
        } else {
            await stop()
        }
    }

    func updatePort(_ port: Int) async {
        configuration.lanServerPort = port
        if configuration.isLANServerEnabled {
            await restart()
        }
    }

    func updateBindScope(_ scope: LANBindScope) async {
        configuration.lanServerBindScope = scope
        if configuration.isLANServerEnabled {
            await restart()
        }
    }

    func updateBonjourEnabled(_ enabled: Bool) async {
        configuration.isLANBonjourEnabled = enabled
        if configuration.isLANServerEnabled {
            await restart()
        }
    }

    func start() async {
        switch state {
        case .starting, .running:
            return
        case .stopped, .failed:
            break
        }

        state = .starting
        lastErrorMessage = nil
        refreshNetworkAddresses()

        do {
            let loadedIdentity: LoadedTLSIdentity
            if let cachedIdentity {
                loadedIdentity = cachedIdentity
            } else {
                loadedIdentity = try await identityManager.loadOrCreateIdentity(
                    lanIPAddresses: lanAddresses
                )
                cachedIdentity = loadedIdentity
            }
            tlsSnapshot = loadedIdentity.snapshot

            let router = makeRouter()
            let httpServer = LANHTTPServer(router: router, logger: logger)
            let serverConfig = LANServerConfiguration(
                port: UInt16(configuration.lanServerPort),
                bindScope: configuration.lanServerBindScope,
                bonjourServiceName: configuration.isLANBonjourEnabled ? bonjourServiceName : nil,
                tlsIdentity: loadedIdentity.identity
            )

            let boundPort = try await httpServer.start(configuration: serverConfig)
            self.server = httpServer
            state = .running(port: boundPort)

            logger.notice(
                "LAN server started.",
                metadata: [
                    "port": "\(boundPort)",
                    "scope": configuration.lanServerBindScope.rawValue,
                    "bonjour": "\(configuration.isLANBonjourEnabled && configuration.lanServerBindScope == .lan)"
                ]
            )
        } catch {
            server?.stop()
            server = nil
            let message = error.localizedDescription
            lastErrorMessage = message
            state = .failed(message)
            logger.error("LAN server failed to start: \(message)")
        }
    }

    func stop() async {
        server?.stop()
        server = nil
        state = .stopped
        logger.info("LAN server stopped.")
    }

    func restart() async {
        await stop()
        await start()
    }

    func regenerateTLSCertificate() async {
        refreshNetworkAddresses()
        do {
            let loaded = try await identityManager.regenerateIdentity(lanIPAddresses: lanAddresses)
            cachedIdentity = loaded
            tlsSnapshot = loaded.snapshot
            lastErrorMessage = nil

            if isRunning {
                await restart()
            }
        } catch {
            lastErrorMessage = error.localizedDescription
            logger.error("Failed to regenerate TLS certificate: \(error.localizedDescription)")
        }
    }

    func refreshNetworkAddresses() {
        lanAddresses = LANAddressUtilities.activeLANIPv4Addresses()
    }

    // MARK: - Helpers

    private func makeRouter() -> LANRouter {
        let pairingBridge = MainActorPairingBridge(service: devicesService)
        let statusBridge = MainActorStatusBridge(
            appVersion: appVersion,
            database: database,
            moduleRegistry: moduleRegistry
        )
        let homeBridge = moduleRegistry.entries
            .compactMap { ($0.module as? HomeModule)?.service }
            .first
            .map { MainActorHomeBridge(service: $0) }
        let clipboardBridge = moduleRegistry.entries
            .compactMap { ($0.module as? ClipModule)?.service }
            .first
            .map { MainActorClipboardBridge(service: $0) }
        let stockBridge = moduleRegistry.entries
            .compactMap { ($0.module as? StockModule)?.service }
            .first
            .map { MainActorStockBridge(service: $0) }

        return LANRouter(
            authService: authService,
            pairingHandler: pairingBridge,
            statusProvider: statusBridge,
            notesReader: NotesRepository(database: database),
            filesReader: FileIndexRepository(database: database),
            homeProvider: homeBridge,
            clipboardProvider: clipboardBridge,
            stockProvider: stockBridge,
            shareReader: ShareService(configuration: configuration, logger: logger),
            rateLimiter: rateLimiter,
            certificateFingerprintProvider: { [weak self] in
                await MainActor.run { self?.tlsSnapshot?.fingerprintSHA256 }
            },
            logger: logger,
            auditHandler: { [weak self] event in
                await MainActor.run {
                    self?.appendAuditEvent(event)
                }
            }
        )
    }

    private func appendAuditEvent(_ event: LANAuditEvent) {
        auditEvents.insert(event, at: 0)
        if auditEvents.count > Self.maxAuditEvents {
            auditEvents.removeLast(auditEvents.count - Self.maxAuditEvents)
        }
    }
}

private final class MainActorPairingBridge: LANPairingHandling, @unchecked Sendable {
    private let service: DevicesService

    init(service: DevicesService) {
        self.service = service
    }

    @MainActor
    func pairDevice(
        code: String,
        name: String,
        platform: DevicePlatform
    ) async -> Result<IssuedDeviceCredential, DevicePairingError> {
        await service.pairFromLAN(using: code, name: name, platform: platform)
    }
}

private final class MainActorClipboardBridge: LANClipboardProviding, @unchecked Sendable {
    private weak var service: ClipboardService?

    init(service: ClipboardService) {
        self.service = service
    }

    private func resolve() async -> ClipboardService? {
        await MainActor.run { self.service }
    }

    func clipboardItems(limit: Int, search: String) async -> [ClipboardItem] {
        guard let service = await resolve() else { return [] }
        return await service.itemsForLAN(limit: limit, search: search)
    }

    func clipboardItem(id: UUID) async -> ClipboardItem? {
        guard let service = await resolve() else { return nil }
        return await service.itemForLAN(id: id)
    }

    func copyClipboardItem(id: UUID) async -> Bool {
        guard let service = await resolve() else { return false }
        return await service.copyToPasteboardFromLAN(id: id)
    }
}

private final class MainActorStockBridge: LANStockProviding, @unchecked Sendable {
    private weak var service: StockService?

    init(service: StockService) {
        self.service = service
    }

    private func resolve() async -> StockService? {
        await MainActor.run { self.service }
    }

    func stockWatchlists() async -> [StockLANWatchlist] {
        guard let service = await resolve() else { return [] }
        return await service.watchlistsForLAN()
    }

    func stockQuotes(watchlistID: String, range: StockRange, limit: Int) async -> StockLANQuotes? {
        guard let service = await resolve() else { return nil }
        return await service.quotesForLAN(watchlistID: watchlistID, range: range, limit: limit)
    }

    func stockChart(symbol: String, range: StockRange) async -> StockChart? {
        guard let service = await resolve() else { return nil }
        return await service.chartForLAN(symbol: symbol, range: range)
    }
}

private final class MainActorHomeBridge: LANHomeProviding, @unchecked Sendable {
    private weak var service: IoTService?

    init(service: IoTService) {
        self.service = service
    }

    func homeSnapshot() async -> LANHomeSnapshot {
        await MainActor.run {
            guard let service else { return .empty }

            return LANHomeSnapshot(
                rooms: service.rooms.map {
                    LANHomeSnapshot.RoomDTO(id: $0.id.uuidString, name: $0.name)
                },
                nodes: service.nodes.map {
                    LANHomeSnapshot.NodeDTO(
                        id: $0.id.uuidString,
                        name: $0.name,
                        clientID: $0.clientID,
                        roomID: $0.roomID?.uuidString,
                        isOnline: service.isOnline($0)
                    )
                },
                endpoints: service.endpoints.map { endpoint in
                    let state = service.state(for: endpoint)
                    return LANHomeSnapshot.EndpointDTO(
                        id: endpoint.id.uuidString,
                        nodeID: endpoint.nodeID.uuidString,
                        key: endpoint.key,
                        name: endpoint.name,
                        kind: endpoint.kind.rawValue,
                        isWritable: endpoint.isWritable,
                        rawValue: state?.rawValue,
                        updatedAt: state?.updatedAt
                    )
                },
                scenes: service.scenes.map {
                    LANHomeSnapshot.SceneDTO(
                        id: $0.id.uuidString,
                        name: $0.name,
                        icon: $0.icon,
                        actionCount: service.actions(for: $0).count
                    )
                },
                schedules: service.schedules.map {
                    LANHomeSnapshot.ScheduleDTO(
                        id: $0.id.uuidString,
                        name: $0.name,
                        sceneID: $0.sceneID.uuidString,
                        hour: $0.hour,
                        minute: $0.minute,
                        weekdays: $0.weekdays.sorted(),
                        isEnabled: $0.isEnabled
                    )
                }
            )
        }
    }

    func sendHomeCommand(endpointID: UUID, value: String) async -> Bool {
        await MainActor.run {
            guard let service,
                  let endpoint = service.endpoints.first(where: { $0.id == endpointID }),
                  endpoint.isWritable,
                  let node = service.nodes.first(where: { $0.id == endpoint.nodeID }) else {
                return false
            }

            service.sendCommand(node: node, endpoint: endpoint, value: IoTValue(raw: value))
            return true
        }
    }

    func runHomeScene(id: UUID) async -> Bool {
        await MainActor.run {
            guard let service,
                  let scene = service.scenes.first(where: { $0.id == id }) else {
                return false
            }

            return service.runScene(scene) > 0
        }
    }
}

private final class MainActorStatusBridge: LANStatusProviding, @unchecked Sendable {
    private let appVersion: String
    private let database: DatabaseManager
    private let moduleRegistry: ModuleRegistry

    init(
        appVersion: String,
        database: DatabaseManager,
        moduleRegistry: ModuleRegistry
    ) {
        self.appVersion = appVersion
        self.database = database
        self.moduleRegistry = moduleRegistry
    }

    func currentStatus() async -> LANHostStatusSnapshot {
        let schemaVersion = (try? await database.schemaVersion()) ?? 0
        return await MainActor.run {
            let modules = moduleRegistry.entries.map { entry in
                LANHostStatusSnapshot.ModuleStatusDTO(
                    id: entry.id.rawValue,
                    title: entry.module.title,
                    availability: entry.module.availability.label,
                    status: entry.status.label
                )
            }
            return LANHostStatusSnapshot(
                version: appVersion,
                schemaVersion: schemaVersion,
                hostName: Host.current().localizedName ?? "Nexora Host",
                modules: modules
            )
        }
    }
}
