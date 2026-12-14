@testable import Nexora
import XCTest

final class IoTRepositoryTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var repository: IoTRepository!

    override func setUp() async throws {
        try await super.setUp()

        directory = try TestSupport.makeTemporaryDirectory()
        database = DatabaseManager(
            databaseURL: directory.appendingPathComponent("test.sqlite"),
            migrations: DatabaseMigrations.all,
            logger: TestLogger()
        )
        try await database.initialize()
        repository = IoTRepository(database: database)
    }

    override func tearDown() async throws {
        await database.close()

        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }

        try await super.tearDown()
    }

    func testNodeLifecycleAndActiveCredentials() async throws {
        let node = makeNode(clientID: "esp32-kamar", name: "Kamar")
        let tokenHash = DeviceSecretHasher.hash("nxr_test")

        try await repository.createNode(node, tokenHash: tokenHash)

        let nodes = try await repository.allNodes()
        XCTAssertEqual(nodes.count, 1)
        XCTAssertEqual(nodes.first?.clientID, "esp32-kamar")
        XCTAssertEqual(nodes.first?.name, "Kamar")

        let credentials = try await repository.activeCredentials()
        XCTAssertEqual(credentials.count, 1)
        XCTAssertEqual(credentials.first?.tokenHash, tokenHash)

        try await repository.deleteNode(id: node.id)
        let remainingNodes = try await repository.allNodes()
        let remainingCredentials = try await repository.activeCredentials()
        XCTAssertTrue(remainingNodes.isEmpty)
        XCTAssertTrue(remainingCredentials.isEmpty)
    }

    func testEndpointUpsertAndState() async throws {
        let node = makeNode(clientID: "esp32-kamar", name: "Kamar")
        try await repository.createNode(node, tokenHash: "hash")

        let first = try await repository.upsertEndpoint(
            nodeID: node.id,
            key: "light",
            name: "Light",
            kind: .toggle,
            unit: nil,
            writable: true,
            at: Date(timeIntervalSince1970: 100)
        )

        let second = try await repository.upsertEndpoint(
            nodeID: node.id,
            key: "light",
            name: "Lampu",
            kind: .toggle,
            unit: nil,
            writable: true,
            at: Date(timeIntervalSince1970: 200)
        )

        XCTAssertEqual(first.id, second.id)
        XCTAssertEqual(second.name, "Lampu")

        let endpoints = try await repository.allEndpoints()
        XCTAssertEqual(endpoints.count, 1)
        XCTAssertEqual(endpoints.first?.updatedAt, Date(timeIntervalSince1970: 200))

        try await repository.saveState(
            endpointID: second.id,
            rawValue: "true",
            at: Date(timeIntervalSince1970: 300)
        )

        let states = try await repository.states()
        XCTAssertEqual(states[second.id]?.rawValue, "true")
        XCTAssertEqual(states[second.id]?.value, .boolean(true))
    }

    func testDeleteNodeCascadesEndpointsAndState() async throws {
        let node = makeNode(clientID: "esp32-kamar", name: "Kamar")
        try await repository.createNode(node, tokenHash: "hash")

        let endpoint = try await repository.upsertEndpoint(
            nodeID: node.id,
            key: "fan/speed",
            name: "Speed",
            kind: .number,
            unit: "level",
            writable: true,
            at: Date()
        )
        try await repository.saveState(endpointID: endpoint.id, rawValue: "2", at: Date())

        try await repository.deleteNode(id: node.id)

        let remainingEndpoints = try await repository.allEndpoints()
        let remainingStates = try await repository.states()
        XCTAssertTrue(remainingEndpoints.isEmpty)
        XCTAssertTrue(remainingStates.isEmpty)
    }

    func testEventsArePrunedByAgeAndCount() async throws {
        let node = makeNode(clientID: "esp32-kamar", name: "Kamar")
        let now = Date(timeIntervalSince1970: 10_000)

        for offset in [-10.0, -9, -8, -7, -6] {
            try await repository.recordEvent(
                nodeID: node.id,
                topic: "nexora/esp32-kamar/light/state",
                payload: "true",
                at: now.addingTimeInterval(offset)
            )
        }

        let initialCount = try await repository.eventCount()
        XCTAssertEqual(initialCount, 5)

        try await repository.pruneEvents(
            before: now.addingTimeInterval(-8.5),
            maxCount: 2
        )

        let prunedCount = try await repository.eventCount()
        XCTAssertEqual(prunedCount, 2)
    }

    func testCommandsCanBeStoredAndAcknowledged() async throws {
        let node = makeNode(clientID: "esp32-kamar", name: "Kamar")
        let command = IoTCommand(
            id: UUID(),
            nodeID: node.id,
            endpointKey: "light",
            payload: "{}",
            status: .pending,
            createdAt: Date(),
            expiresAt: Date().addingTimeInterval(10),
            acknowledgedAt: nil
        )

        try await repository.createCommand(command)
        let initialCount = try await repository.commandCount()
        XCTAssertEqual(initialCount, 1)

        try await repository.acknowledgeCommand(id: command.id, at: Date())

        let rows = try await database.query(
            "SELECT status, acknowledged_at FROM iot_commands WHERE id = ?;",
            bindings: [.text(command.id.uuidString)]
        )
        XCTAssertEqual(rows.first?["status"], .text("acknowledged"))
        XCTAssertNotNil(rows.first?["acknowledged_at"])
    }

    func testValueParsingAndCommandPayload() throws {
        XCTAssertEqual(IoTValue(raw: "true"), .boolean(true))
        XCTAssertEqual(IoTValue(raw: "off"), .boolean(false))
        XCTAssertEqual(IoTValue(raw: "23.5"), .number(23.5))
        XCTAssertEqual(IoTValue(raw: "{\"value\":42}"), .number(42))
        XCTAssertEqual(IoTValue(raw: "{\"value\":false}"), .boolean(false))
        XCTAssertEqual(IoTValue(raw: "{\"value\":\"auto\"}"), .text("auto"))
        XCTAssertEqual(IoTValue(raw: "auto"), .text("auto"))

        let commandID = UUID()
        let payload = IoTValue.commandPayload(
            id: commandID,
            value: .number(3),
            expiresAt: Date(timeIntervalSince1970: 500)
        )
        let object = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: payload) as? [String: Any]
        )

        XCTAssertEqual(object["id"] as? String, commandID.uuidString)
        XCTAssertEqual(object["value"] as? Double, 3)
        XCTAssertEqual(object["expires_at"] as? Double, 500)
    }

    func testClientIDNormalization() {
        XCTAssertEqual(IoTService.normalizedClientID(" ESP32-Kamar "), "esp32-kamar")
        XCTAssertEqual(IoTService.normalizedClientID("garage_light-2"), "garage_light-2")
        XCTAssertNil(IoTService.normalizedClientID(""))
        XCTAssertNil(IoTService.normalizedClientID("esp32/kamar"))
        XCTAssertNil(IoTService.normalizedClientID("esp32 kamar"))
    }

    private func makeNode(clientID: String, name: String) -> IoTNode {
        IoTNode(
            id: UUID(),
            clientID: clientID,
            name: name,
            createdAt: Date(),
            lastSeenAt: nil,
            revokedAt: nil
        )
    }
}
