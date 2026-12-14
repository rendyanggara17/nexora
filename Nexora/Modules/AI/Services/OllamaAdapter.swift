import Foundation
import Network

/// Communicates with the local Ollama HTTP API (`http://127.0.0.1:11434` by default).
///
/// Using Ollama's local REST API (`/api/tags`, `/api/version`, `/api/generate`)
/// mirrors `ollama list` and `ollama run` while staying compatible with macOS
/// App Sandbox restrictions.
final class OllamaAdapter: OllamaProviding, @unchecked Sendable {
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.urlCache = nil
            self.session = URLSession(configuration: configuration)
        }
    }

    static func validatedLocalBaseURL(from rawString: String) throws -> URL {
        let trimmed = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            throw AIError.invalidEndpoint("Ollama endpoint must be a valid http:// or https:// local URL.")
        }

        let isAllowedHost = LANAddressUtilities.isAllowedRemoteHost(.name(host, nil), scope: .lan)
        guard isAllowedHost else {
            throw AIError.invalidEndpoint("Only localhost or private LAN Ollama endpoints are permitted for privacy.")
        }

        return url
    }

    func checkVersion(baseURL: URL) async throws -> String? {
        let url = baseURL.appendingPathComponent("api/version")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 5

        let (data, http) = try await perform(request)
        guard (200...299).contains(http.statusCode) else {
            throw AIError.ollamaUnavailable("HTTP \(http.statusCode)")
        }

        let decoded = try? JSONDecoder().decode(VersionResponse.self, from: data)
        return decoded?.version
    }

    /// Queries `GET /api/tags` — the exact endpoint backing `ollama list`.
    func listModels(baseURL: URL) async throws -> [OllamaModel] {
        let url = baseURL.appendingPathComponent("api/tags")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10

        let (data, http) = try await perform(request)
        guard (200...299).contains(http.statusCode) else {
            throw AIError.ollamaUnavailable("HTTP \(http.statusCode)")
        }

        let decoded = try JSONDecoder().decode(TagsResponse.self, from: data)
        return decoded.models
            .map { tag in
                OllamaModel(
                    name: tag.name,
                    sizeBytes: tag.size ?? 0,
                    modifiedAt: tag.modified_at.flatMap(Self.parseISO8601),
                    digest: tag.digest,
                    family: tag.details?.family,
                    parameterSize: tag.details?.parameter_size,
                    quantizationLevel: tag.details?.quantization_level
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func generate(
        baseURL: URL,
        model: String,
        systemPrompt: String,
        prompt: String,
        timeout: TimeInterval
    ) async throws -> String {
        let url = baseURL.appendingPathComponent("api/generate")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = timeout

        let payload = GenerateRequest(
            model: model,
            system: systemPrompt,
            prompt: prompt,
            stream: false
        )
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, http) = try await perform(request)
        let decoded = try? JSONDecoder().decode(GenerateResponse.self, from: data)

        if http.statusCode == 404 {
            throw AIError.modelUnavailable(model)
        }

        guard (200...299).contains(http.statusCode) else {
            if let errorMessage = decoded?.error {
                if errorMessage.localizedCaseInsensitiveContains("not found") {
                    throw AIError.modelUnavailable(model)
                }
                throw AIError.inferenceFailed(errorMessage)
            }
            throw AIError.inferenceFailed("HTTP \(http.statusCode)")
        }

        if let errorMessage = decoded?.error, !errorMessage.isEmpty {
            throw AIError.inferenceFailed(errorMessage)
        }

        let text = decoded?.response?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else {
            throw AIError.inferenceFailed("Ollama returned an empty response.")
        }

        return text
    }

    // MARK: - Networking

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw AIError.ollamaUnavailable("invalid response")
            }
            return (data, http)
        } catch let error as AIError {
            throw error
        } catch is CancellationError {
            throw AIError.cancelled
        } catch let urlError as URLError {
            switch urlError.code {
            case .cancelled:
                throw AIError.cancelled
            case .timedOut:
                throw AIError.timeout
            case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet:
                throw AIError.ollamaUnavailable(urlError.localizedDescription)
            default:
                throw AIError.inferenceFailed(urlError.localizedDescription)
            }
        } catch {
            throw AIError.inferenceFailed(error.localizedDescription)
        }
    }

    private static func parseISO8601(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) {
            return date
        }

        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: value)
    }

    // MARK: - Wire DTOs

    private struct VersionResponse: Decodable {
        let version: String?
    }

    private struct TagsResponse: Decodable {
        struct ModelDetails: Decodable {
            let family: String?
            let parameter_size: String?
            let quantization_level: String?
        }

        struct TagEntry: Decodable {
            let name: String
            let size: Int64?
            let digest: String?
            let modified_at: String?
            let details: ModelDetails?
        }

        let models: [TagEntry]
    }

    private struct GenerateRequest: Encodable {
        let model: String
        let system: String
        let prompt: String
        let stream: Bool
    }

    private struct GenerateResponse: Decodable {
        let response: String?
        let error: String?
    }
}

/// Parses `ollama list` CLI table output into `OllamaModel` records.
enum OllamaListParser {
    static func parse(_ tableOutput: String) -> [OllamaModel] {
        let lines = tableOutput
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        return lines.compactMap { line in
            let upper = line.uppercased()
            if upper.hasPrefix("NAME ") || upper.hasPrefix("NAME\t") {
                return nil
            }

            let columns = splitColumns(line)
            guard let name = columns.first, !name.isEmpty else {
                return nil
            }

            let digest = columns.count > 1 ? columns[1] : nil
            let sizeBytes = columns.count > 2 ? parseByteSize(columns[2]) : 0

            return OllamaModel(
                name: name,
                sizeBytes: sizeBytes,
                modifiedAt: nil,
                digest: digest,
                family: nil,
                parameterSize: nil,
                quantizationLevel: nil
            )
        }
    }

    private static func splitColumns(_ line: String) -> [String] {
        var columns: [String] = []
        var current = ""
        var spaceRun = 0

        for char in line {
            if char == "\t" {
                if !current.isEmpty {
                    columns.append(current)
                    current = ""
                }
                spaceRun = 0
            } else if char == " " {
                spaceRun += 1
                if spaceRun >= 2 {
                    let trimmed = current.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty {
                        columns.append(trimmed)
                    }
                    current = ""
                } else {
                    current.append(char)
                }
            } else {
                spaceRun = 0
                current.append(char)
            }
        }

        let tail = current.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty {
            columns.append(tail)
        }
        return columns
    }

    private static func parseByteSize(_ raw: String) -> Int64 {
        let parts = raw.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, let number = Double(parts[0]) else {
            return 0
        }
        let unit = parts[1].uppercased()
        let multiplier: Double
        switch unit {
        case "B": multiplier = 1
        case "KB": multiplier = 1_000
        case "MB": multiplier = 1_000_000
        case "GB": multiplier = 1_000_000_000
        case "TB": multiplier = 1_000_000_000_000
        default: multiplier = 1
        }
        return Int64(number * multiplier)
    }
}
