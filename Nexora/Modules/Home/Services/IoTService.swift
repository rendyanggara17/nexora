import Foundation
import Observation

enum IoTServiceError: LocalizedError, Equatable {
    case invalidClientID
    case duplicateClientID
    case invalidName
    case duplicateRoomName
    case emptyScene
    case brokerNotRunning

    var errorDescription: String? {
        switch self {
        case .invalidClientID:
            return "Client ID must be 1–64 characters: lowercase letters, numbers, hyphen, or underscore."
        case .duplicateClientID:
            return "A node with that client ID already exists."
        case .invalidName:
            return "Name must not be empty."
        case .duplicateRoomName:
            return "A room with that name already exists."
        case .emptyScene:
            return "A scene needs at least one action."
        case .brokerNotRunning:
            return "The MQTT broker is not running."
        }
    }
}

/// Owns the Home MQTT broker, the node registry, and the in-memory view of the
/// latest endpoint state.
///
/// Only the newest value per endpoint is kept in memory. Telemetry history lives
/// in SQLite and is pruned in the background, so a long-running house does not
/// grow the app's resident memory.
@MainActor
@Observable
final class IoTService {
    enum BrokerState: Equatable {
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

    private(set) var brokerState: BrokerState = .stopped
    private(set) var nodes: [IoTNode] = []
    private(set) var endpoints: [IoTEndpoint] = []
    private(set) var states: [UUID: IoTEndpointState] = [:]
    private(set) var rooms: [IoTRoom] = []
    private(set) var scenes: [IoTScene] = []
    private(set) var sceneActions: [IoTSceneAction] = []
    private(set) var schedules: [IoTSchedule] = []
    private(set) var connectedClientIDs: Set<String> = []
    private(set) var lastErrorMessage: String?
    private(set) var lastEventAt: Date?

    private let logger: Logging
    private let configuration: ConfigurationManager
    private let repository: IoTRepository
    private let authenticator: IoTNodeAuthenticator
    private let identityManager: TLSIdentityManager
    private let secrets: any DeviceSecretGenerating

    private var broker: MQTTBroker?
    private var server: MQTTNetworkServer?
    private var cachedIdentity: LoadedTLSIdentity?
    private var retentionTask: Task<Void, Never>?
    private var lastTouchByNode: [UUID: Date] = [:]

    init(
        logger: Logging,
        configuration: ConfigurationManager,
        repository: IoTRepository,
        identityManager: TLSIdentityManager? = nil,
        secrets: any DeviceSecretGenerating = SystemDeviceSecretGenerator()
    ) {
        self.logger = logger
        self.configuration = configuration
        self.repository = repository
        self.authenticator = IoTNodeAuthenticator()
        self.identityManager = identityManager
            ?? TLSIdentityManager(store: KeychainTLSIdentityStore(), logger: logger)
        self.secrets = secrets
    }

    // MARK: - Derived state

    var isRunning: Bool {
        if case .running = brokerState { return true }
        return false
    }

    var connectedClientCount: Int {
        connectedClientIDs.count
    }

    var activeNodeCount: Int {
        nodes.filter { !$0.isRevoked }.count
    }

    func endpoints(for node: IoTNode) -> [IoTEndpoint] {
        endpoints
            .filter { $0.nodeID == node.id }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func state(for endpoint: IoTEndpoint) -> IoTEndpointState? {
        states[endpoint.id]
    }

    func isOnline(_ node: IoTNode) -> Bool {
        connectedClientIDs.contains(node.clientID)
    }

    func room(id: UUID?) -> IoTRoom? {
        guard let id else { return nil }
        return rooms.first { $0.id == id }
    }

    func roomName(for node: IoTNode) -> String? {
        room(id: node.roomID)?.name
    }

    func nodes(in roomID: UUID?) -> [IoTNode] {
        guard let roomID else { return nodes }
        return nodes.filter { $0.roomID == roomID }
    }

    func unassignedNodes() -> [IoTNode] {
        nodes.filter { $0.roomID == nil }
    }

    func actions(for scene: IoTScene) -> [IoTSceneAction] {
        sceneActions
            .filter { $0.sceneID == scene.id }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    func schedules(for scene: IoTScene) -> [IoTSchedule] {
        schedules.filter { $0.sceneID == scene.id }
    }

    func nextRun(for schedule: IoTSchedule, after date: Date = Date()) -> Date? {
        schedule.nextRun(after: date)
    }

    // MARK: - Lifecycle

    func startIfEnabled() async {
        await reload()
        startRetentionLoopIfNeeded()

        guard configuration.isMQTTBrokerEnabled else {
            brokerState = .stopped
            return
        }

        await start()
    }

    func start() async {
        switch brokerState {
        case .starting, .running:
            return
        case .stopped, .failed:
            break
        }

        brokerState = .starting
        lastErrorMessage = nil

        do {
            let identity: LoadedTLSIdentity
            if let cachedIdentity {
                identity = cachedIdentity
            } else {
                identity = try await identityManager.loadOrCreateIdentity(
                    lanIPAddresses: LANAddressUtilities.activeLANIPv4Addresses()
                )
                cachedIdentity = identity
            }

            let broker = MQTTBroker(
                authenticator: authenticator,
                logger: logger,
                eventHandler: { [weak self] event in
                    Task { @MainActor [weak self] in
                        self?.handle(event)
                    }
                }
            )
            let server = MQTTNetworkServer(broker: broker, logger: logger)
            let configuration = MQTTNetworkConfiguration(
                port: UInt16(self.configuration.mqttBrokerPort),
                bindScope: self.configuration.lanServerBindScope,
                tlsIdentity: identity.identity
            )

            let boundPort = try await server.start(configuration: configuration)

            self.broker = broker
            self.server = server
            brokerState = .running(port: boundPort)

            logger.notice(
                "MQTT broker started.",
                metadata: [
                    "port": "\(boundPort)",
                    "scope": self.configuration.lanServerBindScope.rawValue
                ]
            )
        } catch {
            server?.stop()
            server = nil
            broker = nil

            let message = error.localizedDescription
            lastErrorMessage = message
            brokerState = .failed(message)
            logger.error("MQTT broker failed to start: \(message)")
        }
    }

    func stop() {
        server?.stop()
        server = nil
        broker = nil
        brokerState = .stopped
        connectedClientIDs.removeAll()
        logger.info("MQTT broker stopped.")
    }

    func restart() async {
        stop()
        await start()
    }

    func setEnabled(_ enabled: Bool) async {
        configuration.isMQTTBrokerEnabled = enabled
        if enabled {
            await start()
        } else {
            stop()
        }
    }

    func updatePort(_ port: Int) async {
        configuration.mqttBrokerPort = port
        if isRunning {
            await restart()
        }
    }

    func shutdown() async {
        retentionTask?.cancel()
        retentionTask = nil
        stop()
        nodes = []
        endpoints = []
        states = [:]
        rooms = []
        scenes = []
        sceneActions = []
        schedules = []
        lastTouchByNode = [:]
    }

    // MARK: - Node registry

    func reload() async {
        do {
            nodes = try await repository.allNodes()
            let credentials = try await repository.activeCredentials()
            authenticator.replace(credentials)
            endpoints = try await repository.allEndpoints()
            states = try await repository.states()
            rooms = try await repository.allRooms()
            scenes = try await repository.allScenes()
            sceneActions = try await repository.allSceneActions()
            schedules = try await repository.allSchedules()

            if let broker {
                connectedClientIDs = Set(broker.connectedClientIDs)
            }
        } catch {
            report("The Home node list could not be loaded.", error: error)
        }
    }

    @discardableResult
    func provisionNode(name: String, clientID: String, roomID: UUID? = nil) async throws -> String {
        guard let normalized = Self.normalizedClientID(clientID) else {
            throw IoTServiceError.invalidClientID
        }

        if try await repository.node(clientID: normalized) != nil {
            throw IoTServiceError.duplicateClientID
        }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = secrets.makeCredentialToken()
        let timestamp = Date()
        let node = IoTNode(
            id: UUID(),
            clientID: normalized,
            name: trimmedName.isEmpty ? normalized : trimmedName,
            createdAt: timestamp,
            lastSeenAt: nil,
            revokedAt: nil,
            roomID: roomID
        )

        try await repository.createNode(node, tokenHash: DeviceSecretHasher.hash(token))
        await reload()
        logger.info("Provisioned MQTT node.", metadata: ["clientID": normalized])

        return token
    }

    func removeNode(_ node: IoTNode) async {
        broker?.disconnectNode(node.clientID)
        connectedClientIDs.remove(node.clientID)

        do {
            try await repository.deleteNode(id: node.id)
            lastTouchByNode.removeValue(forKey: node.id)
            await reload()
            logger.info("Removed MQTT node.", metadata: ["clientID": node.clientID])
        } catch {
            report("The Home node could not be removed.", error: error)
        }
    }

    // MARK: - Rooms

    @discardableResult
    func createRoom(name: String) async throws -> IoTRoom {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw IoTServiceError.invalidName }

        if rooms.contains(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            throw IoTServiceError.duplicateRoomName
        }

        let room = IoTRoom(
            id: UUID(),
            name: trimmed,
            sortOrder: (rooms.map(\.sortOrder).max() ?? -1) + 1,
            createdAt: Date()
        )

        try await repository.createRoom(room)
        rooms.append(room)
        rooms.sort { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
        return room
    }

    func deleteRoom(_ room: IoTRoom) async {
        do {
            try await repository.deleteRoom(id: room.id)
            for index in nodes.indices where nodes[index].roomID == room.id {
                nodes[index].roomID = nil
            }
            rooms.removeAll { $0.id == room.id }
        } catch {
            report("The room could not be removed.", error: error)
        }
    }

    func assignRoom(_ room: IoTRoom?, to node: IoTNode) async {
        do {
            try await repository.assignRoom(nodeID: node.id, roomID: room?.id)
            if let index = nodes.firstIndex(where: { $0.id == node.id }) {
                nodes[index].roomID = room?.id
            }
        } catch {
            report("The room could not be assigned.", error: error)
        }
    }

    // MARK: - Scenes

    @discardableResult
    func createScene(
        name: String,
        icon: String,
        selections: [(endpointID: UUID, value: IoTValue)]
    ) async throws -> IoTScene {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw IoTServiceError.invalidName }
        guard !selections.isEmpty else { throw IoTServiceError.emptyScene }

        let scene = IoTScene(
            id: UUID(),
            name: trimmed,
            icon: icon.isEmpty ? "sparkles" : icon,
            createdAt: Date()
        )

        let actions = selections.enumerated().map { index, selection in
            IoTSceneAction(
                id: UUID(),
                sceneID: scene.id,
                endpointID: selection.endpointID,
                rawValue: selection.value.rawValue,
                sortOrder: index
            )
        }

        try await repository.createScene(scene, actions: actions)
        scenes.append(scene)
        scenes.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        sceneActions.append(contentsOf: actions)
        return scene
    }

    func deleteScene(_ scene: IoTScene) async {
        do {
            try await repository.deleteScene(id: scene.id)
            scenes.removeAll { $0.id == scene.id }
            sceneActions.removeAll { $0.sceneID == scene.id }
            schedules.removeAll { $0.sceneID == scene.id }
        } catch {
            report("The scene could not be removed.", error: error)
        }
    }

    /// Sends every action in the scene. Returns how many commands were sent.
    @discardableResult
    func runScene(_ scene: IoTScene) -> Int {
        var sent = 0

        for action in actions(for: scene) {
            guard let endpoint = endpoints.first(where: { $0.id == action.endpointID }),
                  endpoint.isWritable,
                  let node = nodes.first(where: { $0.id == endpoint.nodeID }) else {
                continue
            }

            if performCommand(node: node, endpoint: endpoint, value: action.value) {
                sent += 1
            }
        }

        return sent
    }

    // MARK: - Schedules

    @discardableResult
    func createSchedule(
        name: String,
        scene: IoTScene,
        hour: Int,
        minute: Int,
        weekdays: Set<Int>
    ) async throws -> IoTSchedule {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw IoTServiceError.invalidName }

        let schedule = IoTSchedule(
            id: UUID(),
            name: trimmed,
            sceneID: scene.id,
            hour: min(max(hour, 0), 23),
            minute: min(max(minute, 0), 59),
            weekdays: weekdays,
            isEnabled: true,
            lastRunAt: nil,
            createdAt: Date()
        )

        try await repository.createSchedule(schedule)
        schedules.append(schedule)
        schedules.sort { ($0.hour, $0.minute, $0.name) < ($1.hour, $1.minute, $1.name) }
        return schedule
    }

    func setScheduleEnabled(_ schedule: IoTSchedule, enabled: Bool) async {
        do {
            try await repository.setScheduleEnabled(id: schedule.id, enabled: enabled)
            if let index = schedules.firstIndex(where: { $0.id == schedule.id }) {
                schedules[index].isEnabled = enabled
            }
        } catch {
            report("The schedule could not be updated.", error: error)
        }
    }

    func deleteSchedule(_ schedule: IoTSchedule) async {
        do {
            try await repository.deleteSchedule(id: schedule.id)
            schedules.removeAll { $0.id == schedule.id }
        } catch {
            report("The schedule could not be removed.", error: error)
        }
    }

    // MARK: - Commands

    func sendCommand(node: IoTNode, endpoint: IoTEndpoint, value: IoTValue) {
        _ = performCommand(node: node, endpoint: endpoint, value: value)
    }

    @discardableResult
    private func performCommand(node: IoTNode, endpoint: IoTEndpoint, value: IoTValue) -> Bool {
        guard endpoint.isWritable else { return false }
        guard let broker, isRunning else {
            report("The MQTT broker is not running.", error: IoTServiceError.brokerNotRunning)
            return false
        }

        let commandID = UUID()
        let timestamp = Date()
        let expiresAt = timestamp.addingTimeInterval(10)
        let payload = IoTValue.commandPayload(id: commandID, value: value, expiresAt: expiresAt)

        broker.publish(
            topic: "nexora/\(node.clientID)/\(endpoint.key)/set",
            payload: payload,
            qos: 1,
            retain: false
        )

        // Optimistic display only; the node's next state message is the source
        // of truth and will overwrite this value.
        states[endpoint.id] = IoTEndpointState(
            endpointID: endpoint.id,
            rawValue: value.rawValue,
            updatedAt: timestamp
        )

        let command = IoTCommand(
            id: commandID,
            nodeID: node.id,
            endpointKey: endpoint.key,
            payload: String(data: payload, encoding: .utf8) ?? "",
            status: .pending,
            createdAt: timestamp,
            expiresAt: expiresAt,
            acknowledgedAt: nil
        )

        Task { [repository] in
            try? await repository.createCommand(command)
        }

        return true
    }

    // MARK: - Broker events

    private func handle(_ event: MQTTBrokerEvent) {
        lastEventAt = Date()

        switch event {
        case .connected(let nodeID, _):
            connectedClientIDs.insert(nodeID)
            if let node = nodes.first(where: { $0.clientID == nodeID }) {
                touch(node, force: true)
            }

        case .disconnected(let nodeID, _):
            connectedClientIDs.remove(nodeID)

        case .published(let nodeID, let topic, let payload, _):
            Task { [weak self] in
                await self?.handlePublished(nodeID: nodeID, topic: topic, payload: payload)
            }
        }
    }

    private func handlePublished(nodeID: String, topic: String, payload: Data) async {
        guard let node = nodes.first(where: { $0.clientID == nodeID }) else { return }

        let components = topic.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard components.count >= 3,
              components[0] == "nexora",
              components[1] == node.clientID else {
            return
        }

        let raw = String(data: payload, encoding: .utf8) ?? ""

        switch components.last ?? "" {
        case "availability":
            if raw.lowercased() == "online" {
                connectedClientIDs.insert(node.clientID)
            } else if raw.lowercased() == "offline" {
                connectedClientIDs.remove(node.clientID)
            }
            touch(node)

        case "state":
            guard components.count >= 4 else { return }
            let key = components[2..<(components.count - 1)].joined(separator: "/")
            guard !key.isEmpty else { return }

            let timestamp = Date()
            let value = IoTValue(raw: raw)
            let kind = IoTEndpoint.kind(forKey: key, value: value)

            do {
                let endpoint = try await repository.upsertEndpoint(
                    nodeID: node.id,
                    key: key,
                    name: IoTEndpoint.displayName(forKey: key),
                    kind: kind,
                    unit: nil,
                    writable: kind.isWritable,
                    at: timestamp
                )

                if let index = endpoints.firstIndex(where: { $0.id == endpoint.id }) {
                    endpoints[index] = endpoint
                } else {
                    endpoints.append(endpoint)
                }

                try await repository.saveState(
                    endpointID: endpoint.id,
                    rawValue: raw,
                    at: timestamp
                )
                states[endpoint.id] = IoTEndpointState(
                    endpointID: endpoint.id,
                    rawValue: raw,
                    updatedAt: timestamp
                )
                try await repository.recordEvent(
                    nodeID: node.id,
                    topic: topic,
                    payload: raw,
                    at: timestamp
                )
                touch(node)
            } catch {
                report("A Home state update could not be stored.", error: error)
            }

        case "ack":
            guard let data = raw.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let identifier = object["id"] as? String,
                  let commandID = UUID(uuidString: identifier) else {
                return
            }
            try? await repository.acknowledgeCommand(id: commandID, at: Date())

        default:
            break
        }
    }

    private func touch(_ node: IoTNode, force: Bool = false) {
        let timestamp = Date()

        if !force, let last = lastTouchByNode[node.id],
           timestamp.timeIntervalSince(last) < 30 {
            return
        }

        lastTouchByNode[node.id] = timestamp

        if let index = nodes.firstIndex(where: { $0.id == node.id }) {
            nodes[index].lastSeenAt = timestamp
        }

        Task { [repository] in
            try? await repository.updateLastSeen(nodeID: node.id, at: timestamp)
        }
    }

    // MARK: - Retention

    private func startRetentionLoopIfNeeded() {
        guard retentionTask == nil else { return }

        retentionTask = Task { [weak self] in
            var tick = 0

            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard let self, !Task.isCancelled else { return }

                self.evaluateSchedules(at: Date())

                tick += 1
                if tick % 15 == 0 {
                    await self.pruneHistory()
                }
            }
        }
    }

    /// Runs any enabled schedule whose local time matches the current minute.
    /// `lastRunAt` prevents a second run during the same minute.
    func evaluateSchedules(at date: Date) {
        guard isRunning else { return }

        for schedule in schedules where schedule.isDue(at: date) {
            guard let scene = scenes.first(where: { $0.id == schedule.sceneID }),
                  !actions(for: scene).isEmpty else {
                continue
            }

            guard runScene(scene) > 0 else { continue }

            if let index = schedules.firstIndex(where: { $0.id == schedule.id }) {
                schedules[index].lastRunAt = date
            }

            let scheduleID = schedule.id
            Task { [repository] in
                try? await repository.markScheduleRun(id: scheduleID, at: date)
            }
        }
    }

    private func pruneHistory() async {
        let now = Date()
        try? await repository.pruneEvents(
            before: now.addingTimeInterval(-7 * 86_400),
            maxCount: 50_000
        )
        try? await repository.pruneCommands(
            before: now.addingTimeInterval(-86_400)
        )
    }

    // MARK: - Helpers

    nonisolated static func normalizedClientID(_ raw: String) -> String? {
        let lowered = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard (1...64).contains(lowered.count) else { return nil }

        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_")
        guard lowered.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }

        return lowered
    }

    private func report(_ message: String, error: Error? = nil) {
        let detail = error.map { "\(message) \($0.localizedDescription)" } ?? message
        lastErrorMessage = detail
        logger.error(detail)
    }
}
