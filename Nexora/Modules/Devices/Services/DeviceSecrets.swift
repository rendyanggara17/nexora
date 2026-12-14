import CryptoKit
import Foundation

/// Generates the two secrets used by device pairing.
///
/// Injected so tests can use deterministic values instead of random ones.
protocol DeviceSecretGenerating: Sendable {
    /// A short, human-typable, one-time pairing code.
    func makePairingCode() -> String

    /// A long-lived bearer credential for an authenticated device.
    func makeCredentialToken() -> String
}

struct SystemDeviceSecretGenerator: DeviceSecretGenerating {
    static let pairingCodeLength = 8

    /// Crockford-style alphabet: no `I`, `L`, `O`, `0`, or `1`, so the code is
    /// unambiguous when read from the host screen.
    private static let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
    private static let tokenByteCount = 32

    func makePairingCode() -> String {
        var generator = SystemRandomNumberGenerator()
        let characters = (0..<Self.pairingCodeLength).compactMap { _ in
            Self.alphabet.randomElement(using: &generator)
        }
        let raw = String(characters)
        let midpoint = raw.index(raw.startIndex, offsetBy: raw.count / 2)
        return "\(raw[..<midpoint])-\(raw[midpoint...])"
    }

    func makeCredentialToken() -> String {
        var bytes = [UInt8](repeating: 0, count: Self.tokenByteCount)
        var generator = SystemRandomNumberGenerator()

        for index in bytes.indices {
            bytes[index] = UInt8.random(in: .min ... .max, using: &generator)
        }

        let base64 = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")

        return "nxr_\(base64)"
    }
}

/// Hashes pairing codes and credentials before they reach SQLite.
///
/// Credentials are high-entropy random tokens, so an unsalted SHA-256 is
/// sufficient (this is not password storage). Pairing codes have less entropy,
/// which is why they are short-lived, single-use, and invalidated when a new
/// code is generated.
enum DeviceSecretHasher {
    static func hash(_ secret: String) -> String {
        SHA256.hash(data: Data(secret.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    /// Canonical form for user-typed pairing codes: uppercase, letters and
    /// digits only. Accepts `abcd-efgh`, `ABCD EFGH`, or `ABCDEFGH`.
    static func canonicalPairingCode(_ code: String) -> String {
        let allowed = Set("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
        return String(
            code.uppercased().filter { allowed.contains($0) }
        )
    }
}
