import AppKit
import SwiftUI

struct AIView: View {
    let environment: AppEnvironment

    @State private var mode: AIWorkspaceMode = .text
    @State private var customText = ""
    @State private var customTask: AITaskKind = .summarize
    @State private var selectedNoteID: UUID?
    @State private var loadedNote: Note?
    @State private var noteTask: AITaskKind = .summarize
    @State private var selectedFilePath: String?
    @State private var selectedClipboardID: UUID?
    @State private var didCopyResult = false

    private var aiService: AIService? {
        environment.aiService
    }

    var body: some View {
        Group {
            if let aiService {
                content(aiService)
                    .toolbar {
                        toolbar(aiService)
                    }
                    .task {
                        if case .unknown = aiService.runtimeStatus {
                            await aiService.refreshStatusAndModels()
                        }
                    }
            } else {
                ContentUnavailableView {
                    Label("AI is not ready", systemImage: "sparkles")
                } description: {
                    Text("The AI module is still initializing.")
                }
            }
        }
        .navigationTitle("AI")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Main Content

    @ViewBuilder
    private func content(_ service: AIService) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.contentSpacing) {
                runtimeHeader(service)

                if case .unavailable(let detail) = service.runtimeStatus {
                    offlineBanner(detail: detail, service: service)
                }

                modePicker

                workspaceCard(service)

                if let error = service.lastErrorMessage {
                    errorBanner(error, service: service)
                }

                if service.isGenerating {
                    generatingBanner(service)
                } else if let result = service.lastResult {
                    resultCard(result)
                }
            }
            .padding(Theme.contentPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func runtimeHeader(_ service: AIService) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.title2)
                    .foregroundStyle(service.runtimeStatus.isAvailable ? .green : .secondary)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Local Ollama Runtime")
                        .font(.headline)

                    Text(service.runtimeStatus.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if !service.models.isEmpty {
                    Picker("Model", selection: Binding(
                        get: { service.selectedModel ?? "" },
                        set: { service.selectModel($0) }
                    )) {
                        ForEach(service.models) { model in
                            Text(model.summaryLabel).tag(model.name)
                        }
                    }
                    .frame(maxWidth: 340)
                } else {
                    Text("No models loaded")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button {
                    Task { await service.refreshStatusAndModels() }
                } label: {
                    Label(service.isRefreshing ? "Checking…" : "Check Models", systemImage: "arrow.clockwise")
                }
                .disabled(service.isRefreshing || service.isGenerating)
            }

            Text("Local-first AI: content is only sent to your local Ollama runtime when you click Run.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(Theme.cardPadding)
        .background(
            .quaternary.opacity(0.35),
            in: RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
        )
    }

    private func offlineBanner(detail: String, service: AIService) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Ollama is currently unavailable", systemImage: "bolt.slash")
                .font(.headline)
                .foregroundStyle(.orange)

            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)

            Text("Core Nexora features continue working normally. Start Ollama (`ollama serve`) or verify your models with `ollama list`, then click Check Models.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.orange.opacity(0.1),
            in: RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
        )
    }

    private var modePicker: some View {
        Picker("Assistant Mode", selection: $mode) {
            ForEach(AIWorkspaceMode.allCases) { item in
                Label(item.title, systemImage: item.systemImage).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    @ViewBuilder
    private func workspaceCard(_ service: AIService) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            switch mode {
            case .text:
                textModeView(service)
            case .notes:
                notesModeView(service)
            case .documents:
                documentsModeView(service)
            case .clipboard:
                clipboardModeView(service)
            }
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            .quaternary.opacity(0.35),
            in: RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
        )
    }

    // MARK: - Modes

    private func textModeView(_ service: AIService) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Text Assistance")
                    .font(.headline)
                Spacer()
                Picker("Task", selection: $customTask) {
                    ForEach([AITaskKind.summarize, .keyPoints, .actionItems, .polishDraft], id: \.self) { task in
                        Text(task.title).tag(task)
                    }
                }
                .labelsHidden()
                .frame(width: 160)
            }

            TextEditor(text: $customText)
                .font(.body)
                .frame(minHeight: 150)
                .padding(6)
                .background(
                    .background,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )

            HStack {
                Text("\(customText.count) / \(AIPromptBuilder.maxInputCharacters) characters")
                    .font(.caption)
                    .foregroundStyle(customText.count > AIPromptBuilder.maxInputCharacters ? .red : .secondary)

                Spacer()

                runButton(
                    title: "Run with \(service.selectedModel ?? "Model")",
                    disabled: service.isGenerating || customText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    await service.summarizeCustomText(customText, task: customTask)
                }
            }
        }
    }

    @ViewBuilder
    private func notesModeView(_ service: AIService) -> some View {
        let notes = environment.notesService?.notes ?? []
        if notes.isEmpty {
            ContentUnavailableView {
                Label("No cached notes", systemImage: "note.text")
            } description: {
                Text("Sync Apple Notes in the Notes tab first to select a note for local AI assistance.")
            }
        } else {
            let selectedSummary = notes.first { $0.id == selectedNoteID } ?? notes.first
            let selectedNote = (loadedNote?.id == selectedSummary?.id) ? loadedNote : nil

            VStack(alignment: .leading, spacing: 12) {
                Color.clear
                    .frame(height: 0)
                    .task(id: selectedSummary?.id) {
                        guard let id = selectedSummary?.id,
                              let notesService = environment.notesService else {
                            loadedNote = nil
                            return
                        }
                        loadedNote = await notesService.note(id: id)
                    }

                Text("Notes Assistance (Read-Only)")
                    .font(.headline)

                HStack {
                    Picker("Note", selection: Binding(
                        get: { selectedSummary?.id ?? notes.first?.id ?? UUID() },
                        set: { selectedNoteID = $0 }
                    )) {
                        ForEach(notes) { note in
                            Text(note.title.isEmpty ? "Untitled Note" : note.title).tag(note.id)
                        }
                    }

                    Picker("Task", selection: $noteTask) {
                        ForEach([AITaskKind.summarize, .keyPoints, .actionItems, .polishDraft], id: \.self) { task in
                            Text(task.title).tag(task)
                        }
                    }
                    .frame(width: 150)
                }

                if let note = selectedNote {
                    Text(note.plainText.isEmpty ? "Empty note" : note.plainText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    HStack {
                        Text("Apple Notes is never modified automatically.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        runButton(
                            title: "Analyze Selected Note",
                            disabled: service.isGenerating || note.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ) {
                            await service.assistNote(note, task: noteTask)
                        }
                    }
                } else if selectedSummary != nil {
                    ProgressView("Loading note…")
                        .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder
    private func documentsModeView(_ service: AIService) -> some View {
        let candidateFiles = (environment.filesService?.files ?? []).filter { !$0.isDirectory }
        if candidateFiles.isEmpty {
            ContentUnavailableView {
                Label("No indexed files", systemImage: "doc.text")
            } description: {
                Text("Choose and index your Google Drive folder in Files to analyze local plain-text documents.")
            }
        } else {
            let selectedFile = candidateFiles.first { $0.relativePath == selectedFilePath } ?? candidateFiles.first

            VStack(alignment: .leading, spacing: 12) {
                Text("Document Assistance")
                    .font(.headline)

                Picker("Document", selection: Binding(
                    get: { selectedFile?.relativePath ?? candidateFiles.first?.relativePath ?? "" },
                    set: { selectedFilePath = $0 }
                )) {
                    ForEach(candidateFiles.prefix(200)) { file in
                        let title = file.name + " (" + file.availability.title + ")"
                        Text(title)
                            .tag(file.relativePath)
                    }
                }

                if let file = selectedFile {
                    HStack(spacing: 16) {
                        Label(file.relativePath, systemImage: "folder")
                        Label(file.availability.title, systemImage: "icloud")
                        Label(ByteCountFormatter.string(fromByteCount: file.byteSize, countStyle: .file), systemImage: "doc")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    HStack {
                        Text("Reads local UTF-8 text files up to 256 KB only when you click Analyze.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        runButton(
                            title: "Analyze Document",
                            disabled: service.isGenerating
                        ) {
                            await service.assistFile(
                                file,
                                rootURL: environment.filesService?.rootURL,
                                task: .explainDocument
                            )
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func clipboardModeView(_ service: AIService) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(
                "Enable explicit clipboard assistance (opt-in)",
                isOn: Binding(
                    get: { service.isClipboardAssistanceEnabled },
                    set: { service.setClipboardAssistanceEnabled($0) }
                )
            )

            Text("Nexora never sends clipboard history to AI automatically. When enabled, you can manually select a single text or URL item below to summarize locally.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if service.isClipboardAssistanceEnabled {
                let textItems = (environment.clipboardService?.items ?? []).filter { item in
                    if let text = item.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        return true
                    }
                    return !item.filePaths.isEmpty
                }

                if textItems.isEmpty {
                    Text("No text or link clipboard items available.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    let selectedItem = textItems.first { $0.id == selectedClipboardID } ?? textItems.first

                    Picker("Clipboard Item", selection: Binding(
                        get: { selectedItem?.id ?? textItems.first?.id ?? UUID() },
                        set: { selectedClipboardID = $0 }
                    )) {
                        ForEach(textItems.prefix(100)) { item in
                            let preview = (item.text ?? item.filePaths.joined(separator: ", "))
                                .replacingOccurrences(of: "\n", with: " ")
                                .prefix(60)
                            Text("[\(item.kind.title)] \(preview)").tag(item.id)
                        }
                    }

                    if let item = selectedItem {
                        HStack {
                            Spacer()
                            runButton(
                                title: "Summarize Clipboard Item",
                                disabled: service.isGenerating
                            ) {
                                await service.summarizeClipboardItem(item)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Result & Status

    private func runButton(
        title: String,
        disabled: Bool,
        action: @escaping () async -> Void
    ) -> some View {
        Button(title) {
            didCopyResult = false
            Task { await action() }
        }
        .buttonStyle(.borderedProminent)
        .disabled(disabled)
    }

    private func generatingBanner(_ service: AIService) -> some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text("Running local inference with \(service.selectedModel ?? "selected model")…")
                .font(.callout)
            Spacer()
            Button("Cancel") {
                service.cancelGeneration()
            }
            .buttonStyle(.bordered)
        }
        .padding(Theme.cardPadding)
        .background(
            .quaternary.opacity(0.35),
            in: RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
        )
    }

    private func errorBanner(_ message: String, service: AIService) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Dismiss") {
                service.clearError()
            }
            .buttonStyle(.borderless)
        }
        .padding(Theme.cardPadding)
        .background(
            Color.red.opacity(0.1),
            in: RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
        )
    }

    private func resultCard(_ result: AIResponse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("\(result.taskKind.title) · \(result.sourceLabel)", systemImage: "sparkles")
                    .font(.headline)
                Spacer()
                Text("Model: \(result.model) · \(String(format: "%.1fs", result.durationSeconds))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(didCopyResult ? "Copied" : "Copy") {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(result.output, forType: .string)
                    didCopyResult = true
                }
                .buttonStyle(.bordered)
            }

            Text(result.output)
                .font(.body)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .padding(Theme.cardPadding)
        .background(
            .quaternary.opacity(0.35),
            in: RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
        )
    }

    @ToolbarContentBuilder
    private func toolbar(_ service: AIService) -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                Task { await service.refreshStatusAndModels() }
            } label: {
                Label("Refresh Models", systemImage: "arrow.clockwise")
            }
            .disabled(service.isRefreshing || service.isGenerating)
            .help("Query local Ollama models (ollama list)")

            if service.lastResult != nil {
                Button {
                    service.clearResult()
                } label: {
                    Label("Clear Output", systemImage: "trash")
                }
            }
        }
    }
}
