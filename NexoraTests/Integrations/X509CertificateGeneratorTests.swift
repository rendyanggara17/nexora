@testable import Nexora
import Security
import XCTest

final class X509CertificateGeneratorTests: XCTestCase {
    func testGeneratesValidSelfSignedCertificateAndIdentity() throws {
        let generated = try X509CertificateGenerator.generateSelfSigned(
            commonName: "Nexora Test Host",
            dnsNames: ["localhost", "nexora-mini.local"],
            ipAddresses: ["127.0.0.1", "192.168.1.25"]
        )

        XCTAssertNotNil(SecCertificateCreateWithData(nil, generated.certificateDER as CFData))
        XCTAssertTrue(generated.pemString.hasPrefix("-----BEGIN CERTIFICATE-----\n"))
        XCTAssertTrue(generated.pemString.hasSuffix("-----END CERTIFICATE-----\n"))
        XCTAssertEqual(generated.fingerprintSHA256.split(separator: ":").count, 32)
        XCTAssertEqual(generated.subjectAltNames, ["localhost", "nexora-mini.local", "127.0.0.1", "192.168.1.25"])
    }

    func testIdentityManagerPersistsAndRegeneratesUsingStore() async throws {
        let store = InMemoryTLSIdentityStore()
        let manager = TLSIdentityManager(store: store, logger: TestLogger())

        let first = try await manager.loadOrCreateIdentity(lanIPAddresses: ["192.168.1.10"])
        let second = try await manager.loadOrCreateIdentity(lanIPAddresses: ["192.168.1.10"])

        XCTAssertEqual(first.snapshot.fingerprintSHA256, second.snapshot.fingerprintSHA256)

        let rotated = try await manager.regenerateIdentity(lanIPAddresses: ["192.168.1.11"])
        XCTAssertNotEqual(first.snapshot.fingerprintSHA256, rotated.snapshot.fingerprintSHA256)
        XCTAssertTrue(rotated.snapshot.subjectAltNames.contains("192.168.1.11"))
    }
}

final class InMemoryTLSIdentityStore: TLSIdentityStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var record: StoredTLSIdentityRecord?

    func load() throws -> StoredTLSIdentityRecord? {
        lock.lock()
        defer { lock.unlock() }
        return record
    }

    func save(_ record: StoredTLSIdentityRecord) throws {
        lock.lock()
        defer { lock.unlock() }
        self.record = record
    }

    func delete() throws {
        lock.lock()
        defer { lock.unlock() }
        record = nil
    }
}
