import Foundation

struct OllamaModel: Identifiable, Equatable, Hashable, Sendable {
    let name: String
    let sizeBytes: Int64
    let modifiedAt: Date?
    let digest: String?
    let family: String?
    let parameterSize: String?
    let quantizationLevel: String?

    var id: String { name }

    var formattedSize: String {
        guard sizeBytes > 0 else { return "Unknown size" }
        return ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }

    var summaryLabel: String {
        var parts = [name]
        if let parameterSize, !parameterSize.isEmpty {
            parts.append(parameterSize)
        }
        if sizeBytes > 0 {
            parts.append(formattedSize)
        }
        return parts.joined(separator: " · ")
    }
}

enum AIRuntimeStatus: Equatable, Sendable {
    case unknown
    case checking
    case available(version: String?, modelCount: Int)
    case unavailable(String)

    var label: String {
        switch self {
        case .unknown:
            return "Not checked"
        case .checking:
            return "Checking…"
        case .available(let version, let modelCount):
            let versionText = version.map { "v\($0)" } ?? "Connected"
            return "Ready · \(versionText) · \(modelCount) model(s)"
        case .unavailable:
            return "Offline"
        }
    }

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }
}

enum AIWorkspaceMode: String, CaseIterable, Identifiable, Sendable {
    case text
    case notes
    case documents
    case clipboard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .text: return "Summarize Text"
        case .notes: return "Notes"
        case .documents: return "Documents"
        case .clipboard: return "Clipboard"
        }
    }

    var systemImage: String {
        switch self {
        case .text: return "text.alignleft"
        case .notes: return "note.text"
        case .documents: return "doc.text"
        case .clipboard: return "doc.on.clipboard"
        }
    }
}

enum AITaskKind: String, CaseIterable, Identifiable, Sendable {
    case summarize
    case keyPoints
    case actionItems
    case polishDraft
    case explainDocument

    var id: String { rawValue }

    var title: String {
        switch self {
        case .summarize: return "Summarize"
        case .keyPoints: return "Key Points"
        case .actionItems: return "Action Items"
        case .polishDraft: return "Polish Draft"
        case .explainDocument: return "Document Summary"
        }
    }
}

struct AIResponse: Equatable, Sendable {
    let model: String
    let taskKind: AITaskKind
    let sourceLabel: String
    let output: String
    let durationSeconds: TimeInterval
    let createdAt: Date
}

enum AIError: LocalizedError, Equatable {
    case invalidEndpoint(String)
    case ollamaUnavailable(String)
    case noModelSelected
    case modelUnavailable(String)
    case emptyInput
    case inputTooLarge(actual: Int, limit: Int)
    case clipboardAssistanceDisabled
    case documentUnavailable(String)
    case timeout
    case cancelled
    case inferenceFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let message):
            return message
        case .ollamaUnavailable(let detail):
            return "Ollama is unavailable (\(detail)). Start Ollama locally (for example, run `ollama serve` or open the Ollama app) and refresh."
        case .noModelSelected:
            return "Select a local Ollama model first. Nexora never hardcodes a model."
        case .modelUnavailable(let model):
            return "Model '\(model)' is not installed in Ollama. Run `ollama list` or refresh models to pick an available model."
        case .emptyInput:
            return "Provide or select non-empty text before running AI assistance."
        case .inputTooLarge(let actual, let limit):
            return "Input is too large (\(actual) characters). Limit is \(limit) characters so local inference stays responsive."
        case .clipboardAssistanceDisabled:
            return "Clipboard AI assistance is opt-in and currently disabled. Enable it explicitly when you want to summarize a selected clipboard item."
        case .documentUnavailable(let reason):
            return reason
        case .timeout:
            return "The local Ollama request timed out. Try shorter input, increase the timeout in Settings, or choose a smaller model."
        case .cancelled:
            return "AI inference was cancelled."
        case .inferenceFailed(let detail):
            return "Local AI inference failed: \(detail)"
        }
    }
}
