import Foundation

protocol OllamaProviding: Sendable {
    func checkVersion(baseURL: URL) async throws -> String?
    func listModels(baseURL: URL) async throws -> [OllamaModel]
    func generate(
        baseURL: URL,
        model: String,
        systemPrompt: String,
        prompt: String,
        timeout: TimeInterval
    ) async throws -> String
}
