@testable import Nexora
import XCTest

final class DeviceAuthServiceTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var repository: DevicesRepository!
    private var service: DeviceAuthService!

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
        service = DeviceAuthService(repository: repository, logger: TestLogger())
    }

    override func tearDown() async throws {
        await database.close()

        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }

        try await super.tearDown()
    }

    func testValidCredentialIsAuthorizedAndUpdatesLastSeen() async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_500)
        let (device, credential) = try await seedDevice(token: "nxr_valid")

        let result = await service.authenticate(token: "  nxr_valid  ", at: date)

        guard case .authorized(let authenticated) = result else {
            return XCTFail("Expected authorization, got \(result).")
        }

        XCTAssertEqual(authenticated.device.id, device.id)
        XCTAssertEqual(authenticated.credentialID, credential.id)
        XCTAssertEqual(authenticated.device.lastSeenAt, date)

        let storedDevice = try await repository.device(id: device.id)
        XCTAssertEqual(storedDevice?.lastSeenAt, date)

        let storedCredential = try await repository.credential(tokenHash: credential.tokenHash)
        XCTAssertEqual(storedCredential?.lastUsedAt, date)
    }

    func testReconnectionRefreshesLastSeen() async throws {
        let firstUse = Date(timeIntervalSince1970: 1_700_000_500)
        let secondUse = Date(timeIntervalSince1970: 1_700_000_900)
        let (device, credential) = try await seedDevice(token: "nxr_valid")

        let first = await service.authenticate(token: "nxr_valid", at: firstUse)
        XCTAssertTrue(first.isAuthorized)

        let second = await service.authenticate(token: "nxr_valid", at: secondUse)
        XCTAssertTrue(second.isAuthorized)

        let storedDevice = try await repository.device(id: device.id)
        XCTAssertEqual(storedDevice?.lastSeenAt, secondUse)

        let storedCredential = try await repository.credential(tokenHash: credential.tokenHash)
        XCTAssertEqual(storedCredential?.lastUsedAt, secondUse)
    }

    func testUnknownCredentialIsRejected() async throws {
        let result = await service.authenticate(token: "nxr_unknown")

        XCTAssertEqual(result, .invalidCredential)
    }

    func testEmptyCredentialIsRejected() async throws {
        let result = await service.authenticate(token: "   ")

        XCTAssertEqual(result, .invalidCredential)
    }

    func testRevokedCredentialIsRejected() async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_600)
        let (device, _) = try await seedDevice(token: "nxr_valid")

        try await repository.revokeCredentials(deviceID: device.id, at: date)

        let result = await service.authenticate(token: "nxr_valid", at: date)
        XCTAssertEqual(result, .revoked)
    }

    func testRevokedDeviceIsRejectedEvenWithLiveCredential() async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_700)
        let (device, credential) = try await seedDevice(token: "nxr_valid")

        var revoked = device
        revoked.status = .revoked
        revoked.revokedAt = date
        try await repository.revokeDevice(revoked, at: date)

        let result = await service.authenticate(token: "nxr_valid", at: date)
        XCTAssertEqual(result, .revoked)

        let stored = try await repository.credential(tokenHash: credential.tokenHash)
        XCTAssertNotNil(stored?.revokedAt)
    }

    func testCapabilityRequirementIsEnforced() async throws {
        let (device, _) = try await seedDevice(capabilities: [.status], token: "nxr_valid")

        let denied = await service.authenticate(token: "nxr_valid", requiring: .notesRead)
        XCTAssertEqual(denied, .insufficientPermission)

        var allowed = device
        allowed.capabilities.insert(.notesRead)
        try await repository.save(allowed)

        let granted = await service.authenticate(token: "nxr_valid", requiring: .notesRead)
        XCTAssertTrue(granted.isAuthorized)
    }

    func testDevicesAreIndependent() async throws {
        let first = try await seedDevice(name: "MacBook", token: "nxr_first")
        _ = try await seedDevice(name: "Tablet", token: "nxr_second")

        let firstResult = await service.authenticate(token: "nxr_first")
        guard case .authorized(let authenticated) = firstResult else {
            return XCTFail("Expected the first device to authenticate.")
        }

        XCTAssertEqual(authenticated.device.id, first.device.id)

        let secondResult = await service.authenticate(token: "nxr_unknown")
        XCTAssertEqual(secondResult, .invalidCredential)
    }

    // MARK: - Helpers

    private func seedDevice(
        name: String = "MacBook Pro",
        capabilities: Set<DeviceCapability> = [.status],
        token: String
    ) async throws -> (device: Device, credential: StoredDeviceCredential) {
        let device = Device(
            name: name,
            platform: .macOS,
            capabilities: capabilities,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let credential = StoredDeviceCredential(
            id: UUID(),
            deviceID: device.id,
            tokenHash: DeviceSecretHasher.hash(token),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            lastUsedAt: nil,
            revokedAt: nil
        )

        try await repository.create(device, credential: credential)
        return (device, credential)
    }
}
