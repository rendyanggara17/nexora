@testable import Nexora
import XCTest

final class HTTPCodecTests: XCTestCase {
    func testParsesGETRequestWithQueryParametersAndBearerToken() {
        let raw = Data(
            "GET /api/v1/notes?search=hello%20world&limit=25 HTTP/1.1\r\nHost: localhost:8443\r\nAuthorization: Bearer nxr_secret_token\r\n\r\n".utf8
        )

        guard case .complete(let request) = HTTPRequestParser.parse(raw) else {
            return XCTFail("Expected complete HTTP request")
        }

        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.path, "/api/v1/notes")
        XCTAssertEqual(request.queryItems["search"], "hello world")
        XCTAssertEqual(request.queryItems["limit"], "25")
        XCTAssertEqual(request.bearerToken, "nxr_secret_token")
    }

    func testParsesPOSTBodyAndWaitsWhenIncomplete() {
        let header = "POST /api/v1/devices/pair HTTP/1.1\r\nContent-Length: 13\r\n\r\n"
        let partial = Data((header + "{\"code\"").utf8)
        XCTAssertEqual(HTTPRequestParser.parse(partial), .incomplete)

        let complete = Data((header + "{\"code\":\"AB\"}").utf8)
        guard case .complete(let request) = HTTPRequestParser.parse(complete) else {
            return XCTFail("Expected complete POST request")
        }
        XCTAssertEqual(String(data: request.body, encoding: .utf8), "{\"code\":\"AB\"}")
    }

    func testRejectsTransferEncodingAndOversizedBody() {
        let chunked = Data("POST /api/v1/devices/pair HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n".utf8)
        XCTAssertEqual(HTTPRequestParser.parse(chunked), .error(.unsupportedTransferEncoding))

        let oversized = Data("POST /api/v1/devices/pair HTTP/1.1\r\nContent-Length: 40000000\r\n\r\n".utf8)
        XCTAssertEqual(HTTPRequestParser.parse(oversized), .error(.payloadTooLarge))
    }

    func testParseHeadAllowsLargeBodiesThatTheBufferedParserRejects() {
        let raw = Data(
            "POST /api/v1/share/upload?path=big.bin HTTP/1.1\r\nContent-Length: 1000000000\r\n\r\n".utf8
        )

        guard case .complete(let head, let bodyStart) = HTTPRequestParser.parseHead(raw) else {
            return XCTFail("Expected a complete head")
        }

        XCTAssertEqual(head.method, "POST")
        XCTAssertEqual(head.path, "/api/v1/share/upload")
        XCTAssertEqual(head.queryItems["path"], "big.bin")
        XCTAssertEqual(head.contentLength, 1_000_000_000)
        XCTAssertEqual(bodyStart, raw.count)

        // The buffered parser still refuses it; only the streaming path may
        // accept a body this large.
        XCTAssertEqual(HTTPRequestParser.parse(raw), .error(.payloadTooLarge))
    }

    func testStreamingFileResponseUsesExplicitLengthAndEmptyBody() {
        let response = HTTPResponse.streamingFile(
            url: URL(fileURLWithPath: "/tmp/example.bin"),
            size: 123,
            filename: "example.bin",
            mimeType: "application/octet-stream"
        )

        XCTAssertTrue(response.body.isEmpty)
        XCTAssertEqual(response.fileBody?.byteCount, 123)
        XCTAssertEqual(
            response.fileBody?.url,
            URL(fileURLWithPath: "/tmp/example.bin")
        )

        let head = String(decoding: response.serializedHead(contentLength: 123), as: UTF8.self)
        XCTAssertTrue(head.contains("Content-Length: 123\r\n"))
        XCTAssertTrue(head.contains("Content-Disposition: attachment; filename=\"example.bin\""))
    }

    func testByteRangeParsingCoversSingleSuffixAndInvalidForms() {
        XCTAssertEqual(HTTPByteRange.parse(nil, total: 1000), .full)
        XCTAssertEqual(HTTPByteRange.parse("bytes=0-99", total: 1000), .partial(start: 0, end: 99))
        XCTAssertEqual(HTTPByteRange.parse("bytes=100-", total: 1000), .partial(start: 100, end: 999))
        XCTAssertEqual(HTTPByteRange.parse("bytes=-100", total: 1000), .partial(start: 900, end: 999))
        XCTAssertEqual(HTTPByteRange.parse("bytes=900-5000", total: 1000), .partial(start: 900, end: 999))
        XCTAssertEqual(HTTPByteRange.parse("bytes=1000-", total: 1000), .unsatisfiable)
        XCTAssertEqual(HTTPByteRange.parse("bytes=-0", total: 1000), .unsatisfiable)
        XCTAssertEqual(HTTPByteRange.parse("bytes=0-1,4-5", total: 1000), .full)
        XCTAssertEqual(HTTPByteRange.parse("bytes=oops", total: 1000), .full)
        XCTAssertEqual(HTTPByteRange.parse("bytes=0-", total: 0), .unsatisfiable)
    }

    func testContentDispositionSanitizesHeaderInjectionAndEncodesUnicode() {
        let response = HTTPResponse.file(
            Data(),
            filename: "evil\r\nX-Test: 1\".txt",
            mimeType: "text/plain"
        )
        let disposition = response.headers["Content-Disposition"] ?? ""
        XCTAssertFalse(disposition.contains("\r"))
        XCTAssertFalse(disposition.contains("\n"))
        // Swift treats CRLF as one Character grapheme, so it becomes one `_`.
        XCTAssertTrue(disposition.hasPrefix("attachment; filename=\"evil_X-Test: 1_.txt\""))

        let unicode = HTTPResponse.file(
            Data(),
            filename: "résumé 2026.pdf",
            mimeType: "application/pdf"
        )
        let value = unicode.headers["Content-Disposition"] ?? ""
        XCTAssertTrue(value.contains("filename=\"r_sum_ 2026.pdf\""))
        XCTAssertTrue(value.contains("filename*=UTF-8''r%C3%A9sum%C3%A9%202026.pdf"))
    }

    func testUnauthorizedResponseContainsGenericErrorAndSecurityHeaders() {
        let response = HTTPResponse.unauthorized()
        let serialized = String(decoding: response.serialized(), as: UTF8.self)

        XCTAssertTrue(serialized.hasPrefix("HTTP/1.1 401 Unauthorized\r\n"))
        XCTAssertTrue(serialized.contains("WWW-Authenticate: Bearer\r\n"))
        XCTAssertTrue(serialized.contains("Cache-Control: no-store\r\n"))
        XCTAssertTrue(serialized.contains("X-Content-Type-Options: nosniff\r\n"))
        XCTAssertTrue(serialized.contains("{\"error\":\"unauthorized\"}"))
    }
}
