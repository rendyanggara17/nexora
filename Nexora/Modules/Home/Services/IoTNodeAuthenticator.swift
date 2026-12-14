import Foundation

/// Keeps the small set of active node credentials in memory so the broker can
/// authenticate a CONNECT without a SQLite round trip.
///
/// Only hashes are cached. `replace` is called after provisioning, removal, or
/// any reload, which makes token rotation and revocation effective on the next
/// connection.
final class IoTNodeAuthenticator: MQTTNodeAuthenticating, @unchecked Sendable {
    private struct Entry {
        let tokenHash: String
        let identity: MQTTClientIdentity
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    func replace(_ credentials: [IoTNodeCredential]) {
        var next: [String: Entry] = [:]

        for credential in credentials {
            let username = credential.node.clientID.lowercased()
            guard !username.isEmpty else { continue }
            next[username] = Entry(
                tokenHash: credential.tokenHash,
                identity: MQTTClientIdentity(
                    nodeID: credential.node.clientID,
                    displayName: credential.node.name
                )
            )
        }

        lock.lock()
        entries = next
        lock.unlock()
    }

    func authenticate(username: String, password: String) -> MQTTClientIdentity? {
        let key = username.lowercased()
        let hash = DeviceSecretHasher.hash(password)

        lock.lock()
        let entry = entries[key]
        lock.unlock()

        guard let entry, Self.constantTimeEquals(entry.tokenHash, hash) else {
            return nil
        }
        return entry.identity
    }

    var activeNodeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    private static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf8)
        let right = Array(rhs.utf8)
        guard left.count == right.count else { return false }

        var difference: UInt8 = 0
        for index in left.indices {
            difference |= left[index] ^ right[index]
        }
        return difference == 0
    }
}
