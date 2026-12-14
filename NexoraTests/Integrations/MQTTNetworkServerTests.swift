@testable import Nexora
import Network
import XCTest

final class MQTTNetworkServerTests: XCTestCase {
    func testLoopbackClientConnectsAndReceivesConnack() async throws {
        let authenticator = MQTTTestAuthenticator()
        authenticator.add(
            username: "esp32-kamar",
            password: "secret",
            identity: MQTTClientIdentity(nodeID: "esp32-kamar", displayName: "Kamar")
        )

        let events = MQTTEventBox()
        let broker = MQTTBroker(
            authenticator: authenticator,
            logger: TestLogger(),
            eventHandler: { events.append($0) }
        )
        let server = MQTTNetworkServer(broker: broker, logger: TestLogger())
        let port = try await server.start(
            configuration: MQTTNetworkConfiguration(
                port: 0,
                bindScope: .lan,
                tlsIdentity: nil
            )
        )
        defer { server.stop() }

        let connection = NWConnection(
            host: .ipv4(.loopback),
            port: NWEndpoint.Port(rawValue: port)!,
            using: .tcp
        )
        defer { connection.cancel() }

        try await waitUntilReady(connection)

        let connect = MQTTCodec.encode(
            .connect(
                MQTTConnect(
                    clientID: "esp32-kamar",
                    cleanSession: true,
                    keepAlive: 30,
                    username: "esp32-kamar",
                    password: Data("secret".utf8),
                    will: nil
                )
            )
        )

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: connect, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }

        var buffer = Data()
        while try MQTTCodec.frameLength(in: buffer) == nil {
            buffer.append(try await receiveOnce(connection))
        }

        let packet = try MQTTCodec.decode(buffer)
        XCTAssertEqual(packet, .connack(MQTTConnack.accepted))
        XCTAssertTrue(
            events.events.contains(.connected(nodeID: "esp32-kamar", clientID: "esp32-kamar"))
        )
    }

    private func waitUntilReady(_ connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let gate = MQTTTestResumeGate()

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    gate.resumeOnce { continuation.resume() }
                case .failed(let error):
                    gate.resumeOnce { continuation.resume(throwing: error) }
                case .cancelled:
                    gate.resumeOnce {
                        continuation.resume(throwing: MQTTNetworkError.listenerFailed("Test connection was cancelled."))
                    }
                default:
                    break
                }
            }

            connection.start(queue: DispatchQueue(label: "MQTTNetworkServerTests.client"))
        }
    }

    private func receiveOnce(_ connection: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: data ?? Data())
                }
            }
        }
    }
}

private final class MQTTTestResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var didResume = false

    func resumeOnce(_ block: () -> Void) {
        lock.lock()
        guard !didResume else {
            lock.unlock()
            return
        }
        didResume = true
        lock.unlock()
        block()
    }
}
