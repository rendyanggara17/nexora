@testable import Nexora
import XCTest

@MainActor
final class LANRouterTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var devicesService: DevicesService!
    private var authService: DeviceAuthService!
    private var notesRepository: NotesRepository!
    private var filesRepository: FileIndexRepository!
    private var clock: MutableClock!
    private var router: LANRouter!
    private var shareRoot: URL?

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
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        try super.tearDownWithError()
    }

    private func bootstrap(
        codes: [String] = ["ABCD-EFGH"],
        tokens: [String] = ["nxr_first_token", "nxr_rotated_token"],
        maxPairingFailures: Int = 5,
        shareRoot: URL? = nil,
        homeProvider: (any LANHomeProviding)? = nil,
        clipboardProvider: (any LANClipboardProviding)? = nil,
        stockProvider: (any LANStockProviding)? = nil
    ) async throws {
        self.shareRoot = shareRoot
        try await database.initialize()
        clock = MutableClock()
        let logger = TestLogger()
        let devicesRepo = DevicesRepository(database: database)
        let secrets = StubDeviceSecrets(codes: codes, tokens: tokens)

        devicesService = DevicesService(
            logger: logger,
            repository: devicesRepo,
            secrets: secrets,
            now: { [clock] in clock!.now }
        )
        await devicesService.start()
        authService = DeviceAuthService(repository: devicesRepo, logger: logger)
        notesRepository = NotesRepository(database: database)
        filesRepository = FileIndexRepository(database: database)

        let pairingBridge = TestPairingBridge(service: devicesService)
        let statusBridge = TestStatusProvider()
        let rateLimiter = PairingRateLimiter(
            maxFailures: maxPairingFailures,
            windowSeconds: 300,
            lockoutSeconds: 900
        )

        let shareReader = shareRoot.map { ShareService(rootURL: $0, logger: logger) }

        router = LANRouter(
            authService: authService,
            pairingHandler: pairingBridge,
            statusProvider: statusBridge,
            notesReader: notesRepository,
            filesReader: filesRepository,
            homeProvider: homeProvider,
            clipboardProvider: clipboardProvider,
            stockProvider: stockProvider,
            shareReader: shareReader,
            rateLimiter: rateLimiter,
            certificateFingerprintProvider: { "AA:BB:CC:DD" },
            logger: logger,
            now: { [clock] in clock!.now }
        )
    }

    func testAllAuthFailuresMapToGeneric401AndMissingCapabilityMapsTo403() async throws {
        try await bootstrap()
        await devicesService.generatePairingCode()
        let issued = await devicesService.pair(using: "ABCD-EFGH", name: "MatePad", platform: .harmonyOS)
        let token = try XCTUnwrap(issued?.token)

        let missingHeader = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/status", path: "/api/v1/status", queryItems: [:], headers: [:], body: Data()),
            remoteIP: "192.168.1.20"
        )
        let unknownToken = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/status", path: "/api/v1/status", queryItems: [:], headers: ["authorization": "Bearer nxr_wrong"], body: Data()),
            remoteIP: "192.168.1.20"
        )
        XCTAssertEqual(missingHeader.statusCode, 401)
        XCTAssertEqual(unknownToken.statusCode, 401)
        XCTAssertEqual(missingHeader.body, unknownToken.body)

        // Valid device with only `.status` gets 200 on /status and 403 on /notes and /files
        let statusOK = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/status", path: "/api/v1/status", queryItems: [:], headers: ["authorization": "Bearer \(token)"], body: Data()),
            remoteIP: "192.168.1.20"
        )
        XCTAssertEqual(statusOK.statusCode, 200)

        let notesForbidden = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/notes", path: "/api/v1/notes", queryItems: [:], headers: ["authorization": "Bearer \(token)"], body: Data()),
            remoteIP: "192.168.1.20"
        )
        let filesForbidden = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/files", path: "/api/v1/files", queryItems: [:], headers: ["authorization": "Bearer \(token)"], body: Data()),
            remoteIP: "192.168.1.20"
        )
        XCTAssertEqual(notesForbidden.statusCode, 403)
        XCTAssertEqual(filesForbidden.statusCode, 403)

        // Revoked device maps to the exact same generic 401 body.
        let device = try XCTUnwrap(devicesService.devices.first)
        await devicesService.revoke(device)
        let revokedRes = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/status", path: "/api/v1/status", queryItems: [:], headers: ["authorization": "Bearer \(token)"], body: Data()),
            remoteIP: "192.168.1.20"
        )
        XCTAssertEqual(revokedRes.statusCode, 401)
        XCTAssertEqual(revokedRes.body, unknownToken.body)

        await database.close()
    }

    func testPairingRateLimitAndGenericErrorResponse() async throws {
        try await bootstrap(maxPairingFailures: 2)
        await devicesService.generatePairingCode()

        let wrongPayload = Data("{\"code\":\"WRONG-CODE\",\"name\":\"Tablet\",\"platform\":\"harmonyOS\"}".utf8)
        let expiredHintPayload = Data("{\"code\":\"ZZZZ-ZZZZ\",\"name\":\"Tablet\",\"platform\":\"harmonyOS\"}".utf8)

        let first = await router.handle(
            HTTPRequest(method: "POST", target: "/api/v1/devices/pair", path: "/api/v1/devices/pair", queryItems: [:], headers: [:], body: wrongPayload),
            remoteIP: "192.168.1.77"
        )
        XCTAssertEqual(first.statusCode, 401)

        // Second failure trips lockout -> 429
        let second = await router.handle(
            HTTPRequest(method: "POST", target: "/api/v1/devices/pair", path: "/api/v1/devices/pair", queryItems: [:], headers: [:], body: expiredHintPayload),
            remoteIP: "192.168.1.77"
        )
        XCTAssertEqual(second.statusCode, 429)
        XCTAssertEqual(second.headers["Retry-After"], "900")

        // Even the valid code from that locked-out IP is blocked while locked out.
        let validPayload = Data("{\"code\":\"ABCD-EFGH\",\"name\":\"Tablet\",\"platform\":\"harmonyOS\"}".utf8)
        let blockedValid = await router.handle(
            HTTPRequest(method: "POST", target: "/api/v1/devices/pair", path: "/api/v1/devices/pair", queryItems: [:], headers: [:], body: validPayload),
            remoteIP: "192.168.1.77"
        )
        XCTAssertEqual(blockedValid.statusCode, 429)

        // A different IP can still pair with the valid code.
        let differentIP = await router.handle(
            HTTPRequest(method: "POST", target: "/api/v1/devices/pair", path: "/api/v1/devices/pair", queryItems: [:], headers: [:], body: validPayload),
            remoteIP: "192.168.1.88"
        )
        XCTAssertEqual(differentIP.statusCode, 201)

        await database.close()
    }

    func testPairingIssuesHttpOnlyCookieAndCookieAuthWorks() async throws {
        try await bootstrap()
        await devicesService.generatePairingCode()
        let payload = Data("{\"code\":\"ABCD-EFGH\",\"name\":\"Huawei\",\"platform\":\"harmonyOS\"}".utf8)

        let pairing = await router.handle(
            HTTPRequest(method: "POST", target: "/api/v1/devices/pair", path: "/api/v1/devices/pair", queryItems: [:], headers: [:], body: payload),
            remoteIP: "192.168.1.60"
        )
        XCTAssertEqual(pairing.statusCode, 201)

        let setCookie = try XCTUnwrap(pairing.headers["Set-Cookie"])
        XCTAssertTrue(setCookie.contains("nexora_device="))
        XCTAssertTrue(setCookie.contains("HttpOnly"))
        XCTAssertTrue(setCookie.contains("Secure"))
        XCTAssertTrue(setCookie.contains("SameSite=Strict"))

        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: pairing.body) as? [String: Any])
        let token = try XCTUnwrap(object["token"] as? String)

        let cookieAuth = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/status", path: "/api/v1/status", queryItems: [:], headers: ["cookie": "theme=dark; nexora_device=\(token)"], body: Data()),
            remoteIP: "192.168.1.60"
        )
        XCTAssertEqual(cookieAuth.statusCode, 200)

        let logout = await router.handle(
            HTTPRequest(method: "POST", target: "/api/v1/devices/logout", path: "/api/v1/devices/logout", queryItems: [:], headers: [:], body: Data()),
            remoteIP: "192.168.1.60"
        )
        XCTAssertEqual(logout.statusCode, 200)
        XCTAssertTrue(logout.headers["Set-Cookie"]?.contains("Max-Age=0") == true)

        await database.close()
    }

    func testNotesAndFilesReadEndpointsReturnExpectedDataWithoutHostPathLeak() async throws {
        try await bootstrap()
        await devicesService.generatePairingCode()
        let issued = await devicesService.pair(using: "ABCD-EFGH", name: "MacBook", platform: .macOS)
        let token = try XCTUnwrap(issued?.token)
        let device = try XCTUnwrap(devicesService.devices.first)

        await devicesService.setCapability(.notesRead, enabled: true, for: device)
        await devicesService.setCapability(.filesRead, enabled: true, for: device)

        let noteID = UUID()
        let now = clock.now
        try await notesRepository.upsert([
            Note(
                id: noteID,
                sourceNoteID: "x-coredata://note/1",
                title: "Architecture Checklist",
                contentHTML: "<div>Verify TLS pinning</div>",
                plainText: "Verify TLS pinning",
                folderID: "folder-1",
                folderName: "Nexora",
                createdAt: now,
                modifiedAt: now,
                sourceModifiedAt: now
            )
        ])

        let scanToken = try await filesRepository.beginIndex()
        try await filesRepository.upsert([
            IndexedFile(
                relativePath: "Shared/Documents/Spec.md",
                name: "Spec.md",
                kind: .document,
                mimeType: "text/markdown",
                byteSize: 2048,
                modifiedAt: now,
                isDirectory: false,
                availability: .local,
                offlinePolicy: .alwaysOffline,
                section: .shared,
                indexedAt: now,
                isFavorite: true
            )
        ], scanToken: scanToken)
        try await filesRepository.finishIndex(
            rootPath: "/Users/secret-host-path/My Drive/PEB",
            token: scanToken,
            fileCount: 1,
            indexedAt: now
        )
        try await filesRepository.setFavorite(true, relativePath: "Shared/Documents/Spec.md")

        let notesRes = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/notes?search=TLS", path: "/api/v1/notes", queryItems: ["search": "TLS"], headers: ["authorization": "Bearer \(token)"], body: Data()),
            remoteIP: "127.0.0.1"
        )
        XCTAssertEqual(notesRes.statusCode, 200)
        let notesText = String(decoding: notesRes.body, as: UTF8.self)
        XCTAssertTrue(notesText.contains("Architecture Checklist"))

        let singleNoteRes = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/notes/\(noteID.uuidString)", path: "/api/v1/notes/\(noteID.uuidString)", queryItems: [:], headers: ["authorization": "Bearer \(token)"], body: Data()),
            remoteIP: "127.0.0.1"
        )
        XCTAssertEqual(singleNoteRes.statusCode, 200)

        let filesRes = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/files?favoritesOnly=true", path: "/api/v1/files", queryItems: ["favoritesOnly": "true"], headers: ["authorization": "Bearer \(token)"], body: Data()),
            remoteIP: "127.0.0.1"
        )
        XCTAssertEqual(filesRes.statusCode, 200)
        let filesText = String(decoding: filesRes.body, as: UTF8.self)
        XCTAssertTrue(filesText.contains("Shared\\/Documents\\/Spec.md") || filesText.contains("Shared/Documents/Spec.md"))
        XCTAssertFalse(filesText.contains("secret-host-path"))

        await database.close()
    }

    func testShareBrowseAndDownloadRequireFilesReadAndNeverLeakHostPath() async throws {
        let root = directory.appendingPathComponent("Shared", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("nexora-share".utf8).write(to: root.appendingPathComponent("welcome.txt"))
        try Data(repeating: 0x33, count: 64).write(to: root.appendingPathComponent("clip.mp4"))
        try Data("<script>alert(1)</script>".utf8).write(to: root.appendingPathComponent("page.html"))
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Docs", isDirectory: true),
            withIntermediateDirectories: true
        )

        try await bootstrap(shareRoot: root)
        await devicesService.generatePairingCode()
        let issued = await devicesService.pair(using: "ABCD-EFGH", name: "MatePad Mini", platform: .harmonyOS)
        let token = try XCTUnwrap(issued?.token)

        let forbidden = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/share", path: "/api/v1/share", queryItems: [:], headers: ["authorization": "Bearer \(token)"], body: Data()),
            remoteIP: "192.168.1.40"
        )
        XCTAssertEqual(forbidden.statusCode, 403)

        let device = try XCTUnwrap(devicesService.devices.first)
        await devicesService.setCapability(.filesRead, enabled: true, for: device)

        let listing = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/share", path: "/api/v1/share", queryItems: [:], headers: ["authorization": "Bearer \(token)"], body: Data()),
            remoteIP: "192.168.1.40"
        )
        XCTAssertEqual(listing.statusCode, 200)
        let listingText = String(decoding: listing.body, as: UTF8.self)
        XCTAssertTrue(listingText.contains("welcome.txt"))
        XCTAssertTrue(listingText.contains("Docs"))
        XCTAssertFalse(listingText.contains(root.path))

        let download = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/share/download?path=welcome.txt", path: "/api/v1/share/download", queryItems: ["path": "welcome.txt"], headers: ["authorization": "Bearer \(token)"], body: Data()),
            remoteIP: "192.168.1.40"
        )
        XCTAssertEqual(download.statusCode, 200)
        let downloadBody = try XCTUnwrap(download.fileBody)
        XCTAssertEqual(downloadBody.byteCount, 12)
        XCTAssertEqual(try Data(contentsOf: downloadBody.url), Data("nexora-share".utf8))
        downloadBody.cleanup()
        XCTAssertEqual(download.headers["Content-Type"], "text/plain")
        XCTAssertTrue(download.headers["Content-Disposition"]?.contains("welcome.txt") == true)
        XCTAssertEqual(download.headers["Accept-Ranges"], "bytes")

        let partial = await router.handle(
            HTTPRequest(
                method: "GET",
                target: "/api/v1/share/download?path=welcome.txt",
                path: "/api/v1/share/download",
                queryItems: ["path": "welcome.txt"],
                headers: ["authorization": "Bearer \(token)", "range": "bytes=0-3"],
                body: Data()
            ),
            remoteIP: "192.168.1.40"
        )
        XCTAssertEqual(partial.statusCode, 206)
        XCTAssertEqual(partial.headers["Content-Range"], "bytes 0-3/12")
        XCTAssertEqual(partial.fileBody?.offset, 0)
        XCTAssertEqual(partial.fileBody?.byteCount, 4)
        partial.fileBody?.cleanup()

        let suffix = await router.handle(
            HTTPRequest(
                method: "GET",
                target: "/api/v1/share/download?path=welcome.txt",
                path: "/api/v1/share/download",
                queryItems: ["path": "welcome.txt"],
                headers: ["authorization": "Bearer \(token)", "range": "bytes=-4"],
                body: Data()
            ),
            remoteIP: "192.168.1.40"
        )
        XCTAssertEqual(suffix.statusCode, 206)
        XCTAssertEqual(suffix.headers["Content-Range"], "bytes 8-11/12")
        XCTAssertEqual(suffix.fileBody?.offset, 8)
        suffix.fileBody?.cleanup()

        let unsatisfiable = await router.handle(
            HTTPRequest(
                method: "GET",
                target: "/api/v1/share/download?path=welcome.txt",
                path: "/api/v1/share/download",
                queryItems: ["path": "welcome.txt"],
                headers: ["authorization": "Bearer \(token)", "range": "bytes=99-"],
                body: Data()
            ),
            remoteIP: "192.168.1.40"
        )
        XCTAssertEqual(unsatisfiable.statusCode, 416)
        XCTAssertEqual(unsatisfiable.headers["Content-Range"], "bytes */12")

        let inlineVideo = await router.handle(
            HTTPRequest(
                method: "GET",
                target: "/api/v1/share/download?path=clip.mp4&inline=true",
                path: "/api/v1/share/download",
                queryItems: ["path": "clip.mp4", "inline": "true"],
                headers: ["authorization": "Bearer \(token)"],
                body: Data()
            ),
            remoteIP: "192.168.1.40"
        )
        XCTAssertEqual(inlineVideo.statusCode, 200)
        XCTAssertTrue(inlineVideo.headers["Content-Disposition"]?.hasPrefix("inline") == true)
        inlineVideo.fileBody?.cleanup()

        // Inline HTML must stay an attachment so uploaded pages cannot run
        // script on the LAN origin.
        let inlineHTML = await router.handle(
            HTTPRequest(
                method: "GET",
                target: "/api/v1/share/download?path=page.html&inline=true",
                path: "/api/v1/share/download",
                queryItems: ["path": "page.html", "inline": "true"],
                headers: ["authorization": "Bearer \(token)"],
                body: Data()
            ),
            remoteIP: "192.168.1.40"
        )
        XCTAssertEqual(inlineHTML.statusCode, 200)
        XCTAssertTrue(inlineHTML.headers["Content-Disposition"]?.hasPrefix("attachment") == true)
        inlineHTML.fileBody?.cleanup()

        let traversal = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/share/download?path=../secret", path: "/api/v1/share/download", queryItems: ["path": "../secret"], headers: ["authorization": "Bearer \(token)"], body: Data()),
            remoteIP: "192.168.1.40"
        )
        XCTAssertEqual(traversal.statusCode, 400)

        await database.close()
    }

    func testShareUploadRequiresFilesWriteAndBlocksSilentOverwrite() async throws {
        let root = directory.appendingPathComponent("UploadRoot", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        try await bootstrap(shareRoot: root)
        await devicesService.generatePairingCode()
        let issued = await devicesService.pair(using: "ABCD-EFGH", name: "MatePad", platform: .harmonyOS)
        let token = try XCTUnwrap(issued?.token)
        let device = try XCTUnwrap(devicesService.devices.first)

        let body = Data("upload-body".utf8)
        let request = HTTPRequest(
            method: "POST",
            target: "/api/v1/share/upload?path=note.txt",
            path: "/api/v1/share/upload",
            queryItems: ["path": "note.txt"],
            headers: ["authorization": "Bearer \(token)"],
            body: body
        )

        let forbidden = await router.handle(request, remoteIP: "192.168.1.70")
        XCTAssertEqual(forbidden.statusCode, 403)

        await devicesService.setCapability(.filesRead, enabled: true, for: device)
        await devicesService.setCapability(.filesWrite, enabled: true, for: device)

        let created = await router.handle(request, remoteIP: "192.168.1.70")
        XCTAssertEqual(created.statusCode, 201)
        XCTAssertEqual(
            try String(contentsOf: root.appendingPathComponent("note.txt"), encoding: .utf8),
            "upload-body"
        )

        let conflict = await router.handle(request, remoteIP: "192.168.1.70")
        XCTAssertEqual(conflict.statusCode, 409)

        let overwriteRequest = HTTPRequest(
            method: "POST",
            target: "/api/v1/share/upload?path=note.txt&overwrite=true",
            path: "/api/v1/share/upload",
            queryItems: ["path": "note.txt", "overwrite": "true"],
            headers: ["authorization": "Bearer \(token)"],
            body: Data("replaced".utf8)
        )
        let overwritten = await router.handle(overwriteRequest, remoteIP: "192.168.1.70")
        XCTAssertEqual(overwritten.statusCode, 201)
        XCTAssertEqual(
            try String(contentsOf: root.appendingPathComponent("note.txt"), encoding: .utf8),
            "replaced"
        )

        // The server hands large bodies over as a temporary file; the router
        // must pass that file to ShareService instead of buffering it.
        let staged = directory.appendingPathComponent("staged-upload.bin")
        let stagedData = Data(repeating: 0x41, count: 128 * 1024)
        try stagedData.write(to: staged)

        let streamed = await router.handle(
            HTTPRequest(
                method: "POST",
                target: "/api/v1/share/upload?path=streamed.bin",
                path: "/api/v1/share/upload",
                queryItems: ["path": "streamed.bin"],
                headers: ["authorization": "Bearer \(token)"],
                body: Data(),
                bodyFileURL: staged
            ),
            remoteIP: "192.168.1.70"
        )
        XCTAssertEqual(streamed.statusCode, 201)
        XCTAssertEqual(
            try Data(contentsOf: root.appendingPathComponent("streamed.bin")),
            stagedData
        )

        await database.close()
    }

    func testShareRenameAndDeleteRequireFilesManage() async throws {
        let root = directory.appendingPathComponent("ManageRoot", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("move-me".utf8).write(to: root.appendingPathComponent("note.txt"))
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Docs", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("keep".utf8).write(to: root.appendingPathComponent("Docs/readme.md"))

        try await bootstrap(shareRoot: root)
        await devicesService.generatePairingCode()
        let issued = await devicesService.pair(using: "ABCD-EFGH", name: "MatePad", platform: .harmonyOS)
        let token = try XCTUnwrap(issued?.token)
        let device = try XCTUnwrap(devicesService.devices.first)

        let rename = HTTPRequest(
            method: "POST",
            target: "/api/v1/share/rename?path=note.txt&to=Docs/note.txt",
            path: "/api/v1/share/rename",
            queryItems: ["path": "note.txt", "to": "Docs/note.txt"],
            headers: ["authorization": "Bearer \(token)"],
            body: Data()
        )

        let forbiddenRename = await router.handle(rename, remoteIP: "192.168.1.80")
        XCTAssertEqual(forbiddenRename.statusCode, 403)

        await devicesService.setCapability(.filesRead, enabled: true, for: device)
        await devicesService.setCapability(.filesManage, enabled: true, for: device)

        let renamed = await router.handle(rename, remoteIP: "192.168.1.80")
        XCTAssertEqual(renamed.statusCode, 200)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("note.txt").path))
        XCTAssertEqual(
            try String(contentsOf: root.appendingPathComponent("Docs/note.txt"), encoding: .utf8),
            "move-me"
        )

        let conflict = await router.handle(
            HTTPRequest(
                method: "POST",
                target: "/api/v1/share/rename?path=Docs/note.txt&to=Docs/readme.md",
                path: "/api/v1/share/rename",
                queryItems: ["path": "Docs/note.txt", "to": "Docs/readme.md"],
                headers: ["authorization": "Bearer \(token)"],
                body: Data()
            ),
            remoteIP: "192.168.1.80"
        )
        XCTAssertEqual(conflict.statusCode, 409)

        let nonEmpty = await router.handle(
            HTTPRequest(
                method: "DELETE",
                target: "/api/v1/share?path=Docs",
                path: "/api/v1/share",
                queryItems: ["path": "Docs"],
                headers: ["authorization": "Bearer \(token)"],
                body: Data()
            ),
            remoteIP: "192.168.1.80"
        )
        XCTAssertEqual(nonEmpty.statusCode, 409)

        let deleted = await router.handle(
            HTTPRequest(
                method: "DELETE",
                target: "/api/v1/share?path=Docs&recursive=true",
                path: "/api/v1/share",
                queryItems: ["path": "Docs", "recursive": "true"],
                headers: ["authorization": "Bearer \(token)"],
                body: Data()
            ),
            remoteIP: "192.168.1.80"
        )
        XCTAssertEqual(deleted.statusCode, 204)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Docs").path))

        await database.close()
    }

    func testHomeControlImpliesReadAccess() async throws {
        let homeProvider = TestHomeProvider()
        try await bootstrap(homeProvider: homeProvider)
        await devicesService.generatePairingCode()
        let issued = await devicesService.pair(using: "ABCD-EFGH", name: "Remote", platform: .harmonyOS)
        let token = try XCTUnwrap(issued?.token)
        let device = try XCTUnwrap(devicesService.devices.first)

        await devicesService.setCapability(.homeControl, enabled: true, for: device)

        let snapshot = await router.handle(
            HTTPRequest(
                method: "GET",
                target: "/api/v1/home",
                path: "/api/v1/home",
                queryItems: [:],
                headers: ["authorization": "Bearer \(token)"],
                body: Data()
            ),
            remoteIP: "192.168.1.32"
        )
        XCTAssertEqual(snapshot.statusCode, 200, "homeControl implies read access")
        let refreshed = try XCTUnwrap(devicesService.devices.first)
        XCTAssertTrue(refreshed.can(.homeRead))

        await database.close()
    }

    func testHomeRoutesRequireCapabilityAndForwardCommands() async throws {
        let homeProvider = TestHomeProvider()
        try await bootstrap(homeProvider: homeProvider)
        await devicesService.generatePairingCode()
        let issued = await devicesService.pair(using: "ABCD-EFGH", name: "Phone", platform: .harmonyOS)
        let token = try XCTUnwrap(issued?.token)
        let headers = ["authorization": "Bearer \(token)"]

        let forbidden = await router.handle(
            HTTPRequest(
                method: "GET",
                target: "/api/v1/home",
                path: "/api/v1/home",
                queryItems: [:],
                headers: headers,
                body: Data()
            ),
            remoteIP: "192.168.1.31"
        )
        XCTAssertEqual(forbidden.statusCode, 403)

        let device = try XCTUnwrap(devicesService.devices.first)
        await devicesService.setCapability(.homeRead, enabled: true, for: device)

        let snapshot = await router.handle(
            HTTPRequest(
                method: "GET",
                target: "/api/v1/home",
                path: "/api/v1/home",
                queryItems: [:],
                headers: headers,
                body: Data()
            ),
            remoteIP: "192.168.1.31"
        )
        XCTAssertEqual(snapshot.statusCode, 200)
        let snapshotText = String(decoding: snapshot.body, as: UTF8.self)
        XCTAssertTrue(snapshotText.contains("Living Room"))
        XCTAssertFalse(snapshotText.contains("token"))

        let endpointID = UUID()
        let commandBody = try JSONEncoder().encode([
            "endpointId": endpointID.uuidString,
            "value": "true"
        ])

        // Reading does not imply control.
        let readOnlyCommand = await router.handle(
            HTTPRequest(
                method: "POST",
                target: "/api/v1/home/command",
                path: "/api/v1/home/command",
                queryItems: [:],
                headers: headers,
                body: commandBody
            ),
            remoteIP: "192.168.1.31"
        )
        XCTAssertEqual(readOnlyCommand.statusCode, 403)

        await devicesService.setCapability(.homeControl, enabled: true, for: device)

        let command = await router.handle(
            HTTPRequest(
                method: "POST",
                target: "/api/v1/home/command",
                path: "/api/v1/home/command",
                queryItems: [:],
                headers: headers,
                body: commandBody
            ),
            remoteIP: "192.168.1.31"
        )
        XCTAssertEqual(command.statusCode, 200)
        let forwardedEndpoint = await homeProvider.commandEndpointID
        let forwardedValue = await homeProvider.commandValue
        XCTAssertEqual(forwardedEndpoint, endpointID)
        XCTAssertEqual(forwardedValue, "true")

        let sceneID = UUID()
        let sceneBody = try JSONEncoder().encode(["sceneId": sceneID.uuidString])
        let scene = await router.handle(
            HTTPRequest(
                method: "POST",
                target: "/api/v1/home/scene",
                path: "/api/v1/home/scene",
                queryItems: [:],
                headers: headers,
                body: sceneBody
            ),
            remoteIP: "192.168.1.31"
        )
        XCTAssertEqual(scene.statusCode, 200)
        let ranScene = await homeProvider.ranSceneID
        XCTAssertEqual(ranScene, sceneID)

        await database.close()
    }

    func testClipboardRoutesRequireCapabilityAndReturnBoundedPayloads() async throws {
        let longText = String(repeating: "clip ", count: 200)
        let item = ClipboardItem(
            kind: .text,
            text: longText,
            byteSize: longText.utf8.count,
            sourceAppName: "Safari",
            createdAt: Date(timeIntervalSince1970: 1_000)
        )
        let hugeText = String(repeating: "x", count: 250_000)
        let hugeItem = ClipboardItem(kind: .text, text: hugeText)
        let provider = TestClipboardProvider(items: [item, hugeItem])
        try await bootstrap(clipboardProvider: provider)
        await devicesService.generatePairingCode()
        let issued = await devicesService.pair(using: "ABCD-EFGH", name: "MatePad", platform: .harmonyOS)
        let token = try XCTUnwrap(issued?.token)
        let device = try XCTUnwrap(devicesService.devices.first)

        let headers = ["authorization": "Bearer \(token)"]

        // Without the clipboard capability the route is forbidden.
        let forbidden = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/clip/items", path: "/api/v1/clip/items", queryItems: [:], headers: headers, body: Data()),
            remoteIP: "192.168.1.40"
        )
        XCTAssertEqual(forbidden.statusCode, 403)

        await devicesService.setCapability(.clipboard, enabled: true, for: device)

        let list = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/clip/items", path: "/api/v1/clip/items", queryItems: ["limit": "10", "search": "clip"], headers: headers, body: Data()),
            remoteIP: "192.168.1.40"
        )
        XCTAssertEqual(list.statusCode, 200)

        let payload = try JSONSerialization.jsonObject(with: list.body) as? [String: Any]
        let items = try XCTUnwrap(payload?["items"] as? [[String: Any]])
        let summary = try XCTUnwrap(items.first)
        XCTAssertEqual(summary["kind"] as? String, "text")
        XCTAssertEqual(summary["sourceAppName"] as? String, "Safari")
        let preview = try XCTUnwrap(summary["preview"] as? String)
        XCTAssertLessThanOrEqual(preview.count, 501)
        // Rich text is never included in LAN payloads.
        XCTAssertNil(summary["richTextRTF"])
        XCTAssertLessThan(list.body.count, 20_000)
        XCTAssertFalse(try XCTUnwrap(String(data: list.body, encoding: .utf8)).contains(longText))

        let detail = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/clip/items/\(item.id.uuidString)", path: "/api/v1/clip/items/\(item.id.uuidString)", queryItems: [:], headers: headers, body: Data()),
            remoteIP: "192.168.1.40"
        )
        XCTAssertEqual(detail.statusCode, 200)
        let detailPayload = try JSONSerialization.jsonObject(with: detail.body) as? [String: Any]
        XCTAssertEqual(detailPayload?["text"] as? String, longText)
        XCTAssertEqual(detailPayload?["textTruncated"] as? Bool, false)

        let truncatedDetail = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/clip/items/\(hugeItem.id.uuidString)", path: "/api/v1/clip/items/\(hugeItem.id.uuidString)", queryItems: [:], headers: headers, body: Data()),
            remoteIP: "192.168.1.40"
        )
        XCTAssertEqual(truncatedDetail.statusCode, 200)
        let truncatedPayload = try JSONSerialization.jsonObject(with: truncatedDetail.body) as? [String: Any]
        XCTAssertEqual(truncatedPayload?["textTruncated"] as? Bool, true)
        XCTAssertEqual((truncatedPayload?["text"] as? String)?.count, 200_000)

        let copyBody = try JSONEncoder().encode(["id": item.id.uuidString])
        let copy = await router.handle(
            HTTPRequest(method: "POST", target: "/api/v1/clip/copy", path: "/api/v1/clip/copy", queryItems: [:], headers: headers, body: copyBody),
            remoteIP: "192.168.1.40"
        )
        XCTAssertEqual(copy.statusCode, 200)
        let copiedID = await provider.copiedID
        XCTAssertEqual(copiedID, item.id)

        let badCopy = await router.handle(
            HTTPRequest(method: "POST", target: "/api/v1/clip/copy", path: "/api/v1/clip/copy", queryItems: [:], headers: headers, body: Data("{}".utf8)),
            remoteIP: "192.168.1.40"
        )
        XCTAssertEqual(badCopy.statusCode, 400)

        await database.close()
    }

    func testClipboardRouteReturnsServiceUnavailableWhenModuleMissing() async throws {
        try await bootstrap()
        await devicesService.generatePairingCode()
        let issued = await devicesService.pair(using: "ABCD-EFGH", name: "Tablet", platform: .android)
        let token = try XCTUnwrap(issued?.token)
        let device = try XCTUnwrap(devicesService.devices.first)
        await devicesService.setCapability(.clipboard, enabled: true, for: device)

        let response = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/clip/items", path: "/api/v1/clip/items", queryItems: [:], headers: ["authorization": "Bearer \(token)"], body: Data()),
            remoteIP: "192.168.1.40"
        )
        XCTAssertEqual(response.statusCode, 503)

        await database.close()
    }
    func testStockRoutesRequireCapabilityAndReturnReadOnlyPayloads() async throws {
        let provider = TestStockProvider()
        try await bootstrap(stockProvider: provider)
        await devicesService.generatePairingCode()
        let issued = await devicesService.pair(using: "ABCD-EFGH", name: "Tablet", platform: .android)
        let token = try XCTUnwrap(issued?.token)
        let device = try XCTUnwrap(devicesService.devices.first)
        let headers = ["authorization": "Bearer \(token)"]

        let forbidden = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/stock", path: "/api/v1/stock", queryItems: [:], headers: headers, body: Data()),
            remoteIP: "192.168.1.41"
        )
        XCTAssertEqual(forbidden.statusCode, 403)

        await devicesService.setCapability(.stock, enabled: true, for: device)

        let response = await router.handle(
            HTTPRequest(
                method: "GET",
                target: "/api/v1/stock?range=6mo",
                path: "/api/v1/stock",
                queryItems: ["range": "6mo"],
                headers: headers,
                body: Data()
            ),
            remoteIP: "192.168.1.41"
        )
        XCTAssertEqual(response.statusCode, 200)

        let payload = try JSONSerialization.jsonObject(with: response.body) as? [String: Any]
        XCTAssertEqual(payload?["watchlistID"] as? String, "US")
        XCTAssertEqual(payload?["watchlistName"] as? String, "US Income")
        XCTAssertEqual(payload?["range"] as? String, "6mo")
        XCTAssertEqual(payload?["truncated"] as? Bool, false)

        let watchlists = try XCTUnwrap(payload?["watchlists"] as? [[String: Any]])
        XCTAssertEqual(watchlists.first?["id"] as? String, "US")
        XCTAssertEqual(watchlists.first?["symbolCount"] as? Int, 2)

        let quotes = try XCTUnwrap(payload?["quotes"] as? [[String: Any]])
        XCTAssertEqual(quotes.map { $0["symbol"] as? String }, ["AAPL", "MSFT"])
        XCTAssertEqual(quotes.first?["price"] as? Double, 189.5)
        XCTAssertEqual(quotes.first?["changePercent"] as? Double, 1.5)
        let sparkline = try XCTUnwrap(quotes.first?["sparkline"] as? [Double])
        XCTAssertEqual(sparkline, [180, 185, 189.5])

        let requestedRange = await provider.lastQuotesRange
        XCTAssertEqual(requestedRange, .sixMonths)

        let chart = await router.handle(
            HTTPRequest(
                method: "GET",
                target: "/api/v1/stock/chart?symbol=AAPL&range=ytd",
                path: "/api/v1/stock/chart",
                queryItems: ["symbol": "AAPL", "range": "ytd"],
                headers: headers,
                body: Data()
            ),
            remoteIP: "192.168.1.41"
        )
        XCTAssertEqual(chart.statusCode, 200)

        let chartPayload = try JSONSerialization.jsonObject(with: chart.body) as? [String: Any]
        XCTAssertEqual(chartPayload?["symbol"] as? String, "AAPL")
        XCTAssertEqual(chartPayload?["range"] as? String, "ytd")
        XCTAssertEqual((chartPayload?["points"] as? [[String: Any]])?.count, 3)
        let requestedSymbol = await provider.lastChartSymbol
        XCTAssertEqual(requestedSymbol, "AAPL")

        let unknown = await router.handle(
            HTTPRequest(
                method: "GET",
                target: "/api/v1/stock/chart?symbol=NOPE",
                path: "/api/v1/stock/chart",
                queryItems: ["symbol": "NOPE"],
                headers: headers,
                body: Data()
            ),
            remoteIP: "192.168.1.41"
        )
        XCTAssertEqual(unknown.statusCode, 404)

        let invalid = await router.handle(
            HTTPRequest(
                method: "GET",
                target: "/api/v1/stock/chart?symbol=",
                path: "/api/v1/stock/chart",
                queryItems: ["symbol": " "],
                headers: headers,
                body: Data()
            ),
            remoteIP: "192.168.1.41"
        )
        XCTAssertEqual(invalid.statusCode, 400)

        let wrongMethod = await router.handle(
            HTTPRequest(method: "POST", target: "/api/v1/stock", path: "/api/v1/stock", queryItems: [:], headers: headers, body: Data()),
            remoteIP: "192.168.1.41"
        )
        XCTAssertEqual(wrongMethod.statusCode, 405)

        await database.close()
    }

    func testStockRouteReturnsServiceUnavailableWhenModuleMissing() async throws {
        try await bootstrap()
        await devicesService.generatePairingCode()
        let issued = await devicesService.pair(using: "ABCD-EFGH", name: "Tablet", platform: .android)
        let token = try XCTUnwrap(issued?.token)
        let device = try XCTUnwrap(devicesService.devices.first)
        await devicesService.setCapability(.stock, enabled: true, for: device)

        let response = await router.handle(
            HTTPRequest(method: "GET", target: "/api/v1/stock", path: "/api/v1/stock", queryItems: [:], headers: ["authorization": "Bearer \(token)"], body: Data()),
            remoteIP: "192.168.1.41"
        )
        XCTAssertEqual(response.statusCode, 503)

        await database.close()
    }
}

private actor TestStockProvider: LANStockProviding {
    private(set) var lastQuotesRange: StockRange?
    private(set) var lastChartSymbol: String?

    private let quotes: [StockLANQuote] = {
        let asOf = Date(timeIntervalSince1970: 1_700_000_000)
        return [
            StockLANQuote(
                symbol: "AAPL",
                name: "Apple Inc.",
                currency: "USD",
                price: 189.5,
                previousClose: 186.7,
                changePercent: 1.5,
                sparkline: [180, 185, 189.5],
                asOf: asOf,
                error: nil
            ),
            StockLANQuote(
                symbol: "MSFT",
                name: "Microsoft Corp.",
                currency: "USD",
                price: 410,
                previousClose: 412,
                changePercent: -0.49,
                sparkline: [420, 415, 410],
                asOf: asOf,
                error: nil
            )
        ]
    }()

    func stockWatchlists() async -> [StockLANWatchlist] {
        [StockLANWatchlist(id: "US", name: "US Income", symbolCount: quotes.count)]
    }

    func stockQuotes(watchlistID: String, range: StockRange, limit: Int) async -> StockLANQuotes? {
        lastQuotesRange = range
        guard watchlistID == "US" else { return nil }
        return StockLANQuotes(
            watchlistID: "US",
            watchlistName: "US Income",
            range: range,
            quotes: Array(quotes.prefix(limit)),
            totalSymbols: quotes.count,
            truncated: limit < quotes.count
        )
    }

    func stockChart(symbol: String, range: StockRange) async -> StockChart? {
        lastChartSymbol = symbol
        guard symbol == "AAPL" else { return nil }

        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let closes = [180.0, 185.0, 189.5]
        let points = closes.enumerated().map { index, close in
            StockPoint(
                date: start.addingTimeInterval(Double(index) * 86_400),
                open: close - 1,
                high: close + 1,
                low: close - 1,
                close: close,
                volume: 1_000
            )
        }
        let quote = StockQuote(
            symbol: "AAPL",
            name: "Apple Inc.",
            currency: "USD",
            price: 189.5,
            previousClose: 186.7,
            sparkline: closes,
            asOf: start
        )
        return StockChart(quote: quote, points: points)
    }
}

private actor TestClipboardProvider: LANClipboardProviding {
    let items: [ClipboardItem]
    private(set) var copiedID: UUID?

    init(items: [ClipboardItem]) {
        self.items = items
    }

    func clipboardItems(limit: Int, search: String) async -> [ClipboardItem] {
        Array(items.prefix(limit))
    }

    func clipboardItem(id: UUID) async -> ClipboardItem? {
        items.first { $0.id == id }
    }

    func copyClipboardItem(id: UUID) async -> Bool {
        guard items.contains(where: { $0.id == id }) else { return false }
        copiedID = id
        return true
    }
}

private final class TestPairingBridge: LANPairingHandling, @unchecked Sendable {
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

private struct TestStatusProvider: LANStatusProviding {
    func currentStatus() async -> LANHostStatusSnapshot {
        LANHostStatusSnapshot(
            version: "0.5.1 (1)",
            schemaVersion: 4,
            hostName: "Test Host",
            modules: [
                .init(id: "devices", title: "Devices", availability: "Available", status: "Ready")
            ]
        )
    }
}

private actor TestHomeProvider: LANHomeProviding {
    private(set) var commandEndpointID: UUID?
    private(set) var commandValue: String?
    private(set) var ranSceneID: UUID?

    func homeSnapshot() async -> LANHomeSnapshot {
        LANHomeSnapshot(
            rooms: [
                LANHomeSnapshot.RoomDTO(id: UUID().uuidString, name: "Living Room")
            ],
            nodes: [
                LANHomeSnapshot.NodeDTO(
                    id: UUID().uuidString,
                    name: "Lamp",
                    clientID: "esp32-lamp",
                    roomID: nil,
                    isOnline: true
                )
            ],
            endpoints: [
                LANHomeSnapshot.EndpointDTO(
                    id: UUID().uuidString,
                    nodeID: UUID().uuidString,
                    key: "light",
                    name: "Light",
                    kind: "toggle",
                    isWritable: true,
                    rawValue: "false",
                    updatedAt: Date(timeIntervalSince1970: 1_000)
                )
            ],
            scenes: [],
            schedules: []
        )
    }

    func sendHomeCommand(endpointID: UUID, value: String) async -> Bool {
        commandEndpointID = endpointID
        commandValue = value
        return true
    }

    func runHomeScene(id: UUID) async -> Bool {
        ranSceneID = id
        return true
    }
}
