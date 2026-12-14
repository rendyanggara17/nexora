@testable import Nexora
import XCTest

final class MQTTBrokerTests: XCTestCase {
    private var broker: MQTTBroker!
    private var authenticator: MQTTTestAuthenticator!
    private var events: MQTTEventBox!

    override func setUp() {
        super.setUp()

        events = MQTTEventBox()
        authenticator = MQTTTestAuthenticator()
        authenticator.add(
            username: "esp32-kamar",
            password: "secret",
            identity: MQTTClientIdentity(nodeID: "esp32-kamar", displayName: "Kamar")
        )
        authenticator.add(
            username: "esp32-dapur",
            password: "secret",
            identity: MQTTClientIdentity(nodeID: "esp32-dapur", displayName: "Dapur")
        )

        broker = MQTTBroker(
            authenticator: authenticator,
            logger: TestLogger(),
            eventHandler: { [events] event in
                events?.append(event)
            }
        )
    }

    func testConnectAuthenticatesAndSendsConnack() {
        let transport = MQTTTestTransport()
        let sessionID = UUID()

        connect(transport, sessionID: sessionID, username: "esp32-kamar")

        XCTAssertEqual(transport.packets().first, .connack(MQTTConnack.accepted))
        XCTAssertTrue(events.events.contains(.connected(nodeID: "esp32-kamar", clientID: "esp32-kamar")))
        XCTAssertEqual(broker.connectedCount, 1)
    }

    func testBadCredentialsAreRejectedAndSocketCloses() {
        let transport = MQTTTestTransport()
        let sessionID = UUID()

        broker.register(sessionID: sessionID, transport: transport)
        broker.receive(
            .connect(
                MQTTConnect(
                    clientID: "esp32-kamar",
                    cleanSession: true,
                    keepAlive: 30,
                    username: "esp32-kamar",
                    password: Data("wrong".utf8),
                    will: nil
                )
            ),
            sessionID: sessionID
        )

        XCTAssertEqual(transport.packets().first, .connack(MQTTConnack.badCredentials))
        XCTAssertTrue(transport.isClosed)
        XCTAssertEqual(broker.connectedCount, 0)
        XCTAssertFalse(events.events.contains(where: { event in
            if case .connected = event { return true }
            return false
        }))
    }

    func testPublishIsAcknowledgedAndDeliveredToSubscriber() {
        let transport = MQTTTestTransport()
        let sessionID = UUID()

        connect(transport, sessionID: sessionID, username: "esp32-kamar")
        subscribe(
            transport,
            sessionID: sessionID,
            packetID: 1,
            filters: [("nexora/esp32-kamar/#", 1)]
        )
        transport.clear()

        broker.receive(
            .publish(
                MQTTPublish(
                    topic: "nexora/esp32-kamar/light/state",
                    payload: Data("true".utf8),
                    qos: 1,
                    retain: false,
                    dup: false,
                    packetID: 9
                )
            ),
            sessionID: sessionID
        )

        let packets = transport.packets()
        XCTAssertEqual(packets.first, .puback(9))

        let delivered = packets.compactMap { packet -> MQTTPublish? in
            if case .publish(let publish) = packet { return publish }
            return nil
        }.first

        XCTAssertEqual(delivered?.topic, "nexora/esp32-kamar/light/state")
        XCTAssertEqual(delivered?.payload, Data("true".utf8))
        XCTAssertEqual(delivered?.qos, 1)
        XCTAssertNotNil(delivered?.packetID)
        XCTAssertEqual(delivered?.retain, false)

        XCTAssertTrue(events.events.contains(.published(
            nodeID: "esp32-kamar",
            topic: "nexora/esp32-kamar/light/state",
            payload: Data("true".utf8),
            retained: false
        )))
    }

    func testRetainedMessageIsDeliveredOnSubscribe() {
        broker.publish(
            topic: "nexora/esp32-kamar/light/state",
            payload: Data("true".utf8),
            qos: 1,
            retain: true
        )
        XCTAssertEqual(broker.retainedTopicCount, 1)

        let transport = MQTTTestTransport()
        let sessionID = UUID()
        connect(transport, sessionID: sessionID, username: "esp32-kamar")
        transport.clear()

        subscribe(
            transport,
            sessionID: sessionID,
            packetID: 2,
            filters: [("nexora/esp32-kamar/#", 1)]
        )

        let delivered = transport.packets().compactMap { packet -> MQTTPublish? in
            if case .publish(let publish) = packet { return publish }
            return nil
        }.first

        XCTAssertEqual(delivered?.topic, "nexora/esp32-kamar/light/state")
        XCTAssertEqual(delivered?.payload, Data("true".utf8))
        XCTAssertEqual(delivered?.retain, true)
    }

    func testHostPublishReachesSubscribedNode() {
        let transport = MQTTTestTransport()
        let sessionID = UUID()
        connect(transport, sessionID: sessionID, username: "esp32-kamar")
        subscribe(
            transport,
            sessionID: sessionID,
            packetID: 3,
            filters: [("nexora/esp32-kamar/#", 1)]
        )
        transport.clear()

        broker.publish(
            topic: "nexora/esp32-kamar/light/set",
            payload: Data("false".utf8),
            qos: 1,
            retain: false
        )

        let delivered = transport.packets().compactMap { packet -> MQTTPublish? in
            if case .publish(let publish) = packet { return publish }
            return nil
        }.first

        XCTAssertEqual(delivered?.topic, "nexora/esp32-kamar/light/set")
        XCTAssertEqual(delivered?.payload, Data("false".utf8))
    }

    func testForeignPublishClosesSession() {
        let transport = MQTTTestTransport()
        let sessionID = UUID()
        connect(transport, sessionID: sessionID, username: "esp32-kamar")
        transport.clear()

        broker.receive(
            .publish(
                MQTTPublish(
                    topic: "nexora/esp32-dapur/light/state",
                    payload: Data("true".utf8),
                    qos: 0,
                    retain: false,
                    dup: false,
                    packetID: nil
                )
            ),
            sessionID: sessionID
        )

        XCTAssertTrue(transport.isClosed)
        XCTAssertTrue(transport.packets().isEmpty)
        XCTAssertEqual(broker.connectedCount, 0)
    }

    func testSubscribeOutsideNodePrefixIsRejected() {
        let transport = MQTTTestTransport()
        let sessionID = UUID()
        connect(transport, sessionID: sessionID, username: "esp32-kamar")
        transport.clear()

        subscribe(
            transport,
            sessionID: sessionID,
            packetID: 4,
            filters: [("nexora/+/state", 1)]
        )

        guard case .suback(let suback)? = transport.packets().first else {
            return XCTFail("Expected SUBACK")
        }
        XCTAssertEqual(suback.returnCodes, [0x80])
    }

    func testWillIsPublishedOnAbnormalClose() {
        let transport = MQTTTestTransport()
        let sessionID = UUID()
        let will = MQTTWill(
            topic: "nexora/esp32-kamar/availability",
            payload: Data("offline".utf8),
            qos: 1,
            retain: true
        )

        connect(transport, sessionID: sessionID, username: "esp32-kamar", will: will)
        broker.transportClosed(sessionID: sessionID)

        XCTAssertTrue(events.events.contains(.published(
            nodeID: "esp32-kamar",
            topic: "nexora/esp32-kamar/availability",
            payload: Data("offline".utf8),
            retained: true
        )))
        XCTAssertEqual(broker.retainedTopicCount, 1)
        XCTAssertEqual(broker.connectedCount, 0)
    }

    func testWillIsSuppressedOnGracefulDisconnect() {
        let transport = MQTTTestTransport()
        let sessionID = UUID()
        let will = MQTTWill(
            topic: "nexora/esp32-kamar/availability",
            payload: Data("offline".utf8),
            qos: 1,
            retain: true
        )

        connect(transport, sessionID: sessionID, username: "esp32-kamar", will: will)
        broker.receive(.disconnect, sessionID: sessionID)

        XCTAssertFalse(events.events.contains(where: { event in
            if case .published = event { return true }
            return false
        }))
        XCTAssertEqual(broker.retainedTopicCount, 0)
        XCTAssertTrue(transport.isClosed)
    }

    func testKeepAliveExpiresIdleSession() {
        let transport = MQTTTestTransport()
        let sessionID = UUID()
        let start = Date(timeIntervalSince1970: 1_000)

        connect(
            transport,
            sessionID: sessionID,
            username: "esp32-kamar",
            keepAlive: 10,
            now: start
        )

        XCTAssertEqual(broker.expireTimedOutSessions(now: start.addingTimeInterval(10)), 0)
        XCTAssertEqual(broker.expireTimedOutSessions(now: start.addingTimeInterval(20)), 1)
        XCTAssertTrue(transport.isClosed)
    }

    func testDuplicateClientIDReplacesOldSession() {
        let first = MQTTTestTransport()
        let second = MQTTTestTransport()
        let firstID = UUID()
        let secondID = UUID()

        connect(first, sessionID: firstID, username: "esp32-kamar", clientID: "shared")
        connect(second, sessionID: secondID, username: "esp32-kamar", clientID: "shared")

        XCTAssertTrue(first.isClosed)
        XCTAssertEqual(second.packets().first, .connack(MQTTConnack.accepted))
        XCTAssertEqual(broker.connectedCount, 1)
    }

    // MARK: - Helpers

    private func connect(
        _ transport: MQTTTestTransport,
        sessionID: UUID,
        username: String,
        clientID: String? = nil,
        keepAlive: UInt16 = 30,
        will: MQTTWill? = nil,
        now: Date = Date()
    ) {
        broker.register(sessionID: sessionID, transport: transport, now: now)
        broker.receive(
            .connect(
                MQTTConnect(
                    clientID: clientID ?? username,
                    cleanSession: true,
                    keepAlive: keepAlive,
                    username: username,
                    password: Data("secret".utf8),
                    will: will
                )
            ),
            sessionID: sessionID,
            now: now
        )
    }

    private func subscribe(
        _ transport: MQTTTestTransport,
        sessionID: UUID,
        packetID: UInt16,
        filters: [(String, UInt8)]
    ) {
        broker.receive(
            .subscribe(
                MQTTSubscribe(
                    packetID: packetID,
                    subscriptions: filters.map { MQTTSubscription(filter: $0.0, qos: $0.1) }
                )
            ),
            sessionID: sessionID
        )
    }
}

// MARK: - Test doubles

final class MQTTTestTransport: MQTTClientTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Data] = []
    private var closed = false

    func send(_ data: Data) {
        lock.lock()
        storage.append(data)
        lock.unlock()
    }

    func close() {
        lock.lock()
        closed = true
        lock.unlock()
    }

    func closeAfterSending(_ data: Data) {
        send(data)
        close()
    }

    var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    func clear() {
        lock.lock()
        storage.removeAll()
        lock.unlock()
    }

    func packets() -> [MQTTPacket] {
        lock.lock()
        let data = storage
        lock.unlock()
        return data.compactMap { try? MQTTCodec.decode($0) }
    }
}

final class MQTTEventBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [MQTTBrokerEvent] = []

    func append(_ event: MQTTBrokerEvent) {
        lock.lock()
        storage.append(event)
        lock.unlock()
    }

    var events: [MQTTBrokerEvent] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

final class MQTTTestAuthenticator: MQTTNodeAuthenticating, @unchecked Sendable {
    private struct Entry {
        let password: String
        let identity: MQTTClientIdentity
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    func add(username: String, password: String, identity: MQTTClientIdentity) {
        lock.lock()
        entries[username.lowercased()] = Entry(password: password, identity: identity)
        lock.unlock()
    }

    func authenticate(username: String, password: String) -> MQTTClientIdentity? {
        lock.lock()
        let entry = entries[username.lowercased()]
        lock.unlock()

        guard let entry, entry.password == password else { return nil }
        return entry.identity
    }
}
