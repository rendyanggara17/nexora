import Foundation

struct PreparedAIPrompt: Equatable, Sendable {
    let systemPrompt: String
    let userPrompt: String
}

/// Builds bounded, task-specific prompts for local Ollama inference.
enum AIPromptBuilder {
    static let maxInputCharacters = 24_000

    static func build(
        task: AITaskKind,
        content: String,
        contextTitle: String? = nil
    ) throws -> PreparedAIPrompt {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AIError.emptyInput
        }

        if trimmed.count > maxInputCharacters {
            throw AIError.inputTooLarge(actual: trimmed.count, limit: maxInputCharacters)
        }

        let systemPrompt = """
        You are Nexora's local, privacy-preserving assistant running on the user's Mac.
        Only use the content explicitly provided in the user prompt. Be concise, accurate, and do not invent facts.
        """

        let titleHeader: String
        if let contextTitle, !contextTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            titleHeader = "Title: \(contextTitle)\n\n"
        } else {
            titleHeader = ""
        }

        let instruction: String
        switch task {
        case .summarize:
            instruction = "Provide a clear, concise summary of the following content."
        case .keyPoints:
            instruction = "Extract the most important key points as a concise bulleted list."
        case .actionItems:
            instruction = "Identify concrete action items, next steps, or open questions as a bulleted list. If none exist, say so clearly."
        case .polishDraft:
            instruction = "Improve clarity, grammar, and structure while preserving the original meaning and tone. Return only the revised draft."
        case .explainDocument:
            instruction = "Summarize what this document contains, its main topics, and any notable details or tasks."
        }

        let userPrompt = """
        \(instruction)

        \(titleHeader)Content:
        \"\"\"
        \(trimmed)
        \"\"\"
        """

        return PreparedAIPrompt(systemPrompt: systemPrompt, userPrompt: userPrompt)
    }
}
