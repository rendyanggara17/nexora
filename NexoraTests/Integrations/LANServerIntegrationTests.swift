@testable import Nexora
import Security
import XCTest

@MainActor
final class LANServerIntegrationTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var server: LANHTTPServer!
    private var devicesService: DevicesService!
    private var notesRepository: NotesRepository!
    private var filesRepository: FileIndexRepository!
    private var baseURL: URL!
    private var session: URLSession!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = try TestSupport.makeTemporaryDirectory()
        let logger = TestLogger()
        database = DatabaseManager(
            databaseURL: directory.appendingPathComponent("nexora.sqlite"),
            migrations: DatabaseMigrations.all,
            logger: logger
        )
    }

    override func tearDownWithError() throws {
        server?.stop()
        session?.invalidateAndCancel()
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        try super.tearDownWithError()
    }

    private func startHTTPSServer(shareRoot: URL? = nil) async throws {
        try await database.initialize()
        let logger = TestLogger()
        let devicesRepo = DevicesRepository(database: database)
        let secrets = StubDeviceSecrets(
            codes: ["PAIR-5B01", "PAIR-5B02"],
            tokens: ["nxr_live_first", "nxr_live_rotated"]
        )
        devicesService = DevicesService(logger: logger, repository: devicesRepo, secrets: secrets)
        await devicesService.start()

        let authService = DeviceAuthService(repository: devicesRepo, logger: logger)
        notesRepository = NotesRepository(database: database)
        filesRepository = FileIndexRepository(database: database)

        let identityManager = TLSIdentityManager(store: InMemoryTLSIdentityStore(), logger: logger)
        let loadedIdentity = try await identityManager.loadOrCreateIdentity(lanIPAddresses: [])
        let expectedFingerprint = loadedIdentity.snapshot.fingerprintSHA256

        let router = LANRouter(
            authService: authService,
            pairingHandler: IntegrationPairingBridge(service: devicesService),
            statusProvider: IntegrationStatusProvider(),
            notesReader: notesRepository,
            filesReader: filesRepository,
            shareReader: shareRoot.map { ShareService(rootURL: $0, logger: logger) },
            rateLimiter: PairingRateLimiter(maxFailures: 3, windowSeconds: 300, lockoutSeconds: 900),
            certificateFingerprintProvider: { expectedFingerprint },
            logger: logger
        )

        server = LANHTTPServer(router: router, logger: logger)
        let port = try await server.start(
            configuration: LANServerConfiguration(
                port: 0,
                bindScope: .loopbackOnly,
                bonjourServiceName: nil,
                tlsIdentity: loadedIdentity.identity
            )
        )

        baseURL = URL(string: "https://127.0.0.1:\(port)")!
        let delegate = PinnedCertificateDelegate(expectedFingerprint: expectedFingerprint)
        session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
    }

    func testEndToEndHTTPSPairingStatusNotesFilesRotationAndRevocation() async throws {
        try await startHTTPSServer()

        // 1. Static PWA shell loads over HTTPS without credentials.
        let (shellData, shellResponse) = try await session.data(from: baseURL)
        let shellHTTP = try XCTUnwrap(shellResponse as? HTTPURLResponse)
        XCTAssertEqual(shellHTTP.statusCode, 200)
        XCTAssertTrue(String(decoding: shellData, as: UTF8.self).contains("Nexora"))

        // 2. Host generates pairing code; client pairs over HTTPS.
        await devicesService.generatePairingCode()
        var pairRequest = URLRequest(url: baseURL.appendingPathComponent("api/v1/devices/pair"))
        pairRequest.httpMethod = "POST"
        pairRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        pairRequest.httpBody = Data(
            "{\"code\":\"PAIR-5B01\",\"name\":\"MatePad Mini\",\"platform\":\"harmonyOS\"}".utf8
        )

        let (pairData, pairResponse) = try await session.data(for: pairRequest)
        let pairHTTP = try XCTUnwrap(pairResponse as? HTTPURLResponse)
        XCTAssertEqual(pairHTTP.statusCode, 201)

        let pairJSON = try JSONSerialization.jsonObject(with: pairData) as? [String: Any]
        let token = try XCTUnwrap(pairJSON?["token"] as? String)
        XCTAssertEqual(token, "nxr_live_first")

        // 3. Status succeeds (200), Notes returns 403 before capability grant.
        let (_, statusHTTP) = try await get("/api/v1/status", token: token)
        XCTAssertEqual(statusHTTP.statusCode, 200)

        let (_, notesDeniedHTTP) = try await get("/api/v1/notes", token: token)
        XCTAssertEqual(notesDeniedHTTP.statusCode, 403)

        // 4. Grant notesRead and verify cached note is returned over HTTPS.
        let pairedDevice = try XCTUnwrap(devicesService.devices.first)
        await devicesService.setCapability(.notesRead, enabled: true, for: pairedDevice)

        let now = Date()
        try await notesRepository.upsert([
            Note(
                id: UUID(),
                sourceNoteID: "x-coredata://note/lan-1",
                title: "LAN Test Note",
                contentHTML: "<p>Hello MatePad</p>",
                plainText: "Hello MatePad",
                createdAt: now,
                modifiedAt: now,
                sourceModifiedAt: now
            )
        ])

        let (notesData, notesOKHTTP) = try await get("/api/v1/notes", token: token)
        XCTAssertEqual(notesOKHTTP.statusCode, 200)
        XCTAssertTrue(String(decoding: notesData, as: UTF8.self).contains("LAN Test Note"))

        // 5. Rotate credential: old token fails (401), new token succeeds (200).
        let updatedDevice = try XCTUnwrap(devicesService.devices.first)
        let rotated = await devicesService.rotateCredential(for: updatedDevice)
        let rotatedToken = try XCTUnwrap(rotated?.token)
        XCTAssertEqual(rotatedToken, "nxr_live_rotated")

        let (_, oldTokenHTTP) = try await get("/api/v1/status", token: token)
        XCTAssertEqual(oldTokenHTTP.statusCode, 401)

        let (_, newTokenHTTP) = try await get("/api/v1/status", token: rotatedToken)
        XCTAssertEqual(newTokenHTTP.statusCode, 200)

        // 6. Revoke device: rotated token fails immediately (401).
        await devicesService.revoke(updatedDevice)
        let (_, revokedHTTP) = try await get("/api/v1/status", token: rotatedToken)
        XCTAssertEqual(revokedHTTP.statusCode, 401)

        await database.close()
    }

    func testStreamedShareDownloadAndUploadOverHTTPS() async throws {
        let shareRoot = directory.appendingPathComponent("Shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shareRoot, withIntermediateDirectories: true)

        let downloadPayload = Data(repeating: 0x11, count: 700 * 1024)
        try downloadPayload.write(to: shareRoot.appendingPathComponent("large.bin"))

        try await startHTTPSServer(shareRoot: shareRoot)

        await devicesService.generatePairingCode()
        var pairRequest = URLRequest(url: baseURL.appendingPathComponent("api/v1/devices/pair"))
        pairRequest.httpMethod = "POST"
        pairRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        pairRequest.httpBody = Data(
            "{\"code\":\"PAIR-5B01\",\"name\":\"MatePad Mini\",\"platform\":\"harmonyOS\"}".utf8
        )

        let (pairData, pairResponse) = try await session.data(for: pairRequest)
        XCTAssertEqual((pairResponse as? HTTPURLResponse)?.statusCode, 201)
        let pairJSON = try JSONSerialization.jsonObject(with: pairData) as? [String: Any]
        let token = try XCTUnwrap(pairJSON?["token"] as? String)

        let device = try XCTUnwrap(devicesService.devices.first)
        await devicesService.setCapability(.filesRead, enabled: true, for: device)
        await devicesService.setCapability(.filesWrite, enabled: true, for: device)

        let (downloaded, downloadHTTP) = try await get(
            "/api/v1/share/download?path=large.bin",
            token: token
        )
        XCTAssertEqual(downloadHTTP.statusCode, 200)
        XCTAssertEqual(downloadHTTP.expectedContentLength, Int64(downloadPayload.count))
        XCTAssertEqual(downloaded, downloadPayload)

        let rangeURL = try XCTUnwrap(
            URL(string: "/api/v1/share/download?path=large.bin", relativeTo: baseURL)
        )
        var rangeRequest = URLRequest(url: rangeURL)
        rangeRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        rangeRequest.setValue("bytes=100-1123", forHTTPHeaderField: "Range")

        let (partial, partialHTTP) = try await session.data(for: rangeRequest)
        let partialHTTPResponse = try XCTUnwrap(partialHTTP as? HTTPURLResponse)
        XCTAssertEqual(partialHTTPResponse.statusCode, 206)
        XCTAssertEqual(
            partialHTTPResponse.value(forHTTPHeaderField: "Content-Range"),
            "bytes 100-1123/716800"
        )
        XCTAssertEqual(partial, downloadPayload.subdata(in: 100..<1124))

        // Larger than the 32 MB buffered request limit, so this only succeeds
        // when the server streams the body to disk.
        let uploadPayload = Data(repeating: 0x22, count: 33 * 1024 * 1024)
        let uploadURL = try XCTUnwrap(
            URL(string: "/api/v1/share/upload?path=uploaded.bin", relativeTo: baseURL)
        )
        var uploadRequest = URLRequest(url: uploadURL)
        uploadRequest.httpMethod = "POST"
        uploadRequest.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        uploadRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        uploadRequest.httpBody = uploadPayload

        let (_, uploadResponse) = try await session.data(for: uploadRequest)
        XCTAssertEqual((uploadResponse as? HTTPURLResponse)?.statusCode, 201)
        XCTAssertEqual(
            try Data(contentsOf: shareRoot.appendingPathComponent("uploaded.bin")),
            uploadPayload
        )

        await database.close()
    }

    private func get(_ path: String, token: String?) async throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(URL(string: path, relativeTo: baseURL))
        var request = URLRequest(url: url)
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        return (data, http)
    }
}

private final class PinnedCertificateDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let expectedFingerprint: String

    init(expectedFingerprint: String) {
        self.expectedFingerprint = expectedFingerprint
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        let der = SecCertificateCopyData(leaf) as Data
        let actualFingerprint = X509CertificateGenerator.sha256Fingerprint(of: der)
        if actualFingerprint == expectedFingerprint {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

private final class IntegrationPairingBridge: LANPairingHandling, @unchecked Sendable {
    private let service: DevicesService

    init(service: DevicesService) {
        self.service = service
    }

    @MainActor
    func pairDevice(
        code: String,
        name: String,
        platform: DevicePlatform
    ) async -> Result<IssuedDeviceCredential, DevicePairingError> {
        await service.pairFromLAN(using: code, name: name, platform: platform)
    }
}

private struct IntegrationStatusProvider: LANStatusProviding {
    func currentStatus() async -> LANHostStatusSnapshot {
        LANHostStatusSnapshot(
            version: "0.5.1 (1)",
            schemaVersion: 4,
            hostName: "Integration Host",
            modules: []
        )
    }
}
