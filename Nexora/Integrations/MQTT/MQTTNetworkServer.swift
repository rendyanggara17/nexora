import Foundation
import Network
import Security

enum MQTTNetworkError: LocalizedError {
    case invalidPort(Int)
    case listenerFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidPort(let port):
            return "MQTT port \(port) is not valid."
        case .listenerFailed(let detail):
            return "MQTT broker could not start: \(detail)"
        }
    }
}

struct MQTTNetworkConfiguration {
    let port: UInt16
    let bindScope: LANBindScope
    let tlsIdentity: SecIdentity?
}

/// Swift-only MQTT transport built directly on `Network.framework`.
///
/// It enforces the same LAN/loopback peer policy as the HTTPS server, caps
/// connection and buffering sizes, and uses one shared keep-alive timer for all
/// nodes instead of a timer per connection.
final class MQTTNetworkServer: @unchecked Sendable {
    static let maximumConnections = 16
    static let maximumBufferBytes = 32 * 1024
    static let keepAliveCheckInterval: TimeInterval = 5

    private final class Connection: @unchecked Sendable {
        let id: UUID
        let transport: MQTTNetworkTransport
        let remoteIP: String

        private let lock = NSLock()
        private var closed = false

        /// Only touched on the server queue.
        var buffer = Data()

        init(id: UUID, transport: MQTTNetworkTransport, remoteIP: String) {
            self.id = id
            self.transport = transport
            self.remoteIP = remoteIP
        }

        func markClosed() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !closed else { return false }
            closed = true
            return true
        }

        var isClosed: Bool {
            lock.lock()
            defer { lock.unlock() }
            return closed
        }
    }

    private let broker: MQTTBroker
    private let logger: Logging
    private let queue = DispatchQueue(label: "com.nexora.app.mqtt.server", qos: .userInitiated)
    private let lock = NSLock()

    private var listener: NWListener?
    private var connections: [ObjectIdentifier: Connection] = [:]
    private var bindScope: LANBindScope = .lan
    private var keepAliveTimer: DispatchSourceTimer?

    init(broker: MQTTBroker, logger: Logging) {
        self.broker = broker
        self.logger = logger
    }

    // MARK: - Lifecycle

    func start(configuration: MQTTNetworkConfiguration) async throws -> UInt16 {
        stop()

        let parameters = makeParameters(
            tlsIdentity: configuration.tlsIdentity,
            bindScope: configuration.bindScope,
            port: configuration.port
        )

        let nwPort: NWEndpoint.Port
        if configuration.port == 0 {
            nwPort = .any
        } else if let explicit = NWEndpoint.Port(rawValue: configuration.port) {
            nwPort = explicit
        } else {
            throw MQTTNetworkError.invalidPort(Int(configuration.port))
        }

        let listener: NWListener
        if configuration.bindScope == .loopbackOnly, configuration.port > 0 {
            listener = try NWListener(using: parameters)
        } else {
            listener = try NWListener(using: parameters, on: nwPort)
        }

        lock.lock()
        self.listener = listener
        self.bindScope = configuration.bindScope
        lock.unlock()

        return try await withCheckedThrowingContinuation { continuation in
            let gate = MQTTResumeGate()

            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    let boundPort = listener.port?.rawValue ?? configuration.port
                    gate.resumeOnce {
                        continuation.resume(returning: boundPort)
                    }
                case .failed(let error):
                    let message = error.localizedDescription
                    self?.logger.error("MQTT listener failed: \(message)")
                    listener.cancel()
                    gate.resumeOnce {
                        continuation.resume(throwing: MQTTNetworkError.listenerFailed(message))
                    }
                case .cancelled:
                    gate.resumeOnce {
                        continuation.resume(throwing: MQTTNetworkError.listenerFailed("Listener was cancelled."))
                    }
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }

            listener.start(queue: self.queue)
            self.startKeepAliveTimer()
        }
    }

    func stop() {
        lock.lock()
        let listener = self.listener
        let contexts = Array(connections.values)
        let timer = keepAliveTimer
        self.listener = nil
        self.keepAliveTimer = nil
        connections.removeAll()
        lock.unlock()

        timer?.setEventHandler {}
        timer?.cancel()

        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()

        for context in contexts {
            guard context.markClosed() else { continue }
            broker.transportClosed(sessionID: context.id)
            context.transport.close()
        }
    }

    // MARK: - Connections

    private func accept(_ connection: NWConnection) {
        let scope = lock.withMQTTLock { bindScope }

        guard LANAddressUtilities.isAllowedRemoteEndpoint(connection.endpoint, scope: scope) else {
            logger.warning(
                "Rejected MQTT connection outside allowed LAN scope.",
                metadata: [
                    "ip": LANAddressUtilities.normalizedIPString(from: connection.endpoint),
                    "scope": scope.rawValue
                ]
            )
            connection.cancel()
            return
        }

        let transport = MQTTNetworkTransport(connection: connection)
        let context = Connection(
            id: UUID(),
            transport: transport,
            remoteIP: LANAddressUtilities.normalizedIPString(from: connection.endpoint)
        )

        let accepted = lock.withMQTTLock { () -> Bool in
            guard connections.count < Self.maximumConnections else { return false }
            connections[ObjectIdentifier(connection)] = context
            return true
        }

        guard accepted else {
            logger.warning("Rejected MQTT connection: client limit reached.")
            connection.cancel()
            return
        }

        broker.register(sessionID: context.id, transport: transport)

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.receiveNext(context)
            case .failed, .cancelled:
                self?.cleanup(context)
            default:
                break
            }
        }

        connection.start(queue: queue)
    }

    private func receiveNext(_ context: Connection) {
        context.transport.connection.receive(
            minimumIncompleteLength: 1,
            maximumLength: 64 * 1024
        ) { [weak self] data, _, isComplete, error in
            guard let self, !context.isClosed else { return }

            if let data, !data.isEmpty {
                context.buffer.append(data)

                if context.buffer.count > Self.maximumBufferBytes {
                    self.close(context, reason: "receive buffer exceeded \(Self.maximumBufferBytes) bytes")
                    return
                }
            }

            do {
                while let length = try MQTTCodec.frameLength(in: context.buffer) {
                    let frame = Data(context.buffer.prefix(length))
                    context.buffer.removeFirst(length)
                    let packet = try MQTTCodec.decode(frame)
                    self.broker.receive(packet, sessionID: context.id)
                }
            } catch {
                self.close(context, reason: error.localizedDescription)
                return
            }

            if isComplete || error != nil {
                self.cleanup(context)
                return
            }

            self.receiveNext(context)
        }
    }

    private func close(_ context: Connection, reason: String) {
        logger.warning(
            "Closing MQTT connection.",
            metadata: ["ip": context.remoteIP, "reason": reason]
        )
        context.transport.close()
        cleanup(context)
    }

    private func cleanup(_ context: Connection) {
        guard context.markClosed() else { return }

        lock.withMQTTLock {
            connections.removeValue(forKey: ObjectIdentifier(context.transport.connection))
        }

        broker.transportClosed(sessionID: context.id)
        context.transport.close()
    }

    // MARK: - Keep-alive

    private func startKeepAliveTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(
            deadline: .now() + Self.keepAliveCheckInterval,
            repeating: Self.keepAliveCheckInterval
        )
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let expired = self.broker.expireTimedOutSessions(now: Date())
            if expired > 0 {
                self.logger.info("Expired \(expired) idle MQTT session(s).")
            }
        }
        timer.resume()

        lock.withMQTTLock {
            keepAliveTimer?.cancel()
            keepAliveTimer = timer
        }
    }

    // MARK: - Parameters

    private func makeParameters(
        tlsIdentity: SecIdentity?,
        bindScope: LANBindScope,
        port: UInt16
    ) -> NWParameters {
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true

        let parameters: NWParameters
        if let tlsIdentity {
            let tlsOptions = NWProtocolTLS.Options()
            if let secIdentity = sec_identity_create(tlsIdentity) {
                sec_protocol_options_set_local_identity(
                    tlsOptions.securityProtocolOptions,
                    secIdentity
                )
            }
            sec_protocol_options_set_min_tls_protocol_version(
                tlsOptions.securityProtocolOptions,
                .TLSv12
            )
            parameters = NWParameters(tls: tlsOptions, tcp: tcpOptions)
        } else {
            parameters = NWParameters(tls: nil, tcp: tcpOptions)
        }

        parameters.includePeerToPeer = false
        parameters.prohibitedInterfaceTypes = [.cellular]
        parameters.allowLocalEndpointReuse = true

        if bindScope == .loopbackOnly, port > 0, let nwPort = NWEndpoint.Port(rawValue: port) {
            parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
        }

        return parameters
    }
}

/// Owns the `NWConnection` and adapts it to the broker's transport contract.
final class MQTTNetworkTransport: MQTTClientTransport, @unchecked Sendable {
    let connection: NWConnection

    init(connection: NWConnection) {
        self.connection = connection
    }

    func send(_ data: Data) {
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    func close() {
        connection.cancel()
    }

    func closeAfterSending(_ data: Data) {
        connection.send(content: data, completion: .contentProcessed { [weak connection] _ in
            connection?.cancel()
        })
    }
}

private final class MQTTResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var didResume = false

    func resumeOnce(_ block: () -> Void) {
        let shouldRun = lock.withMQTTLock { () -> Bool in
            guard !didResume else { return false }
            didResume = true
            return true
        }

        if shouldRun {
            block()
        }
    }
}

private extension NSLock {
    func withMQTTLock<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
