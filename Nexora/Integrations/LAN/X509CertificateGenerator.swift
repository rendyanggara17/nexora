import CryptoKit
import Darwin
import Foundation
import Security

enum TLSCertificateError: LocalizedError {
    case secKeyCreationFailed(String)
    case secCertificateCreationFailed
    case secIdentityCreationFailed
    case keychainOperationFailed(OSStatus)
    case invalidStoredIdentity

    var errorDescription: String? {
        switch self {
        case .secKeyCreationFailed(let detail):
            return "Failed to construct the TLS private key: \(detail)"
        case .secCertificateCreationFailed:
            return "Failed to build the X.509 certificate."
        case .secIdentityCreationFailed:
            return "Failed to bind the TLS certificate and private key."
        case .keychainOperationFailed(let status):
            if status == errSecAuthFailed || status == errSecUserCanceled {
                return "Keychain access to the LAN TLS identity was denied. Click Allow/Always Allow when macOS prompts, or configure an Apple Development signing team in Xcode."
            }
            return "Keychain operation failed with status \(status)."
        case .invalidStoredIdentity:
            return "The stored TLS identity is invalid."
        }
    }
}

struct GeneratedTLSCertificate: Sendable {
    let privateKeyX963: Data
    let certificateDER: Data
    let fingerprintSHA256: String
    let subjectAltNames: [String]
    let validFrom: Date
    let validUntil: Date

    var pemString: String {
        let base64 = certificateDER.base64EncodedString()
        var lines: [String] = ["-----BEGIN CERTIFICATE-----"]
        var index = base64.startIndex
        while index < base64.endIndex {
            let nextIndex = base64.index(index, offsetBy: 64, limitedBy: base64.endIndex) ?? base64.endIndex
            lines.append(String(base64[index..<nextIndex]))
            index = nextIndex
        }
        lines.append("-----END CERTIFICATE-----")
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Pure-Swift ASN.1 DER generator for a self-signed ECDSA P-256 TLS server
/// certificate, requiring no external dependencies or CLI tools.
enum X509CertificateGenerator {
    /// Apple TLS evaluation rejects leaf certificates valid longer than 825 days.
    static let defaultValidityDays = 800

    static func generateSelfSigned(
        commonName: String = "Nexora Local Host",
        dnsNames: [String] = ["localhost"],
        ipAddresses: [String] = ["127.0.0.1", "::1"],
        validityDays: Int = defaultValidityDays,
        now: Date = Date()
    ) throws -> GeneratedTLSCertificate {
        let privateKey = P256.Signing.PrivateKey()
        let publicKeyX963 = privateKey.publicKey.x963Representation

        let validFrom = now.addingTimeInterval(-300)
        let validUntil = now.addingTimeInterval(TimeInterval(validityDays) * 86_400)

        var serialBytes = [UInt8](repeating: 0, count: 16)
        var rng = SystemRandomNumberGenerator()
        for index in serialBytes.indices {
            serialBytes[index] = UInt8.random(in: .min ... .max, using: &rng)
        }
        serialBytes[0] &= 0x7F
        if serialBytes.allSatisfy({ $0 == 0 }) {
            serialBytes[15] = 1
        }

        let uniqueDNS = orderedUnique(dnsNames)
        let uniqueIPs = orderedUnique(ipAddresses)

        let tbsCertificate = try buildTBSCertificate(
            serialNumber: Data(serialBytes),
            commonName: commonName,
            validFrom: validFrom,
            validUntil: validUntil,
            publicKeyX963: publicKeyX963,
            dnsNames: uniqueDNS,
            ipAddresses: uniqueIPs
        )

        let signature = try privateKey.signature(for: tbsCertificate).derRepresentation
        let sigAlg = sequence(oid([1, 2, 840, 10045, 4, 3, 2])) // ecdsa-with-SHA256
        let certDER = sequence(
            tbsCertificate
            + sigAlg
            + bitString(signature)
        )

        guard SecCertificateCreateWithData(nil, certDER as CFData) != nil else {
            throw TLSCertificateError.secCertificateCreationFailed
        }

        return GeneratedTLSCertificate(
            privateKeyX963: privateKey.x963Representation,
            certificateDER: certDER,
            fingerprintSHA256: sha256Fingerprint(of: certDER),
            subjectAltNames: uniqueDNS + uniqueIPs,
            validFrom: validFrom,
            validUntil: validUntil
        )
    }

    static func sha256Fingerprint(of certificateDER: Data) -> String {
        SHA256.hash(data: certificateDER)
            .map { String(format: "%02X", $0) }
            .joined(separator: ":")
    }

    // MARK: - TBS Certificate

    private static func buildTBSCertificate(
        serialNumber: Data,
        commonName: String,
        validFrom: Date,
        validUntil: Date,
        publicKeyX963: Data,
        dnsNames: [String],
        ipAddresses: [String]
    ) throws -> Data {
        // [0] EXPLICIT Version (v3 = 2)
        let version = explicitTag(0, integer(Data([2])))
        let serial = integer(serialNumber)
        let signatureAlgorithm = sequence(oid([1, 2, 840, 10045, 4, 3, 2])) // ecdsa-with-SHA256

        let name = buildName(commonName: commonName)
        let validity = sequence(utcTime(validFrom) + utcTime(validUntil))

        // SubjectPublicKeyInfo for P-256
        let ecPublicKeyOID = oid([1, 2, 840, 10045, 2, 1])
        let prime256v1OID = oid([1, 2, 840, 10045, 3, 1, 7])
        let spki = sequence(
            sequence(ecPublicKeyOID + prime256v1OID)
            + bitString(publicKeyX963)
        )

        let extensions = try buildExtensions(dnsNames: dnsNames, ipAddresses: ipAddresses)

        return sequence(
            version
            + serial
            + signatureAlgorithm
            + name
            + validity
            + name
            + spki
            + explicitTag(3, extensions)
        )
    }

    private static func buildName(commonName: String) -> Data {
        let cnOID = oid([2, 5, 4, 3])
        let attrTypeAndValue = sequence(cnOID + utf8String(commonName))
        let rdn = set(attrTypeAndValue)
        return sequence(rdn)
    }

    private static func buildExtensions(dnsNames: [String], ipAddresses: [String]) throws -> Data {
        // basicConstraints (2.5.29.19), critical = true, cA = false (empty SEQUENCE)
        let basicConstraints = sequence(
            oid([2, 5, 29, 19])
            + boolean(true)
            + octetString(sequence(Data()))
        )

        // keyUsage (2.5.29.15), critical = true, digitalSignature (bit 0 -> 0x80, 7 unused bits)
        let keyUsageBits = tlv(tag: 0x03, content: Data([0x07, 0x80]))
        let keyUsage = sequence(
            oid([2, 5, 29, 15])
            + boolean(true)
            + octetString(keyUsageBits)
        )

        // extKeyUsage (2.5.29.37), serverAuth (1.3.6.1.5.5.7.3.1)
        let extKeyUsage = sequence(
            oid([2, 5, 29, 37])
            + octetString(sequence(oid([1, 3, 6, 1, 5, 5, 7, 3, 1])))
        )

        // subjectAltName (2.5.29.17)
        var sanEntries = Data()
        for dns in dnsNames {
            sanEntries.append(tlv(tag: 0x82, content: Data(dns.utf8)))
        }
        for ip in ipAddresses {
            if let ipBytes = parseIPBytes(ip) {
                sanEntries.append(tlv(tag: 0x87, content: ipBytes))
            }
        }

        let sanExtension = sequence(
            oid([2, 5, 29, 17])
            + octetString(sequence(sanEntries))
        )

        return sequence(basicConstraints + keyUsage + extKeyUsage + sanExtension)
    }

    private static func parseIPBytes(_ ip: String) -> Data? {
        var addr4 = in_addr()
        if inet_pton(AF_INET, ip, &addr4) == 1 {
            return withUnsafeBytes(of: addr4.s_addr) { Data($0) }
        }
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, ip, &addr6) == 1 {
            return withUnsafeBytes(of: addr6) { Data($0) }
        }
        return nil
    }

    private static func orderedUnique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in values where !value.isEmpty {
            if seen.insert(value).inserted {
                result.append(value)
            }
        }
        return result
    }

    // MARK: - ASN.1 DER Primitives

    private static func tlv(tag: UInt8, content: Data) -> Data {
        var output = Data([tag])
        let count = content.count
        if count < 0x80 {
            output.append(UInt8(count))
        } else {
            var lengthBytes: [UInt8] = []
            var remaining = count
            while remaining > 0 {
                lengthBytes.insert(UInt8(remaining & 0xFF), at: 0)
                remaining >>= 8
            }
            output.append(0x80 | UInt8(lengthBytes.count))
            output.append(contentsOf: lengthBytes)
        }
        output.append(content)
        return output
    }

    private static func sequence(_ content: Data) -> Data {
        tlv(tag: 0x30, content: content)
    }

    private static func set(_ content: Data) -> Data {
        tlv(tag: 0x31, content: content)
    }

    private static func explicitTag(_ tagNumber: UInt8, _ content: Data) -> Data {
        tlv(tag: 0xA0 | tagNumber, content: content)
    }

    private static func boolean(_ value: Bool) -> Data {
        tlv(tag: 0x01, content: Data([value ? 0xFF : 0x00]))
    }

    private static func integer(_ rawBytes: Data) -> Data {
        var bytes = Array(rawBytes)
        while bytes.count > 1, bytes[0] == 0x00, (bytes[1] & 0x80) == 0 {
            bytes.removeFirst()
        }
        if bytes.isEmpty {
            bytes = [0x00]
        } else if (bytes[0] & 0x80) != 0 {
            bytes.insert(0x00, at: 0)
        }
        return tlv(tag: 0x02, content: Data(bytes))
    }

    private static func bitString(_ payload: Data) -> Data {
        var content = Data([0x00])
        content.append(payload)
        return tlv(tag: 0x03, content: content)
    }

    private static func octetString(_ payload: Data) -> Data {
        tlv(tag: 0x04, content: payload)
    }

    private static func utf8String(_ text: String) -> Data {
        tlv(tag: 0x0C, content: Data(text.utf8))
    }

    private static func utcTime(_ date: Date) -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyMMddHHmmss'Z'"
        return tlv(tag: 0x17, content: Data(formatter.string(from: date).utf8))
    }

    private static func oid(_ components: [UInt]) -> Data {
        precondition(components.count >= 2)
        var encoded = Data([UInt8(components[0] * 40 + components[1])])
        for component in components.dropFirst(2) {
            var value = component
            var chunks: [UInt8] = [UInt8(value & 0x7F)]
            value >>= 7
            while value > 0 {
                chunks.insert(UInt8((value & 0x7F) | 0x80), at: 0)
                value >>= 7
            }
            encoded.append(contentsOf: chunks)
        }
        return tlv(tag: 0x06, content: encoded)
    }
}
