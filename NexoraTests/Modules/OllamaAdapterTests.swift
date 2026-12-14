@testable import Nexora
import XCTest

final class OllamaAdapterTests: XCTestCase {
    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    private func makeMockedAdapter() -> OllamaAdapter {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return OllamaAdapter(session: URLSession(configuration: config))
    }

    func testValidatedLocalBaseURLAllowsLoopbackAndLANAndRejectsPublicHosts() throws {
        XCTAssertNoThrow(try OllamaAdapter.validatedLocalBaseURL(from: "http://127.0.0.1:11434"))
        XCTAssertNoThrow(try OllamaAdapter.validatedLocalBaseURL(from: "http://localhost:11434"))
        XCTAssertNoThrow(try OllamaAdapter.validatedLocalBaseURL(from: "http://192.168.1.50:11434"))

        XCTAssertThrowsError(try OllamaAdapter.validatedLocalBaseURL(from: "https://api.example.com")) { error in
            XCTAssertTrue(error is AIError)
        }
        XCTAssertThrowsError(try OllamaAdapter.validatedLocalBaseURL(from: "ftp://127.0.0.1:11434"))
    }

    func testListsModelsFromTagsEndpointAndParsesOllamaListTable() async throws {
        let adapter = makeMockedAdapter()
        let baseURL = URL(string: "http://127.0.0.1:11434")!

        StubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/tags")
            let body = """
            {
              "models": [
                {
                  "name": "qwen3.5:9b-mlx",
                  "size": 8900000000,
                  "modified_at": "2026-10-25T10:00:00Z",
                  "digest": "203e30078279",
                  "details": {
                    "family": "qwen3",
                    "parameter_size": "9B",
                    "quantization_level": "MLX"
                  }
                },
                {
                  "name": "adityakarnam/Ornith-1.5-9B-MLX-distil:int4-mlx",
                  "size": 7900000000
                }
              ]
            }
            """
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(body.utf8))
        }

        let models = try await adapter.listModels(baseURL: baseURL)
        XCTAssertEqual(models.map(\.name), [
            "adityakarnam/Ornith-1.5-9B-MLX-distil:int4-mlx",
            "qwen3.5:9b-mlx"
        ])
        XCTAssertEqual(models.last?.parameterSize, "9B")

        let cliTable = """
        NAME                                              ID              SIZE      MODIFIED
        adityakarnam/Ornith-1.5-9B-MLX-distil:int4-mlx    30db42567aaf    7.9 GB    2 weeks ago
        qwen3.5:9b-mlx                                    203e30078279    8.9 GB    5 weeks ago
        """
        let parsed = OllamaListParser.parse(cliTable)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed[0].name, "adityakarnam/Ornith-1.5-9B-MLX-distil:int4-mlx")
        XCTAssertEqual(parsed[1].name, "qwen3.5:9b-mlx")
        XCTAssertEqual(parsed[1].sizeBytes, 8_900_000_000)
    }

    func testGenerateHandlesSuccessModelMissingAndTimeout() async throws {
        let adapter = makeMockedAdapter()
        let baseURL = URL(string: "http://127.0.0.1:11434")!

        StubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/generate")
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data("{\"response\":\"Concise summary.\"}".utf8))
        }

        let output = try await adapter.generate(
            baseURL: baseURL,
            model: "qwen3.5:9b-mlx",
            systemPrompt: "Sys",
            prompt: "Hello",
            timeout: 30
        )
        XCTAssertEqual(output, "Concise summary.")

        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!
            return (response, Data("{\"error\":\"model 'missing:latest' not found\"}".utf8))
        }

        do {
            _ = try await adapter.generate(
                baseURL: baseURL,
                model: "missing:latest",
                systemPrompt: "Sys",
                prompt: "Hello",
                timeout: 30
            )
            XCTFail("Expected modelUnavailable error")
        } catch let error as AIError {
            XCTAssertEqual(error, .modelUnavailable("missing:latest"))
        }

        StubURLProtocol.handler = { _ in
            throw URLError(.timedOut)
        }

        do {
            _ = try await adapter.generate(
                baseURL: baseURL,
                model: "qwen3.5:9b-mlx",
                systemPrompt: "Sys",
                prompt: "Hello",
                timeout: 10
            )
            XCTFail("Expected timeout error")
        } catch let error as AIError {
            XCTAssertEqual(error, .timeout)
        }
    }
}

private final class StubURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }

        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
