@testable import Nexora
import XCTest

@MainActor
final class AIServiceTests: XCTestCase {
    private var directory: URL!
    private var configuration: ConfigurationManager!
    private var adapter: FakeOllamaAdapter!
    private var service: AIService!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = try TestSupport.makeTemporaryDirectory()
        configuration = ConfigurationManager(store: InMemoryConfigurationStore())
        adapter = FakeOllamaAdapter()
        service = AIService(
            logger: TestLogger(),
            configuration: configuration,
            adapter: adapter
        )
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        try super.tearDownWithError()
    }

    func testRefreshHandlesUnavailableOllamaGracefully() async {
        adapter.listError = AIError.ollamaUnavailable("Connection refused")

        await service.refreshStatusAndModels()

        XCTAssertFalse(service.runtimeStatus.isAvailable)
        XCTAssertTrue(service.models.isEmpty)
        XCTAssertNil(service.lastErrorMessage)
    }

    func testModelDiscoverySelectsFirstInstalledModelOnlyWhenUnset() async {
        adapter.models = [
            OllamaModel(name: "qwen3.5:9b-mlx", sizeBytes: 8_900_000_000, modifiedAt: nil, digest: nil, family: nil, parameterSize: "9B", quantizationLevel: nil),
            OllamaModel(name: "tobestyledintro/qwen3.8-9b-distill:q8_0", sizeBytes: 10_000_000_000, modifiedAt: nil, digest: nil, family: nil, parameterSize: nil, quantizationLevel: nil)
        ]

        await service.refreshStatusAndModels()

        XCTAssertTrue(service.runtimeStatus.isAvailable)
        XCTAssertEqual(service.selectedModel, "qwen3.5:9b-mlx")

        service.selectModel("tobestyledintro/qwen3.8-9b-distill:q8_0")
        await service.refreshStatusAndModels()
        XCTAssertEqual(service.selectedModel, "tobestyledintro/qwen3.8-9b-distill:q8_0")
    }

    func testRejectsMissingModelEmptyInputAndOversizedInput() async {
        await service.summarizeCustomText("Hello world")
        XCTAssertEqual(service.lastErrorMessage, AIError.noModelSelected.errorDescription)

        adapter.models = [
            OllamaModel(name: "qwen3.5:9b-mlx", sizeBytes: 1, modifiedAt: nil, digest: nil, family: nil, parameterSize: nil, quantizationLevel: nil)
        ]
        await service.refreshStatusAndModels()

        await service.summarizeCustomText("   \n  ")
        XCTAssertEqual(service.lastErrorMessage, AIError.emptyInput.errorDescription)

        let oversized = String(repeating: "a", count: AIPromptBuilder.maxInputCharacters + 1)
        await service.summarizeCustomText(oversized)
        XCTAssertEqual(
            service.lastErrorMessage,
            AIError.inputTooLarge(actual: oversized.count, limit: AIPromptBuilder.maxInputCharacters).errorDescription
        )

        service.selectModel("not-installed:latest")
        await service.summarizeCustomText("Valid input")
        XCTAssertEqual(service.lastErrorMessage, AIError.modelUnavailable("not-installed:latest").errorDescription)
    }

    func testClipboardAssistanceRequiresExplicitOptIn() async {
        adapter.models = [
            OllamaModel(name: "qwen3.5:9b-mlx", sizeBytes: 1, modifiedAt: nil, digest: nil, family: nil, parameterSize: nil, quantizationLevel: nil)
        ]
        await service.refreshStatusAndModels()

        let clip = ClipboardItem(kind: .text, text: "Private snippet")
        await service.summarizeClipboardItem(clip)
        XCTAssertNil(service.lastResult)
        XCTAssertEqual(service.lastErrorMessage, AIError.clipboardAssistanceDisabled.errorDescription)

        service.setClipboardAssistanceEnabled(true)
        await service.summarizeClipboardItem(clip)
        XCTAssertEqual(service.lastResult?.output, "Fake AI summary")
        XCTAssertEqual(service.lastResult?.model, "qwen3.5:9b-mlx")
    }

    func testNoteAndLocalDocumentAssistanceRespectCloudOnlyGuard() async throws {
        adapter.models = [
            OllamaModel(name: "qwen3.5:9b-mlx", sizeBytes: 1, modifiedAt: nil, digest: nil, family: nil, parameterSize: nil, quantizationLevel: nil)
        ]
        await service.refreshStatusAndModels()

        let now = Date()
        let note = Note(
            id: UUID(),
            sourceNoteID: "note-1",
            title: "Meeting Notes",
            contentHTML: "<p>Ship Phase 6</p>",
            plainText: "Ship Phase 6 by Friday.",
            createdAt: now,
            modifiedAt: now,
            sourceModifiedAt: now
        )
        await service.assistNote(note, task: .actionItems)
        XCTAssertEqual(service.lastResult?.taskKind, .actionItems)
        XCTAssertTrue(adapter.lastPrompt?.contains("Ship Phase 6 by Friday.") == true)

        let cloudFile = IndexedFile(
            relativePath: "Shared/CloudDoc.md",
            name: "CloudDoc.md",
            kind: .document,
            mimeType: "text/markdown",
            byteSize: 120,
            modifiedAt: now,
            isDirectory: false,
            availability: .cloud,
            offlinePolicy: .onDemand,
            section: .shared,
            indexedAt: now,
            isFavorite: false
        )
        await service.assistFile(cloudFile, rootURL: directory)
        XCTAssertTrue(service.lastErrorMessage?.contains("cloud-only") == true)

        let localURL = directory.appendingPathComponent("Shared/LocalDoc.md")
        try FileManager.default.createDirectory(at: localURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("# Nexora\nLocal architecture notes.".utf8).write(to: localURL)

        let localFile = IndexedFile(
            relativePath: "Shared/LocalDoc.md",
            name: "LocalDoc.md",
            kind: .document,
            mimeType: "text/markdown",
            byteSize: 38,
            modifiedAt: now,
            isDirectory: false,
            availability: .local,
            offlinePolicy: .alwaysOffline,
            section: .shared,
            indexedAt: now,
            isFavorite: false
        )
        await service.assistFile(localFile, rootURL: directory)
        XCTAssertEqual(service.lastResult?.taskKind, .explainDocument)
        XCTAssertTrue(adapter.lastPrompt?.contains("Local architecture notes.") == true)
    }

    func testLongRunningInferenceCanBeCancelledWithoutBlocking() async throws {
        adapter.models = [
            OllamaModel(name: "qwen3.5:9b-mlx", sizeBytes: 1, modifiedAt: nil, digest: nil, family: nil, parameterSize: nil, quantizationLevel: nil)
        ]
        await service.refreshStatusAndModels()
        adapter.artificialDelayNanoseconds = 2_000_000_000

        let task = Task {
            await service.summarizeCustomText("Long-running input")
        }

        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(service.isGenerating)

        service.cancelGeneration()
        await task.value

        XCTAssertFalse(service.isGenerating)
        XCTAssertEqual(service.lastErrorMessage, AIError.cancelled.errorDescription)
    }
}

private final class FakeOllamaAdapter: OllamaProviding, @unchecked Sendable {
    var version: String? = "0.6.0"
    var models: [OllamaModel] = []
    var listError: Error?
    var generateResult = "Fake AI summary"
    var generateError: Error?
    var artificialDelayNanoseconds: UInt64 = 0
    private(set) var lastPrompt: String?

    func checkVersion(baseURL: URL) async throws -> String? {
        if let listError { throw listError }
        return version
    }

    func listModels(baseURL: URL) async throws -> [OllamaModel] {
        if let listError { throw listError }
        return models
    }

    func generate(
        baseURL: URL,
        model: String,
        systemPrompt: String,
        prompt: String,
        timeout: TimeInterval
    ) async throws -> String {
        lastPrompt = prompt
        if artificialDelayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: artificialDelayNanoseconds)
        }
        try Task.checkCancellation()
        if let generateError { throw generateError }
        return generateResult
    }
}
