@testable import Nexora
import XCTest

@MainActor
final class DevicesServiceTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var repository: DevicesRepository!
    private var clock: MutableClock!
    private var secrets: StubDeviceSecrets!
    private var service: DevicesService!
    private var authService: DeviceAuthService!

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
        let clock = MutableClock(Date(timeIntervalSince1970: 1_700_000_000))
        self.clock = clock
        secrets = StubDeviceSecrets(
            codes: ["ABCD-EFGH", "JKMN-PQRS", "TUVW-XYZ2"],
            tokens: ["nxr_token_one", "nxr_token_two", "nxr_token_three"]
        )

        service = DevicesService(
            logger: TestLogger(),
            repository: repository,
            secrets: secrets,
            now: { clock.now }
        )
        authService = DeviceAuthService(repository: repository, logger: TestLogger())
        await service.start()
    }

    override func tearDown() async throws {
        await service.shutdown()
        await database.close()

        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }

        try await super.tearDown()
    }

    func testPairingCreatesDeviceWithLeastPrivilege() async throws {
        let generated = await service.generatePairingCode()
        let code = try XCTUnwrap(generated)
        XCTAssertEqual(code.code, "ABCD-EFGH")
        XCTAssertFalse(code.isExpired(at: clock.now))

        let paired = await service.pair(
            using: code.code.lowercased(),
            name: "  MacBook Pro  ",
            platform: .macOS
        )
        let issued = try XCTUnwrap(paired)

        XCTAssertEqual(issued.deviceName, "MacBook Pro")
        XCTAssertEqual(issued.token, "nxr_token_one")
        XCTAssertEqual(service.devices.count, 1)
        XCTAssertEqual(service.devices.first?.name, "MacBook Pro")
        XCTAssertEqual(service.devices.first?.capabilities, [.status])
        XCTAssertNil(service.activePairingCode)
        XCTAssertEqual(service.activeCount, 1)
    }

    func testWrongCodeCreatesNothing() async throws {
        let generated = await service.generatePairingCode()
        let code = try XCTUnwrap(generated)

        let paired = await service.pair(
            using: "ZZZZ-ZZZZ",
            name: "Intruder",
            platform: .android
        )

        XCTAssertNil(paired)
        XCTAssertTrue(service.devices.isEmpty)
        XCTAssertNotNil(service.lastErrorMessage)
        XCTAssertNotNil(service.activePairingCode)
        XCTAssertEqual(code.code, service.activePairingCode?.code)
    }

    func testEmptyNameIsRejected() async throws {
        let generated = await service.generatePairingCode()
        let code = try XCTUnwrap(generated)

        let paired = await service.pair(using: code.code, name: "   ", platform: .iOS)

        XCTAssertNil(paired)
        XCTAssertTrue(service.devices.isEmpty)
    }

    func testExpiredCodeIsRejected() async throws {
        let generated = await service.generatePairingCode()
        let code = try XCTUnwrap(generated)

        clock.advance(PairingCode.lifetime + 1)

        let paired = await service.pair(using: code.code, name: "Late", platform: .macOS)

        XCTAssertNil(paired)
        XCTAssertTrue(service.devices.isEmpty)
        XCTAssertEqual(
            service.lastErrorMessage,
            DevicePairingError.expiredCode.errorDescription
        )
    }

    func testPairingCodeIsSingleUse() async throws {
        let generated = await service.generatePairingCode()
        let code = try XCTUnwrap(generated)

        let first = await service.pair(using: code.code, name: "First", platform: .macOS)
        XCTAssertNotNil(first)

        let second = await service.pair(using: code.code, name: "Second", platform: .iOS)

        XCTAssertNil(second)
        XCTAssertEqual(service.devices.count, 1)
        XCTAssertEqual(
            service.lastErrorMessage,
            DevicePairingError.consumedCode.errorDescription
        )
    }

    func testNewCodeInvalidatesThePreviousCode() async throws {
        let firstGenerated = await service.generatePairingCode()
        let first = try XCTUnwrap(firstGenerated)

        let secondGenerated = await service.generatePairingCode()
        let second = try XCTUnwrap(secondGenerated)

        let withFirst = await service.pair(using: first.code, name: "One", platform: .macOS)
        XCTAssertNil(withFirst)

        let withSecond = await service.pair(using: second.code, name: "Two", platform: .macOS)
        XCTAssertNotNil(withSecond)
        XCTAssertEqual(service.devices.count, 1)
        XCTAssertEqual(service.devices.first?.name, "Two")
    }

    func testCapabilityChangesPersistAndStatusIsMandatory() async throws {
        let issued = try await pairDevice()
        var device = try XCTUnwrap(service.devices.first)

        await service.setCapability(.notesRead, enabled: true, for: device)
        device = try XCTUnwrap(service.devices.first)
        XCTAssertTrue(device.capabilities.contains(.notesRead))

        await service.setCapability(.status, enabled: false, for: device)
        XCTAssertEqual(
            service.lastErrorMessage,
            DevicePairingError.emptyCapabilitySelection.errorDescription
        )
        XCTAssertTrue(service.devices.first?.capabilities.contains(.status) == true)

        await service.setCapability(.notesRead, enabled: false, for: device)
        XCTAssertEqual(service.devices.first?.capabilities, [.status])
        XCTAssertNotNil(issued.token)
    }

    func testRevokeDisablesAuthentication() async throws {
        let issued = try await pairDevice()
        let device = try XCTUnwrap(service.devices.first)

        let before = await authService.authenticate(token: issued.token, at: clock.now)
        XCTAssertTrue(before.isAuthorized)

        await service.revoke(device)

        let revokedDevice = try XCTUnwrap(service.devices.first)
        XCTAssertEqual(revokedDevice.status, .revoked)
        XCTAssertNotNil(revokedDevice.revokedAt)

        let after = await authService.authenticate(token: issued.token, at: clock.now)
        XCTAssertEqual(after, .revoked)
        XCTAssertEqual(service.activeCount, 0)
        XCTAssertEqual(service.revokedCount, 1)
    }

    func testRotateCredentialRevokesOldToken() async throws {
        let issued = try await pairDevice()
        let device = try XCTUnwrap(service.devices.first)

        let rotatedValue = await service.rotateCredential(for: device)
        let rotated = try XCTUnwrap(rotatedValue)
        XCTAssertNotEqual(rotated.token, issued.token)

        let oldResult = await authService.authenticate(token: issued.token, at: clock.now)
        XCTAssertEqual(oldResult, .revoked)

        let newResult = await authService.authenticate(token: rotated.token, at: clock.now)
        XCTAssertTrue(newResult.isAuthorized)
    }

    func testRemoveRequiresRevokedDevice() async throws {
        _ = try await pairDevice()
        let device = try XCTUnwrap(service.devices.first)

        await service.remove(device)
        XCTAssertEqual(service.devices.count, 1)
        XCTAssertEqual(
            service.lastErrorMessage,
            DevicePairingError.activeDeviceCannotBeRemoved.errorDescription
        )

        await service.revoke(device)
        let revoked = try XCTUnwrap(service.devices.first)
        await service.remove(revoked)

        XCTAssertTrue(service.devices.isEmpty)
        XCTAssertNil(service.lastErrorMessage)
    }

    func testRenameUpdatesDevice() async throws {
        _ = try await pairDevice()
        let device = try XCTUnwrap(service.devices.first)

        await service.rename(device, to: "Studio Mac")

        XCTAssertEqual(service.devices.first?.name, "Studio Mac")

        let renamed = try XCTUnwrap(service.devices.first)
        await service.rename(renamed, to: "  ")
        XCTAssertEqual(service.devices.first?.name, "Studio Mac")
    }

    func testGenerateCodeInMemoryOnlyOncePerCall() async throws {
        let firstGenerated = await service.generatePairingCode()
        let first = try XCTUnwrap(firstGenerated)
        XCTAssertEqual(service.activePairingCode?.id, first.id)

        let secondGenerated = await service.generatePairingCode()
        let second = try XCTUnwrap(secondGenerated)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(service.activePairingCode?.id, second.id)
    }

    // MARK: - Helpers

    private func pairDevice(
        name: String = "MacBook Pro",
        platform: DevicePlatform = .macOS
    ) async throws -> IssuedDeviceCredential {
        let generated = await service.generatePairingCode()
        let code = try XCTUnwrap(generated, "Expected a pairing code.")

        let paired = await service.pair(using: code.code, name: name, platform: platform)
        return try XCTUnwrap(paired, "Expected pairing to succeed.")
    }
}
