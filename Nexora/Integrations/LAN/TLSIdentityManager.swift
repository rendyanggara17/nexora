import Foundation
import Security

struct StoredTLSIdentityRecord: Codable, Equatable, Sendable {
    let privateKeyX963: Data
    let certificateDER: Data
    let validFrom: Date
    let validUntil: Date
    let subjectAltNames: [String]
}

struct TLSIdentitySnapshot: Equatable, Sendable {
    let fingerprintSHA256: String
    let pemString: String
    let validFrom: Date
    let validUntil: Date
    let subjectAltNames: [String]
}

struct LoadedTLSIdentity {
    let identity: SecIdentity
    let certificate: SecCertificate
    let snapshot: TLSIdentitySnapshot
}

protocol TLSIdentityStoring: Sendable {
    func load() throws -> StoredTLSIdentityRecord?
    func save(_ record: StoredTLSIdentityRecord) throws
    func delete() throws
}

/// Stores the host's LAN TLS keypair and certificate in macOS Keychain.
///
/// The private key is never written to SQLite or `UserDefaults`.
final class KeychainTLSIdentityStore: TLSIdentityStoring, @unchecked Sendable {
    private let service: String
    private let account: String

    init(
        service: String = "com.nexora.app.lan.tls",
        account: String = "host-identity-v1"
    ) {
        self.service = service
        self.account = account
    }

    func load() throws -> StoredTLSIdentityRecord? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecItemNotFound {
            return nil
        }

        guard status == errSecSuccess else {
            throw TLSCertificateError.keychainOperationFailed(status)
        }

        guard let data = result as? Data else {
            throw TLSCertificateError.invalidStoredIdentity
        }

        return try JSONDecoder().decode(StoredTLSIdentityRecord.self, from: data)
    }

    func save(_ record: StoredTLSIdentityRecord) throws {
        let encoded = try JSONEncoder().encode(record)
        let baseQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]

        let attributes: [CFString: Any] = [
            kSecValueData: encoded,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus != errSecItemNotFound {
            throw TLSCertificateError.keychainOperationFailed(updateStatus)
        }

        var addQuery = baseQuery
        addQuery[kSecValueData] = encoded
        addQuery[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        addQuery[kSecAttrLabel] = "Nexora LAN TLS Identity"

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw TLSCertificateError.keychainOperationFailed(addStatus)
        }
    }

    func delete() throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw TLSCertificateError.keychainOperationFailed(status)
        }
    }
}

/// Manages loading, generating, and rotating the `SecIdentity` used by `NWListener`.
actor TLSIdentityManager {
    private let store: any TLSIdentityStoring
    private let logger: Logging

    init(
        store: any TLSIdentityStoring = KeychainTLSIdentityStore(),
        logger: Logging
    ) {
        self.store = store
        self.logger = logger
    }

    func loadOrCreateIdentity(
        lanIPAddresses: [String] = LANAddressUtilities.activeLANIPv4Addresses(),
        now: Date = Date()
    ) throws -> LoadedTLSIdentity {
        if let stored = try store.load(), stored.validUntil > now.addingTimeInterval(86_400) {
            if let loaded = try? buildLoadedIdentity(from: stored) {
                return loaded
            }
            logger.warning("Stored LAN TLS identity was unreadable; regenerating.")
        }

        return try regenerateIdentity(lanIPAddresses: lanIPAddresses, now: now)
    }

    func regenerateIdentity(
        lanIPAddresses: [String] = LANAddressUtilities.activeLANIPv4Addresses(),
        now: Date = Date()
    ) throws -> LoadedTLSIdentity {
        let hostName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let localDNS = Self.sanitizedBonjourHostName(from: ProcessInfo.processInfo.hostName)
        let dnsNames = ["localhost", localDNS].compactMap { $0 }
        let ipAddresses = ["127.0.0.1", "::1"] + lanIPAddresses

        let generated = try X509CertificateGenerator.generateSelfSigned(
            commonName: "Nexora (\(hostName))",
            dnsNames: dnsNames,
            ipAddresses: ipAddresses,
            now: now
        )

        let record = StoredTLSIdentityRecord(
            privateKeyX963: generated.privateKeyX963,
            certificateDER: generated.certificateDER,
            validFrom: generated.validFrom,
            validUntil: generated.validUntil,
            subjectAltNames: generated.subjectAltNames
        )
        try store.save(record)

        logger.info(
            "Generated LAN TLS certificate.",
            metadata: ["fingerprint": generated.fingerprintSHA256]
        )

        return try buildLoadedIdentity(from: record)
    }

    private func buildLoadedIdentity(from record: StoredTLSIdentityRecord) throws -> LoadedTLSIdentity {
        let keyAttributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrKeySizeInBits: 256
        ]

        var keyError: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateWithData(
            record.privateKeyX963 as CFData,
            keyAttributes as CFDictionary,
            &keyError
        ) else {
            let description = keyError?.takeRetainedValue().localizedDescription ?? "unknown error"
            throw TLSCertificateError.secKeyCreationFailed(description)
        }

        guard let certificate = SecCertificateCreateWithData(nil, record.certificateDER as CFData) else {
            throw TLSCertificateError.secCertificateCreationFailed
        }

        guard let identity = SecIdentityCreate(nil, certificate, privateKey) else {
            throw TLSCertificateError.secIdentityCreationFailed
        }

        let generated = GeneratedTLSCertificate(
            privateKeyX963: record.privateKeyX963,
            certificateDER: record.certificateDER,
            fingerprintSHA256: X509CertificateGenerator.sha256Fingerprint(of: record.certificateDER),
            subjectAltNames: record.subjectAltNames,
            validFrom: record.validFrom,
            validUntil: record.validUntil
        )

        let snapshot = TLSIdentitySnapshot(
            fingerprintSHA256: generated.fingerprintSHA256,
            pemString: generated.pemString,
            validFrom: record.validFrom,
            validUntil: record.validUntil,
            subjectAltNames: record.subjectAltNames
        )

        return LoadedTLSIdentity(identity: identity, certificate: certificate, snapshot: snapshot)
    }

    private static func sanitizedBonjourHostName(from hostName: String) -> String? {
        let trimmed = hostName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasSuffix(".local") {
            return trimmed
        }
        let base = trimmed.split(separator: ".").first.map(String.init) ?? trimmed
        return base.isEmpty ? nil : "\(base).local"
    }
}
