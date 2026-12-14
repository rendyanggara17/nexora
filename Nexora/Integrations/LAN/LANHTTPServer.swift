import Foundation
import Network
import Security

enum LANServerError: LocalizedError {
    case invalidPort(Int)
    case missingDevicesModule
    case listenerFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidPort(let port):
            return "Port \(port) is not valid."
        case .missingDevicesModule:
            return "The Devices module must be initialized before starting the LAN server."
        case .listenerFailed(let detail):
            return "LAN server could not start: \(detail)"
        }
    }
}

struct LANServerConfiguration: Sendable {
    let port: UInt16
    let bindScope: LANBindScope
    let bonjourServiceName: String?
    let tlsIdentity: SecIdentity?
}

/// Swift-only HTTP/1.1 + TLS server built directly on `Network.framework`.
///
/// Enforces LAN-only / loopback-only peer IP policies before parsing any HTTP
/// bytes, and delegates all routing, authentication, and rate limiting to
/// `LANRouter`.
final class LANHTTPServer: @unchecked Sendable {
    static let bonjourServiceType = "_nexora._tcp"
    static let requestReadTimeoutSeconds: UInt64 = 15

    private let router: LANRouter
    private let logger: Logging
    private let queue = DispatchQueue(label: "com.nexora.app.lan.server", qos: .userInitiated)
    private let lock = NSLock()

    private var listener: NWListener?
    private var bindScope: LANBindScope = .lan
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private var activeFileCleanups: [ObjectIdentifier: @Sendable () -> Void] = [:]
    private var activeUploadTemps: [ObjectIdentifier: URL] = [:]

    init(router: LANRouter, logger: Logging) {
        self.router = router
        self.logger = logger
    }

    func start(configuration: LANServerConfiguration) async throws -> UInt16 {
        stop()

        let parameters = makeParameters(
            tlsIdentity: configuration.tlsIdentity,
            bindScope: configuration.bindScope,
            port: configuration.port
        )

        let nwPort: NWEndpoint.Port
        if configuration.port == 0 {
            nwPort = .any
        } else if let explicit = NWEndpoint.Port(rawValue: configuration.port) {
            nwPort = explicit
        } else {
            throw LANServerError.invalidPort(Int(configuration.port))
        }

        let listener: NWListener
        if configuration.bindScope == .loopbackOnly, configuration.port > 0 {
            // Setting requiredLocalEndpoint binds exclusively to 127.0.0.1.
            listener = try NWListener(using: parameters)
        } else {
            listener = try NWListener(using: parameters, on: nwPort)
        }

        if configuration.bindScope == .lan, let bonjourName = configuration.bonjourServiceName {
            listener.service = NWListener.Service(
                name: bonjourName,
                type: Self.bonjourServiceType
            )
        }

        lock.withLock {
            self.listener = listener
            self.bindScope = configuration.bindScope
        }

        return try await withCheckedThrowingContinuation { continuation in
            let resumeGate = ResumeGate()

            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    let boundPort = listener.port?.rawValue ?? configuration.port
                    resumeGate.resumeOnce {
                        continuation.resume(returning: boundPort)
                    }
                case .failed(let error):
                    let message = error.localizedDescription
                    self?.logger.error("LAN listener failed: \(message)")
                    listener.cancel()
                    resumeGate.resumeOnce {
                        continuation.resume(throwing: LANServerError.listenerFailed(message))
                    }
                case .cancelled:
                    resumeGate.resumeOnce {
                        continuation.resume(throwing: LANServerError.listenerFailed("Listener was cancelled."))
                    }
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }

            listener.start(queue: queue)
        }
    }

    func stop() {
        let (existingListener, connections, cleanups, temps) = lock.withLock {
            () -> (NWListener?, [NWConnection], [@Sendable () -> Void], [URL]) in
            let currentListener = listener
            listener = nil
            let currentConnections = Array(activeConnections.values)
            let currentCleanups = Array(activeFileCleanups.values)
            let currentTemps = Array(activeUploadTemps.values)
            activeConnections.removeAll()
            activeFileCleanups.removeAll()
            activeUploadTemps.removeAll()
            return (currentListener, currentConnections, currentCleanups, currentTemps)
        }

        existingListener?.stateUpdateHandler = nil
        existingListener?.newConnectionHandler = nil
        existingListener?.cancel()

        for cleanup in cleanups {
            cleanup()
        }
        for temp in temps {
            try? FileManager.default.removeItem(at: temp)
        }
        for connection in connections {
            connection.cancel()
        }
    }

    // MARK: - Private helpers

    private func makeParameters(
        tlsIdentity: SecIdentity?,
        bindScope: LANBindScope,
        port: UInt16
    ) -> NWParameters {
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true

        let parameters: NWParameters
        if let tlsIdentity {
            let tlsOptions = NWProtocolTLS.Options()
            if let secIdentity = sec_identity_create(tlsIdentity) {
                sec_protocol_options_set_local_identity(tlsOptions.securityProtocolOptions, secIdentity)
            }
            sec_protocol_options_set_min_tls_protocol_version(tlsOptions.securityProtocolOptions, .TLSv12)
            parameters = NWParameters(tls: tlsOptions, tcp: tcpOptions)
        } else {
            parameters = NWParameters(tls: nil, tcp: tcpOptions)
        }

        parameters.includePeerToPeer = false
        parameters.prohibitedInterfaceTypes = [.cellular]
        parameters.allowLocalEndpointReuse = true

        if bindScope == .loopbackOnly, port > 0, let nwPort = NWEndpoint.Port(rawValue: port) {
            parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
        }

        return parameters
    }

    private func accept(_ connection: NWConnection) {
        let scope = lock.withLock { bindScope }
        let remoteIP = LANAddressUtilities.normalizedIPString(from: connection.endpoint)

        guard LANAddressUtilities.isAllowedRemoteEndpoint(connection.endpoint, scope: scope) else {
            logger.warning(
                "Rejected connection outside allowed LAN scope.",
                metadata: ["ip": remoteIP, "scope": scope.rawValue]
            )
            connection.cancel()
            return
        }

        let identifier = ObjectIdentifier(connection)
        lock.withLock {
            activeConnections[identifier] = connection
        }

        // Restarted on every received chunk: a slow but active transfer is
        // allowed to run for as long as it keeps making progress, while a
        // stalled connection is still dropped after the idle window.
        let timeout = RequestTimeout(seconds: Self.requestReadTimeoutSeconds) { [weak self, weak connection] in
            guard let self, let connection else { return }
            self.close(connection, id: identifier)
        }

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.readRequest(
                    on: connection,
                    id: identifier,
                    remoteIP: remoteIP,
                    buffer: Data(),
                    timeout: timeout
                )
            case .failed, .cancelled:
                timeout.cancel()
                self?.close(connection, id: identifier)
            default:
                break
            }
        }

        connection.start(queue: queue)
    }

    private func readRequest(
        on connection: NWConnection,
        id: ObjectIdentifier,
        remoteIP: String,
        buffer: Data,
        timeout: RequestTimeout
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }

            if error != nil {
                timeout.cancel()
                self.close(connection, id: id)
                return
            }

            var accumulated = buffer
            if let data, !data.isEmpty {
                accumulated.append(data)
            }

            timeout.restart()

            // Share uploads are detected as soon as their headers arrive so the
            // body can go straight to a temporary file instead of RAM.
            switch HTTPRequestParser.parseHead(accumulated) {
            case .complete(let head, let bodyStart):
                if head.method == "POST", head.path == "/api/v1/share/upload" {
                    self.receiveUpload(
                        head: head,
                        accumulated: accumulated,
                        bodyStart: bodyStart,
                        on: connection,
                        id: id,
                        remoteIP: remoteIP,
                        timeout: timeout
                    )
                    return
                }
            case .error(let parseError):
                timeout.cancel()
                self.sendAndClose(parseError.response, on: connection, id: id)
                return
            case .incomplete:
                if accumulated.count > HTTPRequestParser.maxHeaderBytes {
                    timeout.cancel()
                    self.sendAndClose(HTTPResponse.payloadTooLarge(), on: connection, id: id)
                    return
                }
            }

            switch HTTPRequestParser.parse(accumulated) {
            case .complete(let request):
                timeout.cancel()
                Task { [weak self] in
                    guard let self else { return }
                    let response = await self.router.handle(request, remoteIP: remoteIP)
                    self.sendAndClose(response, on: connection, id: id)
                }
            case .error(let parseError):
                timeout.cancel()
                self.sendAndClose(parseError.response, on: connection, id: id)
            case .incomplete:
                if isComplete {
                    timeout.cancel()
                    if accumulated.isEmpty {
                        self.close(connection, id: id)
                    } else {
                        self.sendAndClose(HTTPResponse.badRequest(), on: connection, id: id)
                    }
                } else {
                    self.readRequest(
                        on: connection,
                        id: id,
                        remoteIP: remoteIP,
                        buffer: accumulated,
                        timeout: timeout
                    )
                }
            }
        }
    }

    // MARK: - Streaming upload

    private final class UploadState {
        let handle: FileHandle
        let tempURL: URL
        var remaining: Int64

        init(handle: FileHandle, tempURL: URL, remaining: Int64) {
            self.handle = handle
            self.tempURL = tempURL
            self.remaining = remaining
        }
    }

    private func receiveUpload(
        head: HTTPRequestHead,
        accumulated: Data,
        bodyStart: Int,
        on connection: NWConnection,
        id: ObjectIdentifier,
        remoteIP: String,
        timeout: RequestTimeout
    ) {
        if head.contentLength == 0 {
            timeout.cancel()
            let request = HTTPRequest(
                method: head.method,
                target: head.target,
                path: head.path,
                queryItems: head.queryItems,
                headers: head.headers,
                body: Data()
            )
            Task { [weak self] in
                guard let self else { return }
                let response = await self.router.handle(request, remoteIP: remoteIP)
                self.sendAndClose(response, on: connection, id: id)
            }
            return
        }

        guard head.contentLength <= HTTPRequestParser.maxStreamingBodyBytes else {
            timeout.cancel()
            self.sendAndClose(HTTPResponse.payloadTooLarge(), on: connection, id: id)
            return
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("nexora-upload-\(UUID().uuidString).tmp", isDirectory: false)

        guard FileManager.default.createFile(atPath: tempURL.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: tempURL) else {
            timeout.cancel()
            self.sendAndClose(HTTPResponse.internalServerError(), on: connection, id: id)
            return
        }

        lock.withLock {
            activeUploadTemps[id] = tempURL
        }

        let state = UploadState(handle: handle, tempURL: tempURL, remaining: Int64(head.contentLength))
        let initialEnd = min(accumulated.count, bodyStart + head.contentLength)

        if initialEnd > bodyStart {
            let initial = accumulated.subdata(in: bodyStart..<initialEnd)
            guard writeUploadData(initial, state: state) else {
                abortUpload(
                    state: state,
                    response: .internalServerError(),
                    on: connection,
                    id: id
                )
                return
            }
        }

        if state.remaining == 0 {
            finishUpload(
                head: head,
                state: state,
                on: connection,
                id: id,
                remoteIP: remoteIP,
                timeout: timeout
            )
            return
        }

        receiveMoreUpload(
            head: head,
            state: state,
            on: connection,
            id: id,
            remoteIP: remoteIP,
            timeout: timeout
        )
    }

    private func receiveMoreUpload(
        head: HTTPRequestHead,
        state: UploadState,
        on connection: NWConnection,
        id: ObjectIdentifier,
        remoteIP: String,
        timeout: RequestTimeout
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }

            if error != nil {
                self.abortUpload(
                    state: state,
                    response: .internalServerError(),
                    on: connection,
                    id: id
                )
                return
            }

            timeout.restart()

            if let data, !data.isEmpty {
                guard self.writeUploadData(data, state: state) else {
                    self.abortUpload(
                        state: state,
                        response: .internalServerError(),
                        on: connection,
                        id: id
                    )
                    return
                }
            }

            if state.remaining == 0 {
                self.finishUpload(
                    head: head,
                    state: state,
                    on: connection,
                    id: id,
                    remoteIP: remoteIP,
                    timeout: timeout
                )
            } else if isComplete {
                self.abortUpload(
                    state: state,
                    response: .badRequest(),
                    on: connection,
                    id: id
                )
            } else {
                self.receiveMoreUpload(
                    head: head,
                    state: state,
                    on: connection,
                    id: id,
                    remoteIP: remoteIP,
                    timeout: timeout
                )
            }
        }
    }

    private func writeUploadData(_ data: Data, state: UploadState) -> Bool {
        let allowed = Int(min(Int64(data.count), state.remaining))
        guard allowed > 0 else { return true }

        do {
            try state.handle.write(contentsOf: Data(data.prefix(allowed)))
        } catch {
            logger.error("LAN upload write failed.", metadata: ["error": error.localizedDescription])
            return false
        }

        state.remaining -= Int64(allowed)
        return true
    }

    private func finishUpload(
        head: HTTPRequestHead,
        state: UploadState,
        on connection: NWConnection,
        id: ObjectIdentifier,
        remoteIP: String,
        timeout: RequestTimeout
    ) {
        timeout.cancel()
        try? state.handle.close()

        let request = HTTPRequest(
            method: head.method,
            target: head.target,
            path: head.path,
            queryItems: head.queryItems,
            headers: head.headers,
            body: Data(),
            bodyFileURL: state.tempURL
        )

        Task { [weak self] in
            guard let self else { return }
            let response = await self.router.handle(request, remoteIP: remoteIP)
            self.discardUploadTemp(id: id, url: state.tempURL)
            self.sendAndClose(response, on: connection, id: id)
        }
    }

    private func abortUpload(
        state: UploadState,
        response: HTTPResponse,
        on connection: NWConnection,
        id: ObjectIdentifier
    ) {
        try? state.handle.close()
        discardUploadTemp(id: id, url: state.tempURL)
        sendAndClose(response, on: connection, id: id)
    }

    private func discardUploadTemp(id: ObjectIdentifier, url: URL) {
        lock.withLock {
            if activeUploadTemps[id] == url {
                activeUploadTemps.removeValue(forKey: id)
            }
        }
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: - Response writing

    private func sendAndClose(_ response: HTTPResponse, on connection: NWConnection, id: ObjectIdentifier) {
        if let fileBody = response.fileBody {
            sendStreamingFile(response, fileBody: fileBody, on: connection, id: id)
            return
        }

        let payload = response.serialized()
        connection.send(
            content: payload,
            completion: .contentProcessed { [weak self] _ in
                self?.close(connection, id: id)
            }
        )
    }

    private func sendStreamingFile(
        _ response: HTTPResponse,
        fileBody: HTTPFileBody,
        on connection: NWConnection,
        id: ObjectIdentifier
    ) {
        lock.withLock {
            activeFileCleanups[id] = fileBody.cleanup
        }

        let head = response.serializedHead(contentLength: Int(fileBody.byteCount))
        connection.send(content: head, completion: .contentProcessed { [weak self] error in
            guard let self else { return }

            if error != nil {
                self.close(connection, id: id)
                return
            }

            guard let handle = try? FileHandle(forReadingFrom: fileBody.url) else {
                self.close(connection, id: id)
                return
            }

            if fileBody.offset > 0 {
                do {
                    try handle.seek(toOffset: UInt64(fileBody.offset))
                } catch {
                    try? handle.close()
                    self.close(connection, id: id)
                    return
                }
            }

            self.streamFileChunk(
                handle: handle,
                remaining: fileBody.byteCount,
                on: connection,
                id: id
            )
        })
    }

    private func streamFileChunk(
        handle: FileHandle,
        remaining: Int64,
        on connection: NWConnection,
        id: ObjectIdentifier
    ) {
        if remaining <= 0 {
            try? handle.close()
            close(connection, id: id)
            return
        }

        let readSize = Int(min(remaining, 256 * 1024))
        let chunk: Data?
        do {
            chunk = try handle.read(upToCount: readSize)
        } catch {
            logger.error("LAN download read failed.", metadata: ["error": error.localizedDescription])
            chunk = nil
        }

        guard let chunk, !chunk.isEmpty else {
            try? handle.close()
            close(connection, id: id)
            return
        }

        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard let self else { return }

            if error != nil {
                try? handle.close()
                self.close(connection, id: id)
                return
            }

            self.streamFileChunk(
                handle: handle,
                remaining: remaining - Int64(chunk.count),
                on: connection,
                id: id
            )
        })
    }

    private func close(_ connection: NWConnection, id: ObjectIdentifier) {
        let cleanup: (@Sendable () -> Void)?
        let tempURL: URL?

        lock.lock()
        _ = activeConnections.removeValue(forKey: id)
        cleanup = activeFileCleanups.removeValue(forKey: id)
        tempURL = activeUploadTemps.removeValue(forKey: id)
        lock.unlock()

        cleanup?()
        if let tempURL {
            try? FileManager.default.removeItem(at: tempURL)
        }
        connection.cancel()
    }
}

/// Idle timeout that can be restarted while a request makes progress.
private final class RequestTimeout: @unchecked Sendable {
    private let lock = NSLock()
    private let seconds: UInt64
    private let onTimeout: @Sendable () -> Void
    private var task: Task<Void, Never>?

    init(seconds: UInt64, onTimeout: @escaping @Sendable () -> Void) {
        self.seconds = seconds
        self.onTimeout = onTimeout
        restart()
    }

    func restart() {
        lock.withLock {
            task?.cancel()
            let seconds = self.seconds
            task = Task { [weak self] in
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                self.onTimeout()
            }
        }
    }

    func cancel() {
        lock.withLock {
            task?.cancel()
            task = nil
        }
    }
}

private final class ResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var didResume = false

    func resumeOnce(_ block: () -> Void) {
        let shouldRun = lock.withLock { () -> Bool in
            guard !didResume else { return false }
            didResume = true
            return true
        }
        if shouldRun {
            block()
        }
    }
}

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
