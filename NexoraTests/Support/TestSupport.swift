import Foundation
@testable import Nexora

final class TestLogger: Logging {
    struct Entry: Equatable {
        let level: LogLevel
        let message: String
    }

    private let lock = NSLock()
    private var storage: [Entry] = []

    var entries: [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func log(_ level: LogLevel, message: String, metadata: [String: String]) {
        lock.lock()
        defer { lock.unlock() }
        storage.append(Entry(level: level, message: message))
    }
}

final class InMemoryConfigurationStore: ConfigurationStoring {
    private var values: [String: Any] = [:]

    func object(forKey key: String) -> Any? {
        values[key]
    }

    func set(_ value: Any?, forKey key: String) {
        values[key] = value
    }

    func removeObject(forKey key: String) {
        values.removeValue(forKey: key)
    }
}

enum TestSupport {
    static func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("NexoraTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

/// Deterministic secrets for pairing tests.
final class StubDeviceSecrets: DeviceSecretGenerating, @unchecked Sendable {
    private let lock = NSLock()
    private let codes: [String]
    private let tokens: [String]
    private var codeIndex = 0
    private var tokenIndex = 0

    init(
        codes: [String] = ["ABCD-EFGH"],
        tokens: [String] = ["nxr_token_one"]
    ) {
        self.codes = codes
        self.tokens = tokens
    }

    func makePairingCode() -> String {
        lock.lock()
        defer { lock.unlock() }

        let code = codes[min(codeIndex, codes.count - 1)]
        codeIndex += 1
        return code
    }

    func makeCredentialToken() -> String {
        lock.lock()
        defer { lock.unlock() }

        let token = tokens[min(tokenIndex, tokens.count - 1)]
        tokenIndex += 1
        return token
    }
}

final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(_ start: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.value = start
    }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func advance(_ interval: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        value = value.addingTimeInterval(interval)
    }
}

struct SampleError: LocalizedError {
    let message: String

    var errorDescription: String? { message }
}

/// Test double for security-scoped bookmarks.
///
/// Security-scoped bookmarks require a user-selected URL and sandbox
/// extensions, which unit tests do not have. The fake records the URL that the
/// service should restore and reports access as granted.
final class FakeFilesRootAccessProvider: FilesRootAccessProviding, @unchecked Sendable {
    private(set) var storedURL: URL?
    var isStale = false
    private(set) var didStartAccessing = false
    private(set) var didStopAccessing = false

    func makeBookmark(for url: URL) throws -> Data {
        storedURL = url
        return Data(url.path.utf8)
    }

    func resolveBookmark(_ data: Data) throws -> (url: URL, isStale: Bool) {
        guard let storedURL else {
            throw SampleError(message: "No stored bookmark.")
        }
        return (storedURL, isStale)
    }

    @discardableResult
    func startAccessing(_ url: URL) -> Bool {
        didStartAccessing = true
        return true
    }

    func stopAccessing(_ url: URL) {
        didStopAccessing = true
    }
}

@MainActor
struct StubModule: NexoraModule {
    let identifier: ModuleIdentifier
    var title = "Stub"
    var systemImage = "square"
    var availability: ModuleAvailability = .available
    var error: Error?

    func initialize(context: ModuleContext) async throws {
        if let error {
            throw error
        }
    }
}
