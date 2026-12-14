import Foundation

/// A connected MQTT transport. Implementations must be safe to call from any
/// thread; the broker serializes all state behind its own lock.
protocol MQTTClientTransport: AnyObject, Sendable {
    func send(_ data: Data)
    func close()
    func closeAfterSending(_ data: Data)
}

extension MQTTClientTransport {
    func closeAfterSending(_ data: Data) {
        send(data)
        close()
    }
}

struct MQTTClientIdentity: Equatable, Sendable {
    /// Stable node identifier used for topic ACLs.
    let nodeID: String
    /// Human-readable name shown in the Home UI.
    let displayName: String
}

protocol MQTTNodeAuthenticating: Sendable {
    /// Verifies a node password and returns its identity. Synchronous on
    /// purpose: the broker authenticates from a small in-memory cache, so a
    /// CONNECT never blocks on SQLite.
    func authenticate(username: String, password: String) -> MQTTClientIdentity?
}

enum MQTTBrokerEvent: Equatable, Sendable {
    case connected(nodeID: String, clientID: String)
    case disconnected(nodeID: String, clientID: String)
    case published(nodeID: String, topic: String, payload: Data, retained: Bool)
}

typealias MQTTBrokerEventHandler = @Sendable (MQTTBrokerEvent) -> Void

/// A small, self-contained MQTT 3.1.1 broker.
///
/// Scope is intentionally limited to what Nexora needs for ≤10 home nodes:
/// QoS 0/1, retained messages, last will, keep-alive, clean sessions, and
/// `+` / `#` wildcards. There is no QoS 2, no persistent session store, no
/// clustering, and no MQTT 5. Every node may only publish and subscribe inside
/// `nexora/<nodeID>/`, which keeps one faulty firmware from touching another
/// room.
final class MQTTBroker: @unchecked Sendable {
    static let maximumRetainedMessages = 256
    static let maximumSubscriptionsPerClient = 32
    static let maximumClients = 16

    private struct Session {
        let id: UUID
        let transport: MQTTClientTransport
        var identity: MQTTClientIdentity?
        var clientID: String?
        var connected = false
        var cleanSession = true
        var keepAlive: UInt16 = 0
        var lastPacketAt: Date
        var subscriptions: [String: UInt8] = [:]
        var will: MQTTWill?
        var nextPacketID: UInt16 = 1
    }

    private struct RetainedMessage {
        let payload: Data
        let qos: UInt8
    }

    private struct PendingSend {
        let transport: MQTTClientTransport
        let data: Data?
        let closeAfter: Bool
    }

    private struct Output {
        var sends: [PendingSend] = []
        var events: [MQTTBrokerEvent] = []
    }

    private let authenticator: MQTTNodeAuthenticating
    private let eventHandler: MQTTBrokerEventHandler?
    private let logger: Logging
    private let lock = NSLock()

    private var sessions: [UUID: Session] = [:]
    private var retained: [String: RetainedMessage] = [:]
    private var retainedOrder: [String] = []

    init(
        authenticator: MQTTNodeAuthenticating,
        logger: Logging,
        eventHandler: MQTTBrokerEventHandler? = nil
    ) {
        self.authenticator = authenticator
        self.logger = logger
        self.eventHandler = eventHandler
    }

    // MARK: - Session lifecycle

    func register(sessionID: UUID, transport: MQTTClientTransport, now: Date = Date()) {
        lock.lock()
        sessions[sessionID] = Session(
            id: sessionID,
            transport: transport,
            lastPacketAt: now
        )
        lock.unlock()
    }

    func receive(_ packet: MQTTPacket, sessionID: UUID, now: Date = Date()) {
        let output = lock.withBrokerLock {
            handle(packet, sessionID: sessionID, now: now)
        }
        emit(output)
    }

    /// Called when the underlying socket closed without a DISCONNECT packet.
    func transportClosed(sessionID: UUID, now: Date = Date()) {
        let output = lock.withBrokerLock {
            var output = Output()
            closeAbnormally(sessionID: sessionID, now: now, closeTransport: false, output: &output)
            return output
        }
        emit(output)
    }

    /// Closes every session for a node without publishing its will. Used when a
    /// node is removed or its token is revoked.
    func disconnectNode(_ nodeID: String) {
        let output = lock.withBrokerLock {
            var output = Output()
            let ids = sessions
                .filter { $0.value.identity?.nodeID == nodeID }
                .map(\.key)

            for id in ids {
                guard let session = sessions.removeValue(forKey: id) else { continue }
                if session.connected, let identity = session.identity {
                    output.events.append(
                        .disconnected(
                            nodeID: identity.nodeID,
                            clientID: session.clientID ?? identity.nodeID
                        )
                    )
                }
                output.sends.append(
                    PendingSend(transport: session.transport, data: nil, closeAfter: true)
                )
            }

            return output
        }
        emit(output)
    }

    /// Closes sessions that stopped sending packets. One global scheduler calls
    /// this; there is no timer per node.
    @discardableResult
    func expireTimedOutSessions(now: Date = Date()) -> Int {
        let ids: [UUID] = lock.withBrokerLock {
            sessions.compactMap { id, session in
                if session.connected {
                    guard session.keepAlive > 0 else { return nil }
                    let limit = Double(session.keepAlive) * 1.5
                    return now.timeIntervalSince(session.lastPacketAt) > limit ? id : nil
                }
                return now.timeIntervalSince(session.lastPacketAt) > 10 ? id : nil
            }
        }

        guard !ids.isEmpty else { return 0 }

        let output = lock.withBrokerLock {
            var output = Output()
            for id in ids {
                closeAbnormally(sessionID: id, now: now, closeTransport: true, output: &output)
            }
            return output
        }

        emit(output)
        return ids.count
    }

    // MARK: - Host publish

    /// Publishes a message on behalf of the host UI. Host topics are not
    /// restricted by a node ACL.
    func publish(topic: String, payload: Data, qos: UInt8, retain: Bool) {
        guard MQTTCodec.isValidTopicName(topic) else {
            logger.warning("Rejected host MQTT publish to invalid topic.")
            return
        }

        let output = lock.withBrokerLock {
            var output = Output()
            storeRetainedIfNeeded(topic: topic, payload: payload, qos: qos, retain: retain)
            route(topic: topic, payload: payload, qos: qos, retainFlag: false, output: &output)
            return output
        }
        emit(output)
    }

    // MARK: - Introspection

    var connectedClientIDs: [String] {
        lock.withBrokerLock {
            sessions.values.compactMap { session in
                session.connected ? session.clientID : nil
            }
        }
    }

    var connectedCount: Int {
        lock.withBrokerLock {
            sessions.values.filter(\.connected).count
        }
    }

    var retainedTopicCount: Int {
        lock.withBrokerLock { retained.count }
    }

    // MARK: - Packet handling (lock held)

    private func handle(_ packet: MQTTPacket, sessionID: UUID, now: Date) -> Output {
        var output = Output()

        guard var session = sessions[sessionID] else { return output }

        switch packet {
        case .connect(let connect):
            handleConnect(connect, session: &session, now: now, output: &output)

        case .publish(let publish):
            guard session.connected, let identity = session.identity else {
                protocolViolation(sessionID: sessionID, reason: "PUBLISH before CONNECT", now: now, output: &output)
                return output
            }
            guard identity.nodeID == topicNodeID(for: publish.topic),
                  allowedPrefix(for: identity.nodeID).map({ publish.topic.hasPrefix($0) }) == true else {
                protocolViolation(sessionID: sessionID, reason: "PUBLISH outside node topic", now: now, output: &output)
                return output
            }

            session.lastPacketAt = now
            sessions[sessionID] = session

            storeRetainedIfNeeded(
                topic: publish.topic,
                payload: publish.payload,
                qos: publish.qos,
                retain: publish.retain
            )
            output.events.append(
                .published(
                    nodeID: identity.nodeID,
                    topic: publish.topic,
                    payload: publish.payload,
                    retained: publish.retain
                )
            )

            if publish.qos == 1, let packetID = publish.packetID {
                output.sends.append(
                    PendingSend(
                        transport: session.transport,
                        data: MQTTCodec.encode(.puback(packetID)),
                        closeAfter: false
                    )
                )
            }

            route(
                topic: publish.topic,
                payload: publish.payload,
                qos: publish.qos,
                retainFlag: false,
                output: &output
            )

        case .subscribe(let subscribe):
            guard session.connected, let identity = session.identity else {
                protocolViolation(sessionID: sessionID, reason: "SUBSCRIBE before CONNECT", now: now, output: &output)
                return output
            }

            session.lastPacketAt = now
            handleSubscribe(
                subscribe,
                session: &session,
                identity: identity,
                now: now,
                output: &output
            )

        case .unsubscribe(let unsubscribe):
            guard session.connected, let identity = session.identity else {
                protocolViolation(sessionID: sessionID, reason: "UNSUBSCRIBE before CONNECT", now: now, output: &output)
                return output
            }

            session.lastPacketAt = now
            for filter in unsubscribe.filters {
                if filter.hasPrefix(allowedPrefix(for: identity.nodeID) ?? "") {
                    session.subscriptions.removeValue(forKey: filter)
                }
            }
            sessions[sessionID] = session
            output.sends.append(
                PendingSend(
                    transport: session.transport,
                    data: MQTTCodec.encode(.unsuback(unsubscribe.packetID)),
                    closeAfter: false
                )
            )

        case .puback:
            session.lastPacketAt = now
            sessions[sessionID] = session

        case .pingreq:
            session.lastPacketAt = now
            sessions[sessionID] = session
            output.sends.append(
                PendingSend(
                    transport: session.transport,
                    data: MQTTCodec.encode(.pingresp),
                    closeAfter: false
                )
            )

        case .disconnect:
            session.will = nil
            sessions.removeValue(forKey: sessionID)
            if session.connected, let identity = session.identity {
                output.events.append(
                    .disconnected(
                        nodeID: identity.nodeID,
                        clientID: session.clientID ?? identity.nodeID
                    )
                )
            }
            output.sends.append(
                PendingSend(transport: session.transport, data: nil, closeAfter: true)
            )

        case .connack, .suback, .unsuback, .pingresp:
            protocolViolation(
                sessionID: sessionID,
                reason: "Unexpected server-to-client packet",
                now: now,
                output: &output
            )
        }

        return output
    }

    private func handleConnect(
        _ connect: MQTTConnect,
        session: inout Session,
        now: Date,
        output: inout Output
    ) {
        guard !session.connected else {
            protocolViolation(sessionID: session.id, reason: "Duplicate CONNECT", now: now, output: &output)
            return
        }

        let password = connect.password.flatMap { String(data: $0, encoding: .utf8) }

        guard let username = connect.username,
              let password,
              let identity = authenticator.authenticate(username: username, password: password) else {
            output.sends.append(
                PendingSend(
                    transport: session.transport,
                    data: MQTTCodec.encode(.connack(MQTTConnack.badCredentials)),
                    closeAfter: true
                )
            )
            sessions.removeValue(forKey: session.id)
            return
        }

        let prefix = allowedPrefix(for: identity.nodeID) ?? "nexora/\(identity.nodeID)/"
        if let will = connect.will, !will.topic.hasPrefix(prefix) {
            output.sends.append(
                PendingSend(
                    transport: session.transport,
                    data: MQTTCodec.encode(.connack(MQTTConnack.notAuthorized)),
                    closeAfter: true
                )
            )
            sessions.removeValue(forKey: session.id)
            return
        }

        let clientID = connect.clientID.isEmpty
            ? "anon-\(session.id.uuidString.prefix(8))"
            : connect.clientID

        let duplicates = sessions
            .filter { $0.key != session.id && $0.value.connected && $0.value.clientID == clientID }
            .map(\.key)

        for duplicateID in duplicates {
            guard let old = sessions.removeValue(forKey: duplicateID) else { continue }
            if let oldIdentity = old.identity {
                output.events.append(
                    .disconnected(nodeID: oldIdentity.nodeID, clientID: old.clientID ?? oldIdentity.nodeID)
                )
            }
            output.sends.append(
                PendingSend(transport: old.transport, data: nil, closeAfter: true)
            )
        }

        session.identity = identity
        session.clientID = clientID
        session.connected = true
        session.cleanSession = connect.cleanSession
        session.keepAlive = connect.keepAlive
        session.lastPacketAt = now
        session.will = connect.will
        session.subscriptions.removeAll()
        sessions[session.id] = session

        output.sends.append(
            PendingSend(
                transport: session.transport,
                data: MQTTCodec.encode(.connack(MQTTConnack.accepted)),
                closeAfter: false
            )
        )
        output.events.append(.connected(nodeID: identity.nodeID, clientID: clientID))
    }

    private func handleSubscribe(
        _ subscribe: MQTTSubscribe,
        session: inout Session,
        identity: MQTTClientIdentity,
        now: Date,
        output: inout Output
    ) {
        let prefix = allowedPrefix(for: identity.nodeID) ?? "nexora/\(identity.nodeID)/"
        var returnCodes: [UInt8] = []
        var accepted: [(filter: String, qos: UInt8)] = []

        for subscription in subscribe.subscriptions {
            guard subscription.filter.hasPrefix(prefix) else {
                returnCodes.append(0x80)
                continue
            }

            guard accepted.count < Self.maximumSubscriptionsPerClient else {
                returnCodes.append(0x80)
                continue
            }

            let granted = min(subscription.qos, 1)
            session.subscriptions[subscription.filter] = granted
            accepted.append((subscription.filter, granted))
            returnCodes.append(granted)
        }

        sessions[session.id] = session

        output.sends.append(
            PendingSend(
                transport: session.transport,
                data: MQTTCodec.encode(
                    .suback(MQTTSuback(packetID: subscribe.packetID, returnCodes: returnCodes))
                ),
                closeAfter: false
            )
        )

        for subscription in accepted {
            for topic in retainedOrder {
                guard let retainedMessage = retained[topic],
                      MQTTCodec.topicMatches(filter: subscription.filter, topic: topic) else {
                    continue
                }

                var current = sessions[session.id] ?? session
                let qos = min(retainedMessage.qos, subscription.qos)
                let packetID = qos > 0 ? nextPacketID(for: &current) : nil
                sessions[session.id] = current

                let publish = MQTTPublish(
                    topic: topic,
                    payload: retainedMessage.payload,
                    qos: qos,
                    retain: true,
                    dup: false,
                    packetID: packetID
                )
                output.sends.append(
                    PendingSend(
                        transport: current.transport,
                        data: MQTTCodec.encode(.publish(publish)),
                        closeAfter: false
                    )
                )
            }
        }
    }

    // MARK: - Routing (lock held)

    private func route(
        topic: String,
        payload: Data,
        qos: UInt8,
        retainFlag: Bool,
        output: inout Output
    ) {
        for id in Array(sessions.keys) {
            guard var session = sessions[id], session.connected else { continue }

            var effectiveQoS: UInt8?
            for (filter, granted) in session.subscriptions
            where MQTTCodec.topicMatches(filter: filter, topic: topic) {
                let candidate = min(qos, granted)
                effectiveQoS = max(effectiveQoS ?? 0, candidate)
            }

            guard let effectiveQoS else { continue }

            let packetID = effectiveQoS > 0 ? nextPacketID(for: &session) : nil
            sessions[id] = session

            let publish = MQTTPublish(
                topic: topic,
                payload: payload,
                qos: effectiveQoS,
                retain: retainFlag,
                dup: false,
                packetID: packetID
            )
            output.sends.append(
                PendingSend(
                    transport: session.transport,
                    data: MQTTCodec.encode(.publish(publish)),
                    closeAfter: false
                )
            )
        }
    }

    private func nextPacketID(for session: inout Session) -> UInt16 {
        var value = session.nextPacketID
        if value == 0 { value = 1 }
        session.nextPacketID = value == UInt16.max ? 1 : value + 1
        return value
    }

    private func storeRetainedIfNeeded(topic: String, payload: Data, qos: UInt8, retain: Bool) {
        guard retain else { return }

        if payload.isEmpty {
            retained.removeValue(forKey: topic)
            retainedOrder.removeAll { $0 == topic }
            return
        }

        if retained[topic] == nil {
            retainedOrder.append(topic)
        }
        retained[topic] = RetainedMessage(payload: payload, qos: qos)

        while retainedOrder.count > Self.maximumRetainedMessages {
            let oldest = retainedOrder.removeFirst()
            retained.removeValue(forKey: oldest)
        }
    }

    private func closeAbnormally(
        sessionID: UUID,
        now: Date,
        closeTransport: Bool,
        output: inout Output
    ) {
        guard let session = sessions.removeValue(forKey: sessionID) else { return }

        if session.connected, let identity = session.identity, let will = session.will {
            storeRetainedIfNeeded(
                topic: will.topic,
                payload: will.payload,
                qos: will.qos,
                retain: will.retain
            )
            output.events.append(
                .published(
                    nodeID: identity.nodeID,
                    topic: will.topic,
                    payload: will.payload,
                    retained: will.retain
                )
            )
            route(
                topic: will.topic,
                payload: will.payload,
                qos: will.qos,
                retainFlag: false,
                output: &output
            )
        }

        if session.connected, let identity = session.identity {
            output.events.append(
                .disconnected(
                    nodeID: identity.nodeID,
                    clientID: session.clientID ?? identity.nodeID
                )
            )
        }

        if closeTransport {
            output.sends.append(
                PendingSend(transport: session.transport, data: nil, closeAfter: true)
            )
        }
    }

    private func protocolViolation(
        sessionID: UUID,
        reason: String,
        now: Date,
        output: inout Output
    ) {
        logger.warning("MQTT protocol violation: \(reason)")
        closeAbnormally(sessionID: sessionID, now: now, closeTransport: true, output: &output)
    }

    private func emit(_ output: Output) {
        for send in output.sends {
            if let data = send.data {
                if send.closeAfter {
                    send.transport.closeAfterSending(data)
                } else {
                    send.transport.send(data)
                }
            } else if send.closeAfter {
                send.transport.close()
            }
        }

        if let eventHandler {
            for event in output.events {
                eventHandler(event)
            }
        }
    }

    private func allowedPrefix(for nodeID: String) -> String? {
        let trimmed = nodeID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else { return nil }
        return "nexora/\(trimmed)/"
    }

    private func topicNodeID(for topic: String) -> String? {
        let components = topic.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count >= 3, components[0] == "nexora" else { return nil }
        return String(components[1])
    }
}

private extension NSLock {
    func withBrokerLock<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
