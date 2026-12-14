import Foundation
import UniformTypeIdentifiers

struct LANAuditEvent: Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let remoteIP: String
    let method: String
    let path: String
    let statusCode: Int
    let outcome: String
    let deviceName: String?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        remoteIP: String,
        method: String,
        path: String,
        statusCode: Int,
        outcome: String,
        deviceName: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.remoteIP = remoteIP
        self.method = method
        self.path = path
        self.statusCode = statusCode
        self.outcome = outcome
        self.deviceName = deviceName
    }
}

protocol DeviceAuthenticating: Sendable {
    func authenticate(token: String, at date: Date) async -> DeviceAuthenticationResult
    func authenticate(
        token: String,
        requiring capability: DeviceCapability,
        at date: Date
    ) async -> DeviceAuthenticationResult
}

extension DeviceAuthService: DeviceAuthenticating {}

protocol LANPairingHandling: Sendable {
    func pairDevice(
        code: String,
        name: String,
        platform: DevicePlatform
    ) async -> Result<IssuedDeviceCredential, DevicePairingError>
}

protocol LANNotesReading: Sendable {
    func notes(query: NoteQuery) async throws -> [Note]
    func note(id: UUID) async throws -> Note?
    func folders() async throws -> [NoteFolder]
    func state() async throws -> NoteSyncState
}

extension NotesRepository: LANNotesReading {}

protocol LANFilesReading: Sendable {
    func files(query: FileQuery) async throws -> [IndexedFile]
    func stats() async throws -> FileIndexStats
    func state() async throws -> FileIndexState
}

extension FileIndexRepository: LANFilesReading {}

struct LANHostStatusSnapshot: Codable, Equatable, Sendable {
    struct ModuleStatusDTO: Codable, Equatable, Sendable {
        let id: String
        let title: String
        let availability: String
        let status: String
    }

    let version: String
    let schemaVersion: Int32
    let hostName: String
    let modules: [ModuleStatusDTO]
}

protocol LANStatusProviding: Sendable {
    func currentStatus() async -> LANHostStatusSnapshot
}

/// A small, read-mostly view of the Home module for the browser client.
struct LANHomeSnapshot: Codable, Equatable, Sendable {
    struct RoomDTO: Codable, Equatable, Sendable {
        let id: String
        let name: String
    }

    struct NodeDTO: Codable, Equatable, Sendable {
        let id: String
        let name: String
        let clientID: String
        let roomID: String?
        let isOnline: Bool
    }

    struct EndpointDTO: Codable, Equatable, Sendable {
        let id: String
        let nodeID: String
        let key: String
        let name: String
        let kind: String
        let isWritable: Bool
        let rawValue: String?
        let updatedAt: Date?
    }

    struct SceneDTO: Codable, Equatable, Sendable {
        let id: String
        let name: String
        let icon: String
        let actionCount: Int
    }

    struct ScheduleDTO: Codable, Equatable, Sendable {
        let id: String
        let name: String
        let sceneID: String
        let hour: Int
        let minute: Int
        let weekdays: [Int]
        let isEnabled: Bool
    }

    var rooms: [RoomDTO]
    var nodes: [NodeDTO]
    var endpoints: [EndpointDTO]
    var scenes: [SceneDTO]
    var schedules: [ScheduleDTO]

    static let empty = LANHomeSnapshot(
        rooms: [],
        nodes: [],
        endpoints: [],
        scenes: [],
        schedules: []
    )
}

protocol LANHomeProviding: Sendable {
    func homeSnapshot() async -> LANHomeSnapshot
    func sendHomeCommand(endpointID: UUID, value: String) async -> Bool
    func runHomeScene(id: UUID) async -> Bool
}

/// Read-and-copy access to the opt-in clipboard history for paired LAN clients.
///
/// Creating new history entries from the browser is deliberately unsupported:
/// a remote client may inspect and re-copy existing items, but never push
/// arbitrary content into the Mac clipboard without a native confirmation.
protocol LANClipboardProviding: Sendable {
    func clipboardItems(limit: Int, search: String) async -> [ClipboardItem]
    func clipboardItem(id: UUID) async -> ClipboardItem?
    func copyClipboardItem(id: UUID) async -> Bool
}

/// Read-only Stock watchlists, quotes, and charts for paired LAN clients.
///
/// Informational only: the LAN surface can browse the watchlists the Mac
/// already has, but cannot add symbols, create watchlists, or trade.
protocol LANStockProviding: Sendable {
    func stockWatchlists() async -> [StockLANWatchlist]
    func stockQuotes(watchlistID: String, range: StockRange, limit: Int) async -> StockLANQuotes?
    func stockChart(symbol: String, range: StockRange) async -> StockChart?
}

/// Routes incoming HTTP/1.1 requests, enforces bearer authentication and
/// per-capability checks through `DeviceAuthService`, rate-limits pairing,
/// and records bounded audit events without ever storing tokens or codes.
struct LANRouter: Sendable {
    private let authService: any DeviceAuthenticating
    private let pairingHandler: any LANPairingHandling
    private let statusProvider: any LANStatusProviding
    private let notesReader: any LANNotesReading
    private let filesReader: any LANFilesReading
    private let homeProvider: (any LANHomeProviding)?
    private let clipboardProvider: (any LANClipboardProviding)?
    private let stockProvider: (any LANStockProviding)?
    private let shareReader: (any LANShareReading)?
    private let rateLimiter: PairingRateLimiter
    private let certificateFingerprintProvider: @Sendable () async -> String?
    private let logger: Logging
    private let auditHandler: @Sendable (LANAuditEvent) async -> Void
    private let now: @Sendable () -> Date

    init(
        authService: any DeviceAuthenticating,
        pairingHandler: any LANPairingHandling,
        statusProvider: any LANStatusProviding,
        notesReader: any LANNotesReading,
        filesReader: any LANFilesReading,
        homeProvider: (any LANHomeProviding)? = nil,
        clipboardProvider: (any LANClipboardProviding)? = nil,
        stockProvider: (any LANStockProviding)? = nil,
        shareReader: (any LANShareReading)? = nil,
        rateLimiter: PairingRateLimiter = PairingRateLimiter(),
        certificateFingerprintProvider: @escaping @Sendable () async -> String? = { nil },
        logger: Logging,
        auditHandler: @escaping @Sendable (LANAuditEvent) async -> Void = { _ in },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.authService = authService
        self.pairingHandler = pairingHandler
        self.statusProvider = statusProvider
        self.notesReader = notesReader
        self.filesReader = filesReader
        self.homeProvider = homeProvider
        self.clipboardProvider = clipboardProvider
        self.stockProvider = stockProvider
        self.shareReader = shareReader
        self.rateLimiter = rateLimiter
        self.certificateFingerprintProvider = certificateFingerprintProvider
        self.logger = logger
        self.auditHandler = auditHandler
        self.now = now
    }

    func handle(_ request: HTTPRequest, remoteIP: String) async -> HTTPResponse {
        let timestamp = now()

        if request.method == "GET", let shellResponse = LANStaticPWAShell.response(for: request.path) {
            return shellResponse
        }

        if request.path == "/api/v1/devices/pair" {
            guard request.method == "POST" else {
                return .methodNotAllowed(allowed: ["POST"])
            }
            return await handlePairing(request, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path == "/api/v1/devices/logout" {
            guard request.method == "POST" else {
                return .methodNotAllowed(allowed: ["POST"])
            }
            return await handleLogout(request, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path == "/api/v1/status" {
            guard request.method == "GET" else {
                return .methodNotAllowed(allowed: ["GET"])
            }
            return await handleStatus(request, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path == "/api/v1/notes" {
            guard request.method == "GET" else {
                return .methodNotAllowed(allowed: ["GET"])
            }
            return await handleNotesList(request, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path == "/api/v1/notes/folders" {
            guard request.method == "GET" else {
                return .methodNotAllowed(allowed: ["GET"])
            }
            return await handleNoteFolders(request, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path.hasPrefix("/api/v1/notes/") {
            guard request.method == "GET" else {
                return .methodNotAllowed(allowed: ["GET"])
            }
            let rawID = String(request.path.dropFirst("/api/v1/notes/".count))
            return await handleSingleNote(request, rawID: rawID, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path == "/api/v1/files" {
            guard request.method == "GET" else {
                return .methodNotAllowed(allowed: ["GET"])
            }
            return await handleFilesList(request, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path == "/api/v1/home" {
            guard request.method == "GET" else {
                return .methodNotAllowed(allowed: ["GET"])
            }
            return await handleHomeSnapshot(request, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path == "/api/v1/home/command" {
            guard request.method == "POST" else {
                return .methodNotAllowed(allowed: ["POST"])
            }
            return await handleHomeCommand(request, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path == "/api/v1/home/scene" {
            guard request.method == "POST" else {
                return .methodNotAllowed(allowed: ["POST"])
            }
            return await handleHomeScene(request, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path == "/api/v1/clip/items" {
            guard request.method == "GET" else {
                return .methodNotAllowed(allowed: ["GET"])
            }
            return await handleClipboardList(request, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path == "/api/v1/clip/copy" {
            guard request.method == "POST" else {
                return .methodNotAllowed(allowed: ["POST"])
            }
            return await handleClipboardCopy(request, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path.hasPrefix("/api/v1/clip/items/") {
            guard request.method == "GET" else {
                return .methodNotAllowed(allowed: ["GET"])
            }
            let rawID = String(request.path.dropFirst("/api/v1/clip/items/".count))
            return await handleSingleClipboardItem(request, rawID: rawID, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path == "/api/v1/stock" {
            guard request.method == "GET" else {
                return .methodNotAllowed(allowed: ["GET"])
            }
            return await handleStock(request, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path == "/api/v1/stock/chart" {
            guard request.method == "GET" else {
                return .methodNotAllowed(allowed: ["GET"])
            }
            return await handleStockChart(request, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path == "/api/v1/share" {
            switch request.method {
            case "GET":
                return await handleShareList(request, remoteIP: remoteIP, timestamp: timestamp)
            case "DELETE":
                return await handleShareDelete(request, remoteIP: remoteIP, timestamp: timestamp)
            default:
                return .methodNotAllowed(allowed: ["GET", "DELETE"])
            }
        }

        if request.path == "/api/v1/share/download" {
            guard request.method == "GET" else {
                return .methodNotAllowed(allowed: ["GET"])
            }
            return await handleShareDownload(request, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path == "/api/v1/share/upload" {
            guard request.method == "POST" else {
                return .methodNotAllowed(allowed: ["POST"])
            }
            return await handleShareUpload(request, remoteIP: remoteIP, timestamp: timestamp)
        }

        if request.path == "/api/v1/share/rename" {
            guard request.method == "POST" else {
                return .methodNotAllowed(allowed: ["POST"])
            }
            return await handleShareRename(request, remoteIP: remoteIP, timestamp: timestamp)
        }

        return .notFound()
    }

    // MARK: - Pairing

    private struct PairingRequestDTO: Decodable {
        let code: String
        let name: String
        let platform: String
    }

    private struct PairingResponseDTO: Encodable {
        let deviceId: String
        let deviceName: String
        let platform: String
        let capabilities: [String]
        let token: String
        let certificateFingerprint: String?
    }

    private func handlePairing(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        if case .lockedOut(let retryAfter) = await rateLimiter.checkAllowed(ip: remoteIP, at: timestamp) {
            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 429,
                outcome: "rate_limited",
                timestamp: timestamp
            )
            return .tooManyRequests(retryAfterSeconds: retryAfter)
        }

        guard let payload = try? JSONDecoder().decode(PairingRequestDTO.self, from: request.body) else {
            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 400,
                outcome: "bad_request",
                timestamp: timestamp
            )
            return .badRequest("invalid_json")
        }

        guard let platform = DevicePlatform(rawValue: payload.platform) else {
            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 400,
                outcome: "bad_request",
                timestamp: timestamp
            )
            return .badRequest("invalid_platform")
        }

        let trimmedName = payload.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 400,
                outcome: "bad_request",
                timestamp: timestamp
            )
            return .badRequest("invalid_name")
        }

        let result = await pairingHandler.pairDevice(
            code: payload.code,
            name: trimmedName,
            platform: platform
        )

        switch result {
        case .success(let issued):
            await rateLimiter.recordSuccess(ip: remoteIP)
            let fingerprint = await certificateFingerprintProvider()
            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 201,
                outcome: "paired",
                deviceName: issued.deviceName,
                timestamp: timestamp
            )
            return .json(
                201,
                body: PairingResponseDTO(
                    deviceId: issued.deviceID.uuidString,
                    deviceName: issued.deviceName,
                    platform: platform.rawValue,
                    capabilities: [DeviceCapability.status.rawValue],
                    token: issued.token,
                    certificateFingerprint: fingerprint
                ),
                headers: ["Set-Cookie": Self.deviceCookie(token: issued.token)]
            )
        case .failure(let error):
            // Log internally without ever recording the submitted code.
            logger.notice(
                "Rejected LAN pairing attempt.",
                metadata: ["ip": remoteIP, "reason": String(describing: error)]
            )

            let decision = await rateLimiter.recordFailure(ip: remoteIP, at: timestamp)
            if case .lockedOut(let retryAfter) = decision {
                await recordAudit(
                    remoteIP: remoteIP,
                    request: request,
                    statusCode: 429,
                    outcome: "rate_limited",
                    timestamp: timestamp
                )
                return .tooManyRequests(retryAfterSeconds: retryAfter)
            }

            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 401,
                outcome: "pairing_failed",
                timestamp: timestamp
            )
            return .unauthorized(errorCode: "invalid_pairing_request")
        }
    }

    private struct LogoutResponseDTO: Encodable {
        let ok: Bool
    }

    private func handleLogout(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        await recordAudit(
            remoteIP: remoteIP,
            request: request,
            statusCode: 200,
            outcome: "logged_out",
            timestamp: timestamp
        )
        return .json(
            200,
            body: LogoutResponseDTO(ok: true),
            headers: ["Set-Cookie": Self.deviceCookie(token: "", maxAge: 0)]
        )
    }

    private static func deviceCookie(token: String, maxAge: Int = 31_536_000) -> String {
        "nexora_device=\(token); Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=\(maxAge)"
    }

    // MARK: - Authenticated routes

    private struct StatusResponseDTO: Encodable {
        struct DeviceSummaryDTO: Encodable {
            let id: String
            let name: String
            let platform: String
            let capabilities: [String]
        }

        let service: String
        let status: String
        let version: String
        let schemaVersion: Int32
        let hostName: String
        let device: DeviceSummaryDTO
        let modules: [LANHostStatusSnapshot.ModuleStatusDTO]
    }

    private func handleStatus(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        switch await authorize(request, requiring: .status, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            let host = await statusProvider.currentStatus()
            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 200,
                outcome: "ok",
                deviceName: authenticated.device.name,
                timestamp: timestamp
            )

            return .json(
                200,
                body: StatusResponseDTO(
                    service: "nexora",
                    status: "ok",
                    version: host.version,
                    schemaVersion: host.schemaVersion,
                    hostName: host.hostName,
                    device: StatusResponseDTO.DeviceSummaryDTO(
                        id: authenticated.device.id.uuidString,
                        name: authenticated.device.name,
                        platform: authenticated.device.platform.rawValue,
                        capabilities: authenticated.device.orderedCapabilities.map(\.rawValue)
                    ),
                    modules: host.modules
                )
            )
        }
    }

    private struct NoteDTO: Encodable {
        let id: String
        let title: String
        let plainText: String
        let folderId: String?
        let folderName: String?
        let createdAt: Date
        let modifiedAt: Date
        let syncStatus: String
    }

    private struct NotesListDTO: Encodable {
        let items: [NoteDTO]
        let count: Int
        let lastSyncedAt: Date?
    }

    private struct NoteFolderDTO: Encodable {
        let id: String
        let name: String
        let accountName: String?
        let noteCount: Int
    }

    private struct NoteFoldersListDTO: Encodable {
        let items: [NoteFolderDTO]
        let count: Int
    }

    private func handleNotesList(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        switch await authorize(request, requiring: .notesRead, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            let limit = clampedLimit(request.queryItems["limit"], defaultValue: 100, max: 500)
            let folderID = request.queryItems["folderId"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedFolderID = (folderID?.isEmpty == true) ? nil : folderID
            let search = request.queryItems["search"] ?? ""

            do {
                let notes = try await notesReader.notes(
                    query: NoteQuery(folderID: normalizedFolderID, search: search, limit: limit)
                )
                let syncState = try await notesReader.state()

                await recordAudit(
                    remoteIP: remoteIP,
                    request: request,
                    statusCode: 200,
                    outcome: "ok",
                    deviceName: authenticated.device.name,
                    timestamp: timestamp
                )

                return .json(
                    200,
                    body: NotesListDTO(
                        items: notes.map(Self.noteDTO),
                        count: notes.count,
                        lastSyncedAt: syncState.lastSyncedAt
                    )
                )
            } catch {
                logger.error("LAN notes query failed: \(error.localizedDescription)")
                return .internalServerError()
            }
        }
    }

    private func handleNoteFolders(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        switch await authorize(request, requiring: .notesRead, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            do {
                let folders = try await notesReader.folders()
                await recordAudit(
                    remoteIP: remoteIP,
                    request: request,
                    statusCode: 200,
                    outcome: "ok",
                    deviceName: authenticated.device.name,
                    timestamp: timestamp
                )

                let items = folders.map {
                    NoteFolderDTO(
                        id: $0.id,
                        name: $0.name,
                        accountName: $0.accountName,
                        noteCount: $0.noteCount
                    )
                }
                return .json(200, body: NoteFoldersListDTO(items: items, count: items.count))
            } catch {
                logger.error("LAN note folders query failed: \(error.localizedDescription)")
                return .internalServerError()
            }
        }
    }

    private func handleSingleNote(
        _ request: HTTPRequest,
        rawID: String,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        switch await authorize(request, requiring: .notesRead, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            guard let id = UUID(uuidString: rawID) else {
                return .notFound()
            }

            do {
                guard let note = try await notesReader.note(id: id) else {
                    return .notFound()
                }
                await recordAudit(
                    remoteIP: remoteIP,
                    request: request,
                    statusCode: 200,
                    outcome: "ok",
                    deviceName: authenticated.device.name,
                    timestamp: timestamp
                )
                return .json(200, body: Self.noteDTO(note))
            } catch {
                logger.error("LAN single note query failed: \(error.localizedDescription)")
                return .internalServerError()
            }
        }
    }

    private struct FileDTO: Encodable {
        let relativePath: String
        let name: String
        let kind: String
        let mimeType: String?
        let byteSize: Int64
        let modifiedAt: Date
        let isDirectory: Bool
        let availability: String
        let offlinePolicy: String
        let section: String
        let isFavorite: Bool
    }

    private struct FilesListDTO: Encodable {
        let items: [FileDTO]
        let count: Int
        let lastIndexedAt: Date?
    }

    private func handleFilesList(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        switch await authorize(request, requiring: .filesRead, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            let section = request.queryItems["section"].flatMap(FileSection.init(rawValue:))
            let favoritesOnly = Self.parseBool(request.queryItems["favoritesOnly"])
            let search = request.queryItems["search"] ?? ""
            let sort: FileSort = request.queryItems["sort"] == "modified" ? .modifiedDescending : .name
            let limit = clampedLimit(request.queryItems["limit"], defaultValue: 200, max: 500)

            do {
                let files = try await filesReader.files(
                    query: FileQuery(
                        section: section,
                        favoritesOnly: favoritesOnly,
                        search: search,
                        sort: sort,
                        limit: limit
                    )
                )
                let indexState = try await filesReader.state()

                await recordAudit(
                    remoteIP: remoteIP,
                    request: request,
                    statusCode: 200,
                    outcome: "ok",
                    deviceName: authenticated.device.name,
                    timestamp: timestamp
                )

                let items = files.map { file in
                    FileDTO(
                        relativePath: file.relativePath,
                        name: file.name,
                        kind: file.kind.rawValue,
                        mimeType: file.mimeType,
                        byteSize: file.byteSize,
                        modifiedAt: file.modifiedAt,
                        isDirectory: file.isDirectory,
                        availability: file.availability.rawValue,
                        offlinePolicy: file.offlinePolicy.rawValue,
                        section: file.section.rawValue,
                        isFavorite: file.isFavorite
                    )
                }

                return .json(
                    200,
                    body: FilesListDTO(
                        items: items,
                        count: items.count,
                        lastIndexedAt: indexState.lastIndexedAt
                    )
                )
            } catch {
                logger.error("LAN files query failed: \(error.localizedDescription)")
                return .internalServerError()
            }
        }
    }

    // MARK: - Clipboard

    private static let clipboardPreviewLimit = 500
    private static let clipboardDetailLimit = 200_000

    private struct ClipboardItemSummaryDTO: Encodable {
        let id: String
        let kind: String
        let preview: String?
        let filePaths: [String]
        let colorHex: String?
        let hasAttachment: Bool
        let byteSize: Int
        let sourceAppName: String?
        let createdAt: Date
        let isPinned: Bool
    }

    private struct ClipboardListDTO: Encodable {
        let items: [ClipboardItemSummaryDTO]
        let count: Int
    }

    private struct ClipboardItemDetailDTO: Encodable {
        let id: String
        let kind: String
        let text: String?
        let filePaths: [String]
        let colorHex: String?
        let hasAttachment: Bool
        let byteSize: Int
        let sourceAppName: String?
        let createdAt: Date
        let isPinned: Bool
        let textTruncated: Bool
    }

    private struct ClipboardCopyRequestDTO: Decodable {
        let id: String
    }

    private struct ClipboardCopyResponseDTO: Encodable {
        let ok: Bool
    }

    private static func clipboardPreview(for item: ClipboardItem) -> String? {
        guard let text = item.text, !text.isEmpty else { return nil }
        // Collapse whitespace on a bounded prefix only; one record may hold a
        // megabyte of text and a 200-item page must stay cheap.
        let head = text.count > 2_000 ? String(text.prefix(2_000)) : text
        let collapsed = head.replacingOccurrences(
            of: "\\s+",
            with: " ",
            options: .regularExpression
        )
        guard collapsed.count > clipboardPreviewLimit else {
            return text.count > head.count ? collapsed + "…" : collapsed
        }
        return String(collapsed.prefix(clipboardPreviewLimit)) + "…"
    }

    private func handleClipboardList(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        guard let clipboardProvider else {
            return .serviceUnavailable("clipboard_unavailable")
        }

        switch await authorize(request, requiring: .clipboard, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            let limit = clampedLimit(request.queryItems["limit"], defaultValue: 100, max: 200)
            let search = request.queryItems["search"] ?? ""
            let items = await clipboardProvider.clipboardItems(limit: limit, search: search)

            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 200,
                outcome: "ok",
                deviceName: authenticated.device.name,
                timestamp: timestamp
            )

            let summaries = items.map { item in
                ClipboardItemSummaryDTO(
                    id: item.id.uuidString,
                    kind: item.kind.rawValue,
                    preview: Self.clipboardPreview(for: item),
                    filePaths: item.filePaths,
                    colorHex: item.colorHex,
                    hasAttachment: item.attachmentFileName != nil,
                    byteSize: item.byteSize,
                    sourceAppName: item.sourceAppName,
                    createdAt: item.createdAt,
                    isPinned: item.isPinned
                )
            }
            return .json(200, body: ClipboardListDTO(items: summaries, count: summaries.count))
        }
    }

    private func handleSingleClipboardItem(
        _ request: HTTPRequest,
        rawID: String,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        guard let clipboardProvider else {
            return .serviceUnavailable("clipboard_unavailable")
        }

        switch await authorize(request, requiring: .clipboard, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            guard let id = UUID(uuidString: rawID),
                  let item = await clipboardProvider.clipboardItem(id: id) else {
                return .notFound()
            }

            let fullText = item.text ?? ""
            let truncated = fullText.count > Self.clipboardDetailLimit
            let text = truncated
                ? String(fullText.prefix(Self.clipboardDetailLimit))
                : item.text

            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 200,
                outcome: "ok",
                deviceName: authenticated.device.name,
                timestamp: timestamp
            )

            return .json(
                200,
                body: ClipboardItemDetailDTO(
                    id: item.id.uuidString,
                    kind: item.kind.rawValue,
                    text: text,
                    filePaths: item.filePaths,
                    colorHex: item.colorHex,
                    hasAttachment: item.attachmentFileName != nil,
                    byteSize: item.byteSize,
                    sourceAppName: item.sourceAppName,
                    createdAt: item.createdAt,
                    isPinned: item.isPinned,
                    textTruncated: truncated
                )
            )
        }
    }

    private func handleClipboardCopy(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        guard let clipboardProvider else {
            return .serviceUnavailable("clipboard_unavailable")
        }

        switch await authorize(request, requiring: .clipboard, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            guard let payload = try? JSONDecoder().decode(
                ClipboardCopyRequestDTO.self,
                from: request.body
            ),
                let id = UUID(uuidString: payload.id) else {
                return .badRequest("invalid_request")
            }

            let copied = await clipboardProvider.copyClipboardItem(id: id)
            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: copied ? 200 : 404,
                outcome: copied ? "copied" : "not_found",
                deviceName: authenticated.device.name,
                timestamp: timestamp
            )

            guard copied else { return .notFound() }
            return .json(200, body: ClipboardCopyResponseDTO(ok: true))
        }
    }

    // MARK: - Stock

    private struct StockWatchlistDTO: Encodable {
        let id: String
        let name: String
        let symbolCount: Int
    }

    private struct StockQuoteDTO: Encodable {
        let symbol: String
        let name: String?
        let currency: String?
        let price: Double?
        let previousClose: Double?
        let changePercent: Double?
        let sparkline: [Double]
        let asOf: Date?
        let error: String?
    }

    private struct StockResponseDTO: Encodable {
        let watchlists: [StockWatchlistDTO]
        let watchlistID: String?
        let watchlistName: String?
        let range: String
        let quotes: [StockQuoteDTO]
        let totalSymbols: Int
        let truncated: Bool
    }

    private struct StockPointDTO: Encodable {
        let date: Date
        let close: Double
        let volume: Double?
    }

    private struct StockChartDTO: Encodable {
        let symbol: String
        let name: String
        let currency: String
        let price: Double
        let previousClose: Double
        let changePercent: Double
        let range: String
        let points: [StockPointDTO]
    }

    private static func stockRange(from value: String?) -> StockRange {
        guard let value, let range = StockRange(rawValue: value) else { return .month }
        return range
    }

    private func handleStock(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        guard let stockProvider else {
            return .serviceUnavailable("stock_unavailable")
        }

        switch await authorize(request, requiring: .stock, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            let watchlists = await stockProvider.stockWatchlists()
            let requestedID = request.queryItems["watchlist"]?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let selectedID = watchlists.first(where: { $0.id == requestedID })?.id
                ?? watchlists.first?.id
            let range = Self.stockRange(from: request.queryItems["range"])
            let limit = clampedLimit(
                request.queryItems["limit"],
                defaultValue: StockService.maximumLANQuotes,
                max: StockService.maximumLANQuotes
            )

            var page: StockLANQuotes?
            if let selectedID {
                page = await stockProvider.stockQuotes(
                    watchlistID: selectedID,
                    range: range,
                    limit: limit
                )
            }

            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 200,
                outcome: "ok",
                deviceName: authenticated.device.name,
                timestamp: timestamp
            )

            return .json(
                200,
                body: StockResponseDTO(
                    watchlists: watchlists.map {
                        StockWatchlistDTO(id: $0.id, name: $0.name, symbolCount: $0.symbolCount)
                    },
                    watchlistID: page?.watchlistID,
                    watchlistName: page?.watchlistName,
                    range: range.rawValue,
                    quotes: (page?.quotes ?? []).map { quote in
                        StockQuoteDTO(
                            symbol: quote.symbol,
                            name: quote.name,
                            currency: quote.currency,
                            price: quote.price,
                            previousClose: quote.previousClose,
                            changePercent: quote.changePercent,
                            sparkline: quote.sparkline,
                            asOf: quote.asOf,
                            error: quote.error
                        )
                    },
                    totalSymbols: page?.totalSymbols ?? 0,
                    truncated: page?.truncated ?? false
                )
            )
        }
    }

    private func handleStockChart(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        guard let stockProvider else {
            return .serviceUnavailable("stock_unavailable")
        }

        switch await authorize(request, requiring: .stock, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            let symbol = request.queryItems["symbol"]?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard StockSymbol.isValid(symbol) else {
                return .badRequest("invalid_symbol")
            }

            let range = Self.stockRange(from: request.queryItems["range"])
            guard let chart = await stockProvider.stockChart(symbol: symbol, range: range) else {
                return .notFound()
            }

            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 200,
                outcome: "ok",
                deviceName: authenticated.device.name,
                timestamp: timestamp
            )

            return .json(
                200,
                body: StockChartDTO(
                    symbol: chart.quote.symbol,
                    name: chart.quote.name,
                    currency: chart.quote.currency,
                    price: chart.quote.price,
                    previousClose: chart.quote.previousClose,
                    changePercent: chart.quote.changePercent,
                    range: range.rawValue,
                    points: chart.points.map {
                        StockPointDTO(date: $0.date, close: $0.close, volume: $0.volume)
                    }
                )
            )
        }
    }

    // MARK: - Home

    private struct HomeCommandDTO: Decodable {
        let endpointId: String
        let value: String
    }

    private struct HomeSceneDTO: Decodable {
        let sceneId: String
    }

    private struct HomeOKDTO: Encodable {
        let ok: Bool
    }

    private func handleHomeSnapshot(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        guard let homeProvider else {
            return .notFound()
        }

        switch await authorize(request, requiring: .homeRead, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            let snapshot = await homeProvider.homeSnapshot()

            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 200,
                outcome: "ok",
                deviceName: authenticated.device.name,
                timestamp: timestamp
            )

            return .json(200, body: snapshot)
        }
    }

    private func handleHomeCommand(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        guard let homeProvider else {
            return .notFound()
        }

        switch await authorize(request, requiring: .homeControl, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            guard let payload = try? JSONDecoder().decode(HomeCommandDTO.self, from: request.body),
                  let endpointID = UUID(uuidString: payload.endpointId) else {
                return .badRequest()
            }

            let accepted = await homeProvider.sendHomeCommand(
                endpointID: endpointID,
                value: payload.value
            )

            guard accepted else {
                return .badRequest("invalid_command")
            }

            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 200,
                outcome: "ok",
                deviceName: authenticated.device.name,
                timestamp: timestamp
            )

            return .json(200, body: HomeOKDTO(ok: true))
        }
    }

    private func handleHomeScene(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        guard let homeProvider else {
            return .notFound()
        }

        switch await authorize(request, requiring: .homeControl, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            guard let payload = try? JSONDecoder().decode(HomeSceneDTO.self, from: request.body),
                  let sceneID = UUID(uuidString: payload.sceneId) else {
                return .badRequest()
            }

            let accepted = await homeProvider.runHomeScene(id: sceneID)

            guard accepted else {
                return .badRequest("invalid_scene")
            }

            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 200,
                outcome: "ok",
                deviceName: authenticated.device.name,
                timestamp: timestamp
            )

            return .json(200, body: HomeOKDTO(ok: true))
        }
    }

    // MARK: - Share (read-only)

    private struct ShareEntryDTO: Encodable {
        let relativePath: String
        let name: String
        let isDirectory: Bool
        let byteSize: Int64
        let modifiedAt: Date
    }

    private struct ShareListDTO: Encodable {
        let path: String
        let items: [ShareEntryDTO]
        let count: Int
    }

    private struct ShareErrorDTO: Encodable {
        let error: String
    }

    private func handleShareList(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        guard let shareReader else {
            return .notFound()
        }

        switch await authorize(request, requiring: .filesRead, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            let relativePath = request.queryItems["path"] ?? ""

            do {
                let entries = try await shareReader.list(relativePath: relativePath)
                await recordAudit(
                    remoteIP: remoteIP,
                    request: request,
                    statusCode: 200,
                    outcome: "ok",
                    deviceName: authenticated.device.name,
                    timestamp: timestamp
                )

                let items = entries.map {
                    ShareEntryDTO(
                        relativePath: $0.relativePath,
                        name: $0.name,
                        isDirectory: $0.isDirectory,
                        byteSize: $0.byteSize,
                        modifiedAt: $0.modifiedAt
                    )
                }
                return .json(200, body: ShareListDTO(path: relativePath, items: items, count: items.count))
            } catch {
                return await shareErrorResponse(error, request: request, remoteIP: remoteIP, timestamp: timestamp)
            }
        }
    }

    private func handleShareDownload(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        guard let shareReader else {
            return .notFound()
        }

        switch await authorize(request, requiring: .filesRead, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            let relativePath = request.queryItems["path"] ?? ""

            do {
                let access = try await shareReader.openFile(relativePath: relativePath)
                let mimeType = UTType(filenameExtension: access.url.pathExtension)?.preferredMIMEType
                    ?? "application/octet-stream"
                let inline = Self.parseBool(request.queryItems["inline"])
                    && Self.isInlineSafeMedia(mimeType)
                let range = HTTPByteRange.parse(request.headers["range"], total: access.size)

                let response: HTTPResponse
                switch range {
                case .unsatisfiable:
                    access.cleanup()
                    response = HTTPResponse(
                        statusCode: 416,
                        headers: [
                            "Content-Range": "bytes */\(access.size)",
                            "Accept-Ranges": "bytes",
                            "Cache-Control": "no-store"
                        ]
                    )
                case .full:
                    response = .streamingFile(
                        url: access.url,
                        size: access.size,
                        filename: access.url.lastPathComponent,
                        mimeType: mimeType,
                        inline: inline,
                        cleanup: access.cleanup
                    )
                case .partial(let start, let end):
                    response = .streamingFile(
                        url: access.url,
                        size: access.size,
                        filename: access.url.lastPathComponent,
                        mimeType: mimeType,
                        offset: start,
                        byteCount: end - start + 1,
                        statusCode: 206,
                        inline: inline,
                        headers: ["Content-Range": "bytes \(start)-\(end)/\(access.size)"],
                        cleanup: access.cleanup
                    )
                }

                await recordAudit(
                    remoteIP: remoteIP,
                    request: request,
                    statusCode: response.statusCode,
                    outcome: "ok",
                    deviceName: authenticated.device.name,
                    timestamp: timestamp
                )
                return response
            } catch {
                return await shareErrorResponse(error, request: request, remoteIP: remoteIP, timestamp: timestamp)
            }
        }
    }

    private func handleShareUpload(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        guard let shareReader else {
            return .notFound()
        }

        switch await authorize(request, requiring: .filesWrite, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            guard request.bodyFileURL != nil || !request.body.isEmpty else {
                return .badRequest("empty_body")
            }

            let relativePath = request.queryItems["path"] ?? ""
            let overwrite = Self.parseBool(request.queryItems["overwrite"])

            do {
                let entry: ShareEntry
                if let fileURL = request.bodyFileURL {
                    entry = try await shareReader.upload(
                        relativePath: relativePath,
                        fileURL: fileURL,
                        overwrite: overwrite
                    )
                } else {
                    entry = try await shareReader.upload(
                        relativePath: relativePath,
                        data: request.body,
                        overwrite: overwrite
                    )
                }
                await recordAudit(
                    remoteIP: remoteIP,
                    request: request,
                    statusCode: 201,
                    outcome: "uploaded",
                    deviceName: authenticated.device.name,
                    timestamp: timestamp
                )
                return .json(
                    201,
                    body: ShareEntryDTO(
                        relativePath: entry.relativePath,
                        name: entry.name,
                        isDirectory: entry.isDirectory,
                        byteSize: entry.byteSize,
                        modifiedAt: entry.modifiedAt
                    )
                )
            } catch {
                return await shareErrorResponse(error, request: request, remoteIP: remoteIP, timestamp: timestamp)
            }
        }
    }

    private func handleShareRename(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        guard let shareReader else {
            return .notFound()
        }

        switch await authorize(request, requiring: .filesManage, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            let source = request.queryItems["path"] ?? ""
            let destination = request.queryItems["to"] ?? ""

            guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .badRequest("invalid_path")
            }

            do {
                let entry = try await shareReader.rename(from: source, to: destination)
                await recordAudit(
                    remoteIP: remoteIP,
                    request: request,
                    statusCode: 200,
                    outcome: "renamed",
                    deviceName: authenticated.device.name,
                    timestamp: timestamp
                )
                return .json(
                    200,
                    body: ShareEntryDTO(
                        relativePath: entry.relativePath,
                        name: entry.name,
                        isDirectory: entry.isDirectory,
                        byteSize: entry.byteSize,
                        modifiedAt: entry.modifiedAt
                    )
                )
            } catch {
                return await shareErrorResponse(error, request: request, remoteIP: remoteIP, timestamp: timestamp)
            }
        }
    }

    private func handleShareDelete(
        _ request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        guard let shareReader else {
            return .notFound()
        }

        switch await authorize(request, requiring: .filesManage, remoteIP: remoteIP, timestamp: timestamp) {
        case .failure(let errorResponse):
            return errorResponse
        case .success(let authenticated):
            let path = request.queryItems["path"] ?? ""
            guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .badRequest("invalid_path")
            }

            do {
                try await shareReader.delete(
                    relativePath: path,
                    recursive: Self.parseBool(request.queryItems["recursive"])
                )
                await recordAudit(
                    remoteIP: remoteIP,
                    request: request,
                    statusCode: 204,
                    outcome: "deleted",
                    deviceName: authenticated.device.name,
                    timestamp: timestamp
                )
                return HTTPResponse(statusCode: 204, headers: ["Cache-Control": "no-store"])
            } catch {
                return await shareErrorResponse(error, request: request, remoteIP: remoteIP, timestamp: timestamp)
            }
        }
    }

    private func shareErrorResponse(
        _ error: Error,
        request: HTTPRequest,
        remoteIP: String,
        timestamp: Date
    ) async -> HTTPResponse {
        let statusCode: Int
        let code: String

        switch error {
        case ShareServiceError.noRoot:
            statusCode = 503
            code = "share_unavailable"
        case ShareServiceError.sharingDisabled:
            statusCode = 503
            code = "sharing_disabled"
        case ShareServiceError.invalidPath:
            statusCode = 400
            code = "invalid_path"
        case ShareServiceError.notFound:
            statusCode = 404
            code = "not_found"
        case ShareServiceError.notAFile:
            statusCode = 400
            code = "not_a_file"
        case ShareServiceError.notADirectory:
            statusCode = 400
            code = "not_a_directory"
        case ShareServiceError.directoryNotEmpty:
            statusCode = 409
            code = "directory_not_empty"
        case ShareServiceError.alreadyExists:
            statusCode = 409
            code = "already_exists"
        case ShareServiceError.permissionDenied:
            statusCode = 403
            code = "permission_denied"
        case ShareServiceError.tooLarge:
            statusCode = 413
            code = "file_too_large"
        default:
            logger.error("LAN share request failed: \(error.localizedDescription)")
            statusCode = 500
            code = "internal_server_error"
        }

        await recordAudit(
            remoteIP: remoteIP,
            request: request,
            statusCode: statusCode,
            outcome: code,
            timestamp: timestamp
        )

        if statusCode == 500 {
            return .internalServerError()
        }
        return .json(statusCode, body: ShareErrorDTO(error: code))
    }

    // MARK: - Auth helper

    private enum AuthorizationOutcome {
        case success(AuthenticatedDevice)
        case failure(HTTPResponse)
    }

    private func authorize(
        _ request: HTTPRequest,
        requiring capability: DeviceCapability,
        remoteIP: String,
        timestamp: Date
    ) async -> AuthorizationOutcome {
        guard let token = request.authorizationToken else {
            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 401,
                outcome: "unauthorized",
                timestamp: timestamp
            )
            return .failure(.unauthorized())
        }

        let result = await authService.authenticate(token: token, requiring: capability, at: timestamp)

        switch result {
        case .authorized(let authenticated):
            return .success(authenticated)
        case .insufficientPermission:
            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 403,
                outcome: "forbidden",
                timestamp: timestamp
            )
            return .failure(.forbidden())
        case .invalidCredential, .revoked, .unavailable:
            // All authentication failures map to the exact same generic 401.
            await recordAudit(
                remoteIP: remoteIP,
                request: request,
                statusCode: 401,
                outcome: "unauthorized",
                timestamp: timestamp
            )
            return .failure(.unauthorized())
        }
    }

    private func recordAudit(
        remoteIP: String,
        request: HTTPRequest,
        statusCode: Int,
        outcome: String,
        deviceName: String? = nil,
        timestamp: Date
    ) async {
        let event = LANAuditEvent(
            timestamp: timestamp,
            remoteIP: remoteIP,
            method: request.method,
            path: request.path,
            statusCode: statusCode,
            outcome: outcome,
            deviceName: deviceName
        )
        await auditHandler(event)
    }

    private func clampedLimit(_ raw: String?, defaultValue: Int, max maxValue: Int) -> Int {
        guard let raw, let parsed = Int(raw) else {
            return defaultValue
        }
        return min(max(1, parsed), maxValue)
    }

    private static func parseBool(_ raw: String?) -> Bool {
        guard let raw = raw?.lowercased() else { return false }
        return raw == "true" || raw == "1" || raw == "yes"
    }

    /// Inline display is limited to passive media. HTML, SVG, and unknown
    /// types stay `attachment` so user uploads cannot run script on the LAN
    /// origin and borrow the paired device's cookie.
    private static func isInlineSafeMedia(_ mimeType: String) -> Bool {
        let lower = mimeType.lowercased()
        if lower.hasPrefix("video/") || lower.hasPrefix("audio/") {
            return true
        }

        switch lower {
        case "image/jpeg", "image/png", "image/gif", "image/webp", "image/avif",
             "image/bmp", "image/tiff", "image/heic", "image/heif":
            return true
        default:
            return false
        }
    }

    private static func noteDTO(_ note: Note) -> NoteDTO {
        NoteDTO(
            id: note.id.uuidString,
            title: note.title,
            plainText: note.plainText,
            folderId: note.folderID,
            folderName: note.folderName,
            createdAt: note.createdAt,
            modifiedAt: note.modifiedAt,
            syncStatus: note.syncStatus.rawValue
        )
    }
}
