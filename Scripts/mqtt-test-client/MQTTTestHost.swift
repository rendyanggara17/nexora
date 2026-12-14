import Foundation
import Security

/// The app's `LANBindScope` normally lives in `ConfigurationManager.swift`.
/// The harness compiles only the MQTT/TLS core, so it provides the same enum
/// rather than pulling the whole configuration layer into the tool.
enum LANBindScope: String, Sendable {
    case lan
    case loopbackOnly
}

enum MQTTTestHostError: LocalizedError {
    case missingArgument(String)
    case invalidArgument(String)
    case keyCreationFailed(String)
    case certificateCreationFailed
    case identityCreationFailed
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingArgument(let name):
            return "Missing required argument --\(name)."
        case .invalidArgument(let name):
            return "Invalid argument --\(name)."
        case .keyCreationFailed(let detail):
            return "Could not create the TLS private key: \(detail)"
        case .certificateCreationFailed:
            return "Could not create the TLS certificate."
        case .identityCreationFailed:
            return "Could not bind the TLS certificate and private key."
        case .writeFailed(let detail):
            return "Could not write the readiness file: \(detail)"
        }
    }
}

final class StaticTokenAuthenticator: MQTTNodeAuthenticating, @unchecked Sendable {
    private let username: String
    private let password: String
    private let identity: MQTTClientIdentity

    init(username: String, password: String, identity: MQTTClientIdentity) {
        self.username = username.lowercased()
        self.password = password
        self.identity = identity
    }

    func authenticate(username: String, password: String) -> MQTTClientIdentity? {
        guard username.lowercased() == self.username, password == self.password else {
            return nil
        }
        return identity
    }
}

final class HostLogger: Logging, @unchecked Sendable {
    private let verbose: Bool
    private let lock = NSLock()

    init(verbose: Bool) {
        self.verbose = verbose
    }

    func log(_ level: LogLevel, message: String, metadata: [String: String]) {
        guard verbose || level >= .warning else { return }

        lock.lock()
        defer { lock.unlock() }

        let context = metadata
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ", ")
        let suffix = context.isEmpty ? "" : " {\(context)}"
        FileHandle.standardError.write(Data("[\(level.label)] \(message)\(suffix)\n".utf8))
    }
}

@main
struct MQTTTestHost {
    static func main() async throws {
        var options: [String: String] = [:]
        var verbose = false
        var iterator = CommandLine.arguments.dropFirst().makeIterator()

        while let argument = iterator.next() {
            if argument == "--verbose" {
                verbose = true
                continue
            }
            guard argument.hasPrefix("--") else {
                throw MQTTTestHostError.invalidArgument(argument)
            }
            guard let value = iterator.next() else {
                throw MQTTTestHostError.missingArgument(String(argument.dropFirst(2)))
            }
            options[String(argument.dropFirst(2))] = value
        }

        func required(_ name: String) throws -> String {
            guard let value = options[name], !value.isEmpty else {
                throw MQTTTestHostError.missingArgument(name)
            }
            return value
        }

        let nodeID = try required("node-id")
        let token = try required("token")
        let certificatePath = try required("ca-out")
        let readyPath = try required("ready-file")

        let authenticator = StaticTokenAuthenticator(
            username: nodeID,
            password: token,
            identity: MQTTClientIdentity(nodeID: nodeID, displayName: "MQTT test node")
        )
        let logger = HostLogger(verbose: verbose)
        let broker = MQTTBroker(authenticator: authenticator, logger: logger)

        let generated = try X509CertificateGenerator.generateSelfSigned(
            commonName: "Nexora MQTT Test Host",
            dnsNames: ["localhost"],
            ipAddresses: ["127.0.0.1", "::1"]
        )
        let identity = try makeIdentity(from: generated)
        let server = MQTTNetworkServer(broker: broker, logger: logger)

        let port = try await server.start(
            configuration: MQTTNetworkConfiguration(
                port: 0,
                bindScope: .loopbackOnly,
                tlsIdentity: identity
            )
        )

        do {
            try generated.pemString.write(
                to: URL(fileURLWithPath: certificatePath),
                atomically: true,
                encoding: .utf8
            )
        } catch {
            throw MQTTTestHostError.writeFailed(error.localizedDescription)
        }

        let ready: [String: Any] = [
            "port": Int(port),
            "host": "127.0.0.1",
            "node_id": nodeID,
            "ca_file": certificatePath,
            "fingerprint": generated.fingerprintSHA256
        ]
        do {
            let data = try JSONSerialization.data(withJSONObject: ready, options: [.sortedKeys])
            try data.write(to: URL(fileURLWithPath: readyPath), options: .atomic)
        } catch {
            throw MQTTTestHostError.writeFailed(error.localizedDescription)
        }

        print("READY 127.0.0.1:\(port) node=\(nodeID) fingerprint=\(generated.fingerprintSHA256)")
        fflush(stdout)

        // Keep the broker and its listeners alive until the shell script sends
        // SIGTERM. `dispatchMain()` is not safe to mix with Swift concurrency's
        // async main, so suspend this task instead.
        while true {
            try await Task.sleep(nanoseconds: 60_000_000_000)
        }
    }

    private static func makeIdentity(from generated: GeneratedTLSCertificate) throws -> SecIdentity {
        let keyAttributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrKeySizeInBits: 256
        ]

        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateWithData(
            generated.privateKeyX963 as CFData,
            keyAttributes as CFDictionary,
            &error
        ) else {
            let detail = error?.takeRetainedValue().localizedDescription ?? "unknown error"
            throw MQTTTestHostError.keyCreationFailed(detail)
        }

        guard let certificate = SecCertificateCreateWithData(
            nil,
            generated.certificateDER as CFData
        ) else {
            throw MQTTTestHostError.certificateCreationFailed
        }

        guard let identity = SecIdentityCreate(nil, certificate, privateKey) else {
            throw MQTTTestHostError.identityCreationFailed
        }

        return identity
    }
}
