import Foundation
import Observation

/// Coordinates local Ollama runtime discovery, model selection, and
/// user-initiated AI assistance across text, notes, documents, and opt-in
/// clipboard items.
@MainActor
@Observable
final class AIService {
    static let maxReadableDocumentBytes: Int64 = 256 * 1024

    private(set) var runtimeStatus: AIRuntimeStatus = .unknown
    private(set) var models: [OllamaModel] = []
    private(set) var selectedModel: String?
    private(set) var isRefreshing = false
    private(set) var isGenerating = false
    private(set) var lastResult: AIResponse?
    private(set) var lastErrorMessage: String?
    private(set) var baseURLString: String
    private(set) var timeoutSeconds: Double
    private(set) var isClipboardAssistanceEnabled: Bool

    private let logger: Logging
    private let configuration: ConfigurationManager
    private let adapter: any OllamaProviding
    private let clock: @Sendable () -> Date
    private var generationTask: Task<String, Error>?

    init(
        logger: Logging,
        configuration: ConfigurationManager,
        adapter: any OllamaProviding = OllamaAdapter(),
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.logger = logger
        self.configuration = configuration
        self.adapter = adapter
        self.clock = clock
        self.baseURLString = configuration.aiBaseURLString
        self.selectedModel = configuration.aiSelectedModel
        self.timeoutSeconds = configuration.aiRequestTimeoutSeconds
        self.isClipboardAssistanceEnabled = configuration.isAIClipboardAssistanceEnabled
    }

    var isSelectedModelAvailable: Bool {
        guard let selectedModel, !models.isEmpty else { return false }
        return models.contains { $0.name == selectedModel }
    }

    func shutdown() async {
        cancelGeneration()
    }

    func clearError() {
        lastErrorMessage = nil
    }

    func clearResult() {
        lastResult = nil
    }

    // MARK: - Preferences

    func selectModel(_ name: String?) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (trimmed?.isEmpty == true) ? nil : trimmed
        selectedModel = normalized
        configuration.aiSelectedModel = normalized
        lastErrorMessage = nil
    }

    func updateBaseURL(_ raw: String) async {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let validated = try OllamaAdapter.validatedLocalBaseURL(from: trimmed)
            baseURLString = validated.absoluteString
            configuration.aiBaseURLString = baseURLString
            lastErrorMessage = nil
            await refreshStatusAndModels()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    func updateTimeout(_ seconds: Double) {
        configuration.aiRequestTimeoutSeconds = seconds
        timeoutSeconds = configuration.aiRequestTimeoutSeconds
    }

    func setClipboardAssistanceEnabled(_ enabled: Bool) {
        isClipboardAssistanceEnabled = enabled
        configuration.isAIClipboardAssistanceEnabled = enabled
    }

    // MARK: - Discovery (`ollama list` equivalent via /api/tags)

    func refreshStatusAndModels() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        runtimeStatus = .checking
        defer { isRefreshing = false }

        do {
            let baseURL = try OllamaAdapter.validatedLocalBaseURL(from: baseURLString)
            async let versionTask = try? adapter.checkVersion(baseURL: baseURL)
            let discovered = try await adapter.listModels(baseURL: baseURL)
            let version = await versionTask

            models = discovered
            runtimeStatus = .available(version: version, modelCount: discovered.count)

            if selectedModel == nil, let first = discovered.first {
                selectModel(first.name)
            }

            logger.info(
                "Refreshed Ollama runtime status.",
                metadata: ["models": "\(discovered.count)"]
            )
        } catch {
            models = []
            runtimeStatus = .unavailable(error.localizedDescription)
            logger.notice("Ollama unavailable: \(error.localizedDescription)")
        }
    }

    // MARK: - Explicit user-initiated assistance

    func summarizeCustomText(_ text: String, task: AITaskKind = .summarize) async {
        await execute(
            task: task,
            sourceLabel: "Custom text",
            contextTitle: nil,
            content: text
        )
    }

    func assistNote(_ note: Note, task: AITaskKind) async {
        await execute(
            task: task,
            sourceLabel: "Note · \(note.title.isEmpty ? "Untitled" : note.title)",
            contextTitle: note.title,
            content: note.plainText
        )
    }

    func assistFile(
        _ file: IndexedFile,
        rootURL: URL?,
        task: AITaskKind = .explainDocument
    ) async {
        guard !file.isDirectory else {
            lastErrorMessage = AIError.documentUnavailable("Select a file rather than a folder.").errorDescription
            return
        }

        guard file.availability != .cloud else {
            lastErrorMessage = AIError.documentUnavailable(
                "'\(file.name)' is cloud-only in Google Drive. Make it available offline first so Nexora does not force a remote download."
            ).errorDescription
            return
        }

        guard let rootURL else {
            lastErrorMessage = AIError.documentUnavailable(
                "Choose a Google Drive folder in Files before reading local document contents."
            ).errorDescription
            return
        }

        if file.byteSize > Self.maxReadableDocumentBytes {
            lastErrorMessage = AIError.documentUnavailable(
                "'\(file.name)' is larger than 256 KB. Paste the relevant excerpt into Summarize Text instead."
            ).errorDescription
            return
        }

        let fileURL = rootURL.appendingPathComponent(file.relativePath)

        do {
            let content = try await Task.detached(priority: .userInitiated) {
                let data = try Data(contentsOf: fileURL)
                guard Int64(data.count) <= Self.maxReadableDocumentBytes else {
                    throw AIError.documentUnavailable(
                        "'\(file.name)' is larger than 256 KB. Paste the relevant excerpt into Summarize Text instead."
                    )
                }
                guard let text = String(data: data, encoding: .utf8) else {
                    throw AIError.documentUnavailable(
                        "'\(file.name)' is not a UTF-8 plain-text document."
                    )
                }
                return text
            }.value

            await execute(
                task: task,
                sourceLabel: "Document · \(file.name)",
                contextTitle: file.name,
                content: content
            )
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    func summarizeClipboardItem(_ item: ClipboardItem, task: AITaskKind = .summarize) async {
        guard isClipboardAssistanceEnabled else {
            lastErrorMessage = AIError.clipboardAssistanceDisabled.errorDescription
            return
        }

        let content: String
        if let text = item.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            content = text
        } else if !item.filePaths.isEmpty {
            content = item.filePaths.joined(separator: "\n")
        } else {
            lastErrorMessage = AIError.emptyInput.errorDescription
            return
        }

        await execute(
            task: task,
            sourceLabel: "Clipboard · \(item.kind.title)",
            contextTitle: nil,
            content: content
        )
    }

    func cancelGeneration() {
        guard let generationTask else { return }
        generationTask.cancel()
        self.generationTask = nil
        isGenerating = false
        lastErrorMessage = AIError.cancelled.errorDescription
    }

    // MARK: - Core execution

    private func execute(
        task: AITaskKind,
        sourceLabel: String,
        contextTitle: String?,
        content: String
    ) async {
        guard !isGenerating else { return }
        lastErrorMessage = nil

        do {
            let baseURL = try OllamaAdapter.validatedLocalBaseURL(from: baseURLString)

            guard let model = selectedModel?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !model.isEmpty else {
                throw AIError.noModelSelected
            }

            if !models.isEmpty, !models.contains(where: { $0.name == model }) {
                throw AIError.modelUnavailable(model)
            }

            let prepared = try AIPromptBuilder.build(
                task: task,
                content: content,
                contextTitle: contextTitle
            )

            isGenerating = true
            let startedAt = clock()
            let timeout = timeoutSeconds
            let adapter = self.adapter

            let runningTask = Task<String, Error> {
                try await adapter.generate(
                    baseURL: baseURL,
                    model: model,
                    systemPrompt: prepared.systemPrompt,
                    prompt: prepared.userPrompt,
                    timeout: timeout
                )
            }
            generationTask = runningTask

            let output = try await runningTask.value
            generationTask = nil
            isGenerating = false

            let finishedAt = clock()
            let duration = max(0, finishedAt.timeIntervalSince(startedAt))
            lastResult = AIResponse(
                model: model,
                taskKind: task,
                sourceLabel: sourceLabel,
                output: output,
                durationSeconds: duration,
                createdAt: finishedAt
            )

            logger.info(
                "Completed local AI task.",
                metadata: [
                    "model": model,
                    "task": task.rawValue,
                    "durationMs": "\(Int(duration * 1000))"
                ]
            )
        } catch is CancellationError {
            generationTask = nil
            isGenerating = false
            lastErrorMessage = AIError.cancelled.errorDescription
            logger.notice(
                "Local AI task was cancelled.",
                metadata: ["task": task.rawValue]
            )
        } catch {
            generationTask = nil
            isGenerating = false
            lastErrorMessage = error.localizedDescription
            logger.notice(
                "Local AI task did not complete.",
                metadata: ["task": task.rawValue, "error": error.localizedDescription]
            )
        }
    }
}
