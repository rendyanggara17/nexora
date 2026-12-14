@testable import Nexora
import XCTest

/// End-to-end checks for the Phase 5 host workflow across an application
/// restart.
///
/// The other device tests share one `DatabaseManager` instance, so they cannot
/// prove that a capability, a rotated credential, or a revocation survives a
/// real relaunch. These tests close the database and reopen the same file, the
/// same way the app does on quit and launch.
@MainActor
final class DevicesLifecycleTests: XCTestCase {
    private var directory: URL!
    private var databaseURL: URL!
    private var clock: MutableClock!

    override func setUp() async throws {
        try await super.setUp()

        directory = try TestSupport.makeTemporaryDirectory()
        databaseURL = directory.appendingPathComponent("lifecycle.sqlite")
        clock = MutableClock(Date(timeIntervalSince1970: 1_700_000_000))
    }

    override func tearDown() async throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }

        try await super.tearDown()
    }

    func testPairingAndCapabilitiesSurviveRelaunch() async throws {
        let first = try await openSession(
            codes: ["ABCD-EFGH"],
            tokens: ["nxr_first_token"]
        )

        let generatedCode = await first.service.generatePairingCode()
        let code = try XCTUnwrap(generatedCode)
        let paired = await first.service.pair(
            using: code.code,
            name: "Studio Mac",
            platform: .macOS
        )
        let issued = try XCTUnwrap(paired)

        let pairedDevice = try XCTUnwrap(first.service.devices.first)
        await first.service.setCapability(.notesRead, enabled: true, for: pairedDevice)
        await first.service.shutdown()
        await first.database.close()

        let second = try await openSession(
            codes: ["ZZZZ-ZZZZ"],
            tokens: ["nxr_second_token"]
        )
        await second.service.start()

        XCTAssertEqual(second.service.devices.count, 1)
        let reloaded = try XCTUnwrap(second.service.devices.first)
        XCTAssertEqual(reloaded.id, issued.deviceID)
        XCTAssertEqual(reloaded.name, "Studio Mac")
        XCTAssertEqual(reloaded.capabilities, [.status, .notesRead])
        XCTAssertTrue(reloaded.isActive)

        // In-memory pairing state is intentionally not persisted.
        XCTAssertNil(second.service.activePairingCode)
        XCTAssertNil(second.service.issuedCredential)

        let auth = DeviceAuthService(repository: second.repository, logger: TestLogger())
        let result = await auth.authenticate(token: issued.token, at: clock.now)
        XCTAssertTrue(result.isAuthorized)

        // Only the hash is stored; the plaintext credential never reaches disk.
        let rows = try await second.database.query(
            "SELECT token_hash FROM device_credentials;"
        )
        XCTAssertEqual(rows.count, 1)
        guard case .text(let storedHash)? = rows.first?["token_hash"] else {
            return XCTFail("Expected a stored token hash.")
        }
        XCTAssertEqual(storedHash, DeviceSecretHasher.hash(issued.token))
        XCTAssertNotEqual(storedHash, issued.token)
    }

    func testRotatedCredentialSurvivesRelaunch() async throws {
        let first = try await openSession(
            codes: ["ABCD-EFGH"],
            tokens: ["nxr_old_token", "nxr_new_token"]
        )

        let generatedCode = await first.service.generatePairingCode()
        let code = try XCTUnwrap(generatedCode)
        let paired = await first.service.pair(
            using: code.code,
            name: "Tablet",
            platform: .iOS
        )
        let original = try XCTUnwrap(paired)

        let device = try XCTUnwrap(first.service.devices.first)
        let rotatedValue = await first.service.rotateCredential(for: device)
        let rotated = try XCTUnwrap(rotatedValue)
        XCTAssertEqual(rotated.token, "nxr_new_token")

        await first.service.shutdown()
        await first.database.close()

        let second = try await openSession(
            codes: ["ZZZZ-ZZZZ"],
            tokens: ["nxr_unused_token"]
        )
        await second.service.start()

        let auth = DeviceAuthService(repository: second.repository, logger: TestLogger())

        let oldResult = await auth.authenticate(token: original.token, at: clock.now)
        XCTAssertEqual(oldResult, .revoked)

        let newResult = await auth.authenticate(token: rotated.token, at: clock.now)
        XCTAssertTrue(newResult.isAuthorized)

        XCTAssertEqual(second.service.devices.count, 1)
        XCTAssertEqual(second.service.devices.first?.id, device.id)
    }

    func testRevocationAndRemovalSurviveRelaunch() async throws {
        let first = try await openSession(
            codes: ["ABCD-EFGH"],
            tokens: ["nxr_token_one"]
        )

        let generatedCode = await first.service.generatePairingCode()
        let code = try XCTUnwrap(generatedCode)
        let paired = await first.service.pair(
            using: code.code,
            name: "Old Phone",
            platform: .iOS
        )
        let issued = try XCTUnwrap(paired)
        let device = try XCTUnwrap(first.service.devices.first)
        await first.service.revoke(device)

        await first.service.shutdown()
        await first.database.close()

        let second = try await openSession(
            codes: ["ZZZZ-ZZZZ"],
            tokens: ["nxr_unused_token"]
        )
        await second.service.start()

        let revoked = try XCTUnwrap(second.service.devices.first)
        XCTAssertEqual(revoked.status, .revoked)
        XCTAssertNotNil(revoked.revokedAt)
        XCTAssertEqual(second.service.activeCount, 0)
        XCTAssertEqual(second.service.revokedCount, 1)

        let auth = DeviceAuthService(repository: second.repository, logger: TestLogger())
        let revokedResult = await auth.authenticate(token: issued.token, at: clock.now)
        XCTAssertEqual(revokedResult, .revoked)

        await second.service.remove(revoked)
        XCTAssertTrue(second.service.devices.isEmpty)

        await second.service.shutdown()
        await second.database.close()

        let third = try await openSession(
            codes: ["ZZZZ-ZZZZ"],
            tokens: ["nxr_unused_token"]
        )
        await third.service.start()

        XCTAssertTrue(third.service.devices.isEmpty)
        let removedCredential = try await third.repository.credential(
            tokenHash: DeviceSecretHasher.hash(issued.token)
        )
        XCTAssertNil(removedCredential)
    }

    // MARK: - Helpers

    private struct Session {
        let database: DatabaseManager
        let repository: DevicesRepository
        let service: DevicesService
    }

    private func openSession(
        codes: [String],
        tokens: [String]
    ) async throws -> Session {
        let database = DatabaseManager(
            databaseURL: databaseURL,
            migrations: DatabaseMigrations.all,
            logger: TestLogger()
        )
        try await database.initialize()

        let repository = DevicesRepository(database: database)
        let service = DevicesService(
            logger: TestLogger(),
            repository: repository,
            secrets: StubDeviceSecrets(codes: codes, tokens: tokens),
            now: { [clock] in clock?.now ?? Date() }
        )
        await service.start()

        return Session(database: database, repository: repository, service: service)
    }
}
