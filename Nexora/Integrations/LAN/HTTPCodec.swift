import Foundation

struct HTTPRequest: Equatable, Sendable {
    let method: String
    let target: String
    let path: String
    let queryItems: [String: String]
    let headers: [String: String]
    let body: Data
    /// Large upload bodies are written to a host-side temporary file by the
    /// server instead of being buffered in memory. `body` stays empty in that
    /// case and the router hands this URL to `ShareService`.
    let bodyFileURL: URL?

    init(
        method: String,
        target: String,
        path: String,
        queryItems: [String: String],
        headers: [String: String],
        body: Data,
        bodyFileURL: URL? = nil
    ) {
        self.method = method
        self.target = target
        self.path = path
        self.queryItems = queryItems
        self.headers = headers
        self.body = body
        self.bodyFileURL = bodyFileURL
    }

    var bearerToken: String? {
        guard let authorization = headers["authorization"] else { return nil }
        let prefix = "bearer "
        let trimmed = authorization.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > prefix.count,
              trimmed.lowercased().hasPrefix(prefix) else {
            return nil
        }

        let token = String(trimmed.dropFirst(prefix.count))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty ? nil : token
    }

    /// Accepts either the bearer header or the host-issued device cookie.
    ///
    /// The cookie is an `HttpOnly`, `SameSite=Strict` fallback for browsers
    /// (notably Huawei Browser) that discard `localStorage` between reloads.
    var authorizationToken: String? {
        if let bearerToken {
            return bearerToken
        }

        guard let cookie = headers["cookie"] else { return nil }
        for part in cookie.split(separator: ";") {
            let item = part.trimmingCharacters(in: .whitespaces)
            let prefix = "nexora_device="
            guard item.hasPrefix(prefix) else { continue }

            let value = String(item.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        return nil
    }
}

/// A file body that the server streams from disk instead of buffering in RAM.
///
/// `cleanup` releases the security-scoped bookmark (or any other resource) once
/// the response has finished, failed, or the client disconnected.
struct HTTPFileBody: Sendable {
    let url: URL
    let offset: Int64
    let byteCount: Int64
    let totalByteCount: Int64
    let cleanup: @Sendable () -> Void
}

/// Single-range parser for `Range: bytes=...` requests.
///
/// Malformed headers and multiple ranges fall back to a full `200` response, as
/// RFC 9110 permits. Syntactically valid ranges outside the file return
/// `.unsatisfiable` so the router can answer `416`.
enum HTTPByteRange: Equatable, Sendable {
    case full
    case partial(start: Int64, end: Int64)
    case unsatisfiable

    static func parse(_ header: String?, total: Int64) -> HTTPByteRange {
        guard let header else { return .full }
        let trimmed = header.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("bytes=") else { return .full }

        let spec = trimmed.dropFirst("bytes=".count)
            .trimmingCharacters(in: .whitespaces)
        guard !spec.isEmpty, !spec.contains(",") else { return .full }

        let parts = spec.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return .full }

        let startText = parts[0].trimmingCharacters(in: .whitespaces)
        let endText = parts[1].trimmingCharacters(in: .whitespaces)

        if startText.isEmpty {
            guard let suffix = Int64(endText), suffix > 0 else {
                return .unsatisfiable
            }
            guard total > 0 else { return .unsatisfiable }
            let count = min(suffix, total)
            return .partial(start: total - count, end: total - 1)
        }

        guard let start = Int64(startText), start >= 0 else { return .full }

        if endText.isEmpty {
            guard start < total else { return .unsatisfiable }
            return .partial(start: start, end: total - 1)
        }

        guard let end = Int64(endText), end >= start else { return .full }
        guard start < total else { return .unsatisfiable }

        return .partial(start: start, end: min(end, total - 1))
    }
}

struct HTTPResponse: Equatable, Sendable {
    let statusCode: Int
    let reasonPhrase: String
    var headers: [String: String]
    let body: Data
    let fileBody: HTTPFileBody?

    init(
        statusCode: Int,
        reasonPhrase: String? = nil,
        headers: [String: String] = [:],
        body: Data = Data(),
        fileBody: HTTPFileBody? = nil
    ) {
        self.statusCode = statusCode
        self.reasonPhrase = reasonPhrase ?? Self.defaultReasonPhrase(for: statusCode)
        self.headers = headers
        self.body = body
        self.fileBody = fileBody
    }

    static func == (lhs: HTTPResponse, rhs: HTTPResponse) -> Bool {
        lhs.statusCode == rhs.statusCode
            && lhs.reasonPhrase == rhs.reasonPhrase
            && lhs.headers == rhs.headers
            && lhs.body == rhs.body
            && lhs.fileBody?.url == rhs.fileBody?.url
            && lhs.fileBody?.offset == rhs.fileBody?.offset
            && lhs.fileBody?.byteCount == rhs.fileBody?.byteCount
            && lhs.fileBody?.totalByteCount == rhs.fileBody?.totalByteCount
    }

    static func json<T: Encodable>(
        _ statusCode: Int = 200,
        body value: T,
        headers: [String: String] = [:]
    ) -> HTTPResponse {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]

        guard let data = try? encoder.encode(value) else {
            return internalServerError()
        }

        var merged = headers
        merged["Content-Type"] = "application/json; charset=utf-8"
        merged["Cache-Control"] = "no-store"
        return HTTPResponse(statusCode: statusCode, headers: merged, body: data)
    }

    static func text(
        _ statusCode: Int = 200,
        contentType: String,
        body text: String,
        headers: [String: String] = [:]
    ) -> HTTPResponse {
        var merged = headers
        merged["Content-Type"] = contentType
        return HTTPResponse(statusCode: statusCode, headers: merged, body: Data(text.utf8))
    }

    /// Buffered file response for small payloads and tests. Prefer
    /// `streamingFile` for user files so the body never enters RAM.
    static func file(
        _ data: Data,
        filename: String,
        mimeType: String,
        headers: [String: String] = [:]
    ) -> HTTPResponse {
        var merged = headers
        merged["Content-Type"] = mimeType
        merged["Content-Disposition"] = contentDisposition(filename: filename, inline: false)
        merged["Cache-Control"] = "no-store"
        return HTTPResponse(statusCode: 200, headers: merged, body: data)
    }

    /// Streams a file from disk in chunks. The caller owns `cleanup` until the
    /// server invokes it after the last byte, an error, or a disconnect.
    static func streamingFile(
        url: URL,
        size: Int64,
        filename: String,
        mimeType: String,
        offset: Int64 = 0,
        byteCount: Int64? = nil,
        statusCode: Int = 200,
        inline: Bool = false,
        headers: [String: String] = [:],
        cleanup: @escaping @Sendable () -> Void = {}
    ) -> HTTPResponse {
        let length = byteCount ?? max(0, size - offset)
        var merged = headers
        merged["Content-Type"] = mimeType
        merged["Content-Disposition"] = contentDisposition(filename: filename, inline: inline)
        merged["Cache-Control"] = "no-store"
        merged["Accept-Ranges"] = "bytes"
        return HTTPResponse(
            statusCode: statusCode,
            headers: merged,
            fileBody: HTTPFileBody(
                url: url,
                offset: offset,
                byteCount: length,
                totalByteCount: size,
                cleanup: cleanup
            )
        )
    }

    private static func contentDisposition(filename: String, inline: Bool) -> String {
        // Keep the quoted fallback to printable ASCII and drop quotes,
        // backslashes, and control characters so a crafted filename cannot
        // inject headers or break the quoted-string grammar.
        let fallback = String(filename.map { character -> Character in
            let scalars = character.unicodeScalars
            guard scalars.count == 1,
                  let scalar = scalars.first,
                  scalar.value >= 0x20,
                  scalar.value <= 0x7E,
                  character != "\"",
                  character != "\\" else {
                return "_"
            }
            return character
        })
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let encoded = filename.addingPercentEncoding(withAllowedCharacters: allowed) ?? "download"
        let disposition = inline ? "inline" : "attachment"
        return "\(disposition); filename=\"\(fallback)\"; filename*=UTF-8''\(encoded)"
    }

    /// Generic 401 response used for every credential/pairing auth failure so
    /// the LAN layer never leaks which check failed.
    static func unauthorized(errorCode: String = "unauthorized") -> HTTPResponse {
        json(
            401,
            body: ErrorPayload(error: errorCode),
            headers: ["WWW-Authenticate": "Bearer"]
        )
    }

    static func forbidden() -> HTTPResponse {
        json(403, body: ErrorPayload(error: "forbidden"))
    }

    static func tooManyRequests(retryAfterSeconds: Int) -> HTTPResponse {
        json(
            429,
            body: ErrorPayload(error: "too_many_requests"),
            headers: ["Retry-After": "\(max(1, retryAfterSeconds))"]
        )
    }

    static func badRequest(_ errorCode: String = "bad_request") -> HTTPResponse {
        json(400, body: ErrorPayload(error: errorCode))
    }

    static func notFound() -> HTTPResponse {
        json(404, body: ErrorPayload(error: "not_found"))
    }

    static func methodNotAllowed(allowed: [String] = []) -> HTTPResponse {
        var headers: [String: String] = [:]
        if !allowed.isEmpty {
            headers["Allow"] = allowed.joined(separator: ", ")
        }
        return json(405, body: ErrorPayload(error: "method_not_allowed"), headers: headers)
    }

    static func payloadTooLarge() -> HTTPResponse {
        json(413, body: ErrorPayload(error: "payload_too_large"))
    }

    static func internalServerError() -> HTTPResponse {
        HTTPResponse(
            statusCode: 500,
            headers: [
                "Content-Type": "application/json; charset=utf-8",
                "Cache-Control": "no-store"
            ],
            body: Data("{\"error\":\"internal_server_error\"}".utf8)
        )
    }

    static func serviceUnavailable(_ errorCode: String = "service_unavailable") -> HTTPResponse {
        json(503, body: ErrorPayload(error: errorCode))
    }

    func serialized() -> Data {
        var output = serializedHead(contentLength: body.count)
        output.append(body)
        return output
    }

    /// Serializes the status line and headers with an explicit length so the
    /// server can stream a file body afterwards.
    func serializedHead(contentLength: Int) -> Data {
        var normalized = headers
        normalized["Content-Length"] = "\(contentLength)"
        normalized["Connection"] = "close"
        normalized["X-Content-Type-Options"] = "nosniff"

        var head = "HTTP/1.1 \(statusCode) \(reasonPhrase)\r\n"
        for key in normalized.keys.sorted() {
            if let value = normalized[key] {
                head += "\(key): \(value)\r\n"
            }
        }
        head += "\r\n"
        return Data(head.utf8)
    }

    private struct ErrorPayload: Encodable {
        let error: String
    }

    private static func defaultReasonPhrase(for statusCode: Int) -> String {
        switch statusCode {
        case 200: return "OK"
        case 201: return "Created"
        case 204: return "No Content"
        case 206: return "Partial Content"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 413: return "Payload Too Large"
        case 416: return "Range Not Satisfiable"
        case 429: return "Too Many Requests"
        case 500: return "Internal Server Error"
        default: return "HTTP Status"
        }
    }
}

enum HTTPParseError: Error, Equatable, Sendable {
    case headersTooLarge
    case malformedRequestLine
    case unsupportedVersion
    case malformedHeader
    case unsupportedTransferEncoding
    case invalidContentLength
    case payloadTooLarge

    var response: HTTPResponse {
        switch self {
        case .payloadTooLarge, .headersTooLarge:
            return .payloadTooLarge()
        case .malformedRequestLine, .unsupportedVersion, .malformedHeader,
             .unsupportedTransferEncoding, .invalidContentLength:
            return .badRequest()
        }
    }
}

struct HTTPRequestHead: Equatable, Sendable {
    let method: String
    let target: String
    let path: String
    let queryItems: [String: String]
    let headers: [String: String]
    let contentLength: Int
}

enum HTTPRequestParseState: Equatable, Sendable {
    case incomplete
    case complete(HTTPRequest)
    case error(HTTPParseError)
}

enum HTTPRequestHeadParseState: Equatable, Sendable {
    case incomplete
    case complete(HTTPRequestHead, bodyStart: Int)
    case error(HTTPParseError)
}

enum HTTPRequestParser {
    static let maxHeaderBytes = 16 * 1024
    /// Buffered JSON control requests stay capped at 32 MB. Share uploads are
    /// streamed to a temporary file and use `maxStreamingBodyBytes` instead.
    static let maxBodyBytes = 32 * 1024 * 1024
    static let maxStreamingBodyBytes = 2 * 1024 * 1024 * 1024
    private static let headerDelimiter = Data("\r\n\r\n".utf8)

    static func parse(_ buffer: Data) -> HTTPRequestParseState {
        switch parseHead(buffer) {
        case .incomplete:
            return .incomplete
        case .error(let error):
            return .error(error)
        case .complete(let head, let bodyStart):
            guard head.contentLength <= maxBodyBytes else {
                return .error(.payloadTooLarge)
            }

            let bodyEnd = bodyStart + head.contentLength
            guard buffer.count >= bodyEnd else { return .incomplete }

            let body = buffer.subdata(in: bodyStart..<bodyEnd)
            return .complete(
                HTTPRequest(
                    method: head.method,
                    target: head.target,
                    path: head.path,
                    queryItems: head.queryItems,
                    headers: head.headers,
                    body: body
                )
            )
        }
    }

    /// Parses only the request line and headers so the server can decide
    /// whether to buffer the body or stream it to disk.
    static func parseHead(_ buffer: Data) -> HTTPRequestHeadParseState {
        guard let headerRange = buffer.range(of: headerDelimiter) else {
            if buffer.count > maxHeaderBytes {
                return .error(.headersTooLarge)
            }
            return .incomplete
        }

        let headerByteCount = headerRange.lowerBound
        if headerByteCount > maxHeaderBytes {
            return .error(.headersTooLarge)
        }

        let headerData = buffer.subdata(in: 0..<headerByteCount)
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            return .error(.malformedHeader)
        }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first, !requestLine.isEmpty else {
            return .error(.malformedRequestLine)
        }

        let requestParts = requestLine.split(separator: " ", omittingEmptySubsequences: false)
        guard requestParts.count == 3 else {
            return .error(.malformedRequestLine)
        }

        let method = String(requestParts[0]).uppercased()
        let target = String(requestParts[1])
        let version = String(requestParts[2]).uppercased()

        guard !method.isEmpty, target.hasPrefix("/") else {
            return .error(.malformedRequestLine)
        }
        guard version == "HTTP/1.1" || version == "HTTP/1.0" else {
            return .error(.unsupportedVersion)
        }

        var headers: [String: String] = [:]
        var contentLength: Int?

        for line in lines.dropFirst() where !line.isEmpty {
            guard let colonIndex = line.firstIndex(of: ":") else {
                return .error(.malformedHeader)
            }

            let name = line[..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colonIndex)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else {
                return .error(.malformedHeader)
            }

            if name == "transfer-encoding" {
                return .error(.unsupportedTransferEncoding)
            }

            if name == "content-length" {
                guard let parsedLength = Int(value), parsedLength >= 0 else {
                    return .error(.invalidContentLength)
                }
                if let existing = contentLength, existing != parsedLength {
                    return .error(.invalidContentLength)
                }
                contentLength = parsedLength
            }

            if let existing = headers[name] {
                headers[name] = "\(existing), \(value)"
            } else {
                headers[name] = value
            }
        }

        let (path, queryItems) = parseTarget(target)
        let head = HTTPRequestHead(
            method: method,
            target: target,
            path: path,
            queryItems: queryItems,
            headers: headers,
            contentLength: contentLength ?? 0
        )
        return .complete(head, bodyStart: headerRange.upperBound)
    }

    private static func parseTarget(_ target: String) -> (path: String, queryItems: [String: String]) {
        guard let components = URLComponents(string: target) else {
            let rawPath = target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? target
            return (rawPath, [:])
        }

        let path = components.path.isEmpty ? "/" : components.path
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] {
            query[item.name] = item.value ?? ""
        }
        return (path, query)
    }
}
