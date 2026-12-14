@testable import Nexora
import XCTest

final class DevicesRepositoryTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var repository: DevicesRepository!

    override func setUp() async throws {
        try await super.setUp()

        directory = try TestSupport.makeTemporaryDirectory()
        database = DatabaseManager(
            databaseURL: directory.appendingPathComponent("test.sqlite"),
            migrations: DatabaseMigrations.all,
            logger: TestLogger()
        )
        try await database.initialize()
        repository = DevicesRepository(database: database)
    }

    override func tearDown() async throws {
        await database.close()

        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }

        try await super.tearDown()
    }

    func testCreateAndFetchDeviceWithCredential() async throws {
        let device = makeDevice()
        let credential = makeCredential(deviceID: device.id, token: "nxr_test")

        try await repository.create(device, credential: credential)

        let stored = try await repository.allDevices()
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored.first?.name, "MacBook Pro")
        XCTAssertEqual(stored.first?.capabilities, Device.defaultCapabilities)
        XCTAssertTrue(stored.first?.isActive == true)

        let found = try await repository.credential(
            tokenHash: DeviceSecretHasher.hash("nxr_test")
        )
        XCTAssertEqual(found?.deviceID, device.id)
        XCTAssertEqual(found?.revokedAt, nil)

        let active = try await repository.activeCredential(deviceID: device.id)
        XCTAssertEqual(active?.id, credential.id)
    }

    func testCapabilitiesAndStatusRoundTrip() async throws {
        var device = makeDevice()
        device.capabilities = [.status, .notesRead, .filesRead]
        device.note = "Desk Mac"

        try await repository.create(
            device,
            credential: makeCredential(deviceID: device.id, token: "nxr_test")
        )

        let loadedValue = try await repository.device(id: device.id)
        var loaded = try XCTUnwrap(loadedValue)
        XCTAssertEqual(loaded.capabilities, [.status, .notesRead, .filesRead])
        XCTAssertEqual(loaded.note, "Desk Mac")

        loaded.capabilities.insert(.notesWrite)
        loaded.lastSeenAt = Date(timeIntervalSince1970: 1_700_000_100)
        try await repository.save(loaded)

        let refreshedValue = try await repository.device(id: device.id)
        let refreshed = try XCTUnwrap(refreshedValue)
        XCTAssertEqual(refreshed.capabilities, [.status, .notesRead, .filesRead, .notesWrite])
        XCTAssertEqual(refreshed.lastSeenAt, Date(timeIntervalSince1970: 1_700_000_100))
    }

    func testRevokeDeviceAlsoRevokesCredentials() async throws {
        let device = makeDevice()
        let credential = makeCredential(deviceID: device.id, token: "nxr_test")
        try await repository.create(device, credential: credential)

        var revoked = device
        revoked.status = .revoked
        revoked.revokedAt = Date(timeIntervalSince1970: 1_700_000_200)

        try await repository.revokeDevice(revoked, at: revoked.revokedAt!)

        let loadedValue = try await repository.device(id: device.id)
        let loaded = try XCTUnwrap(loadedValue)
        XCTAssertEqual(loaded.status, .revoked)
        XCTAssertEqual(loaded.revokedAt, revoked.revokedAt)

        let credentialValue = try await repository.credential(
            tokenHash: DeviceSecretHasher.hash("nxr_test")
        )
        let storedCredential = try XCTUnwrap(credentialValue)
        XCTAssertNotNil(storedCredential.revokedAt)

        let active = try await repository.activeCredential(deviceID: device.id)
        XCTAssertNil(active)
    }

    func testPairingCodeCanOnlyBeConsumedOnce() async throws {
        let code = StoredPairingCode(
            id: UUID(),
            codeHash: DeviceSecretHasher.hash("ABCDEFGH"),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            expiresAt: Date(timeIntervalSince1970: 1_700_000_300),
            consumedAt: nil
        )
        try await repository.insertPairingCode(code)

        let found = try await repository.pairingCode(codeHash: code.codeHash)
        XCTAssertEqual(found?.id, code.id)

        let first = try await repository.consumePairingCode(
            id: code.id,
            at: Date(timeIntervalSince1970: 1_700_000_100)
        )
        let second = try await repository.consumePairingCode(
            id: code.id,
            at: Date(timeIntervalSince1970: 1_700_000_101)
        )

        XCTAssertTrue(first)
        XCTAssertFalse(second)
    }

    func testInvalidatingActiveCodesKeepsHistory() async throws {
        let code = StoredPairingCode(
            id: UUID(),
            codeHash: DeviceSecretHasher.hash("ABCDEFGH"),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            expiresAt: Date(timeIntervalSince1970: 1_700_000_300),
            consumedAt: nil
        )
        try await repository.insertPairingCode(code)

        try await repository.invalidateActivePairingCodes(
            at: Date(timeIntervalSince1970: 1_700_000_050)
        )

        let storedValue = try await repository.pairingCode(codeHash: code.codeHash)
        let stored = try XCTUnwrap(storedValue)
        XCTAssertEqual(stored.consumedAt, Date(timeIntervalSince1970: 1_700_000_050))
    }

    func testPrunePairingCodesRemovesExpiredAndUsedCodes() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_500)

        try await repository.insertPairingCode(
            StoredPairingCode(
                id: UUID(),
                codeHash: DeviceSecretHasher.hash("EXPIRED1"),
                createdAt: now.addingTimeInterval(-400),
                expiresAt: now.addingTimeInterval(-100),
                consumedAt: nil
            )
        )
        try await repository.insertPairingCode(
            StoredPairingCode(
                id: UUID(),
                codeHash: DeviceSecretHasher.hash("USEDCODE"),
                createdAt: now.addingTimeInterval(-100_000),
                expiresAt: now.addingTimeInterval(200),
                consumedAt: now.addingTimeInterval(-90_000)
            )
        )
        try await repository.insertPairingCode(
            StoredPairingCode(
                id: UUID(),
                codeHash: DeviceSecretHasher.hash("ACTIVECD"),
                createdAt: now,
                expiresAt: now.addingTimeInterval(300),
                consumedAt: nil
            )
        )

        try await repository.prunePairingCodes(at: now)

        let remaining = try await repository.pairingCodeCount()
        XCTAssertEqual(remaining, 1)
    }

    func testDeletingDeviceCascadesCredentials() async throws {
        let device = makeDevice()
        try await repository.create(
            device,
            credential: makeCredential(deviceID: device.id, token: "nxr_test")
        )

        try await repository.delete(id: device.id)

        let deviceCount = try await repository.deviceCount()
        XCTAssertEqual(deviceCount, 0)

        let credential = try await repository.credential(
            tokenHash: DeviceSecretHasher.hash("nxr_test")
        )
        XCTAssertNil(credential)
    }

    // MARK: - Helpers

    private func makeDevice() -> Device {
        Device(
            name: "MacBook Pro",
            platform: .macOS,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    private func makeCredential(deviceID: UUID, token: String) -> StoredDeviceCredential {
        StoredDeviceCredential(
            id: UUID(),
            deviceID: deviceID,
            tokenHash: DeviceSecretHasher.hash(token),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            lastUsedAt: nil,
            revokedAt: nil
        )
    }
}
