import SwiftUI

struct NoteEditorView: View {
    private enum DisplayMode: String, CaseIterable, Identifiable {
        case edit = "Edit"
        case preview = "Preview"

        var id: String { rawValue }
    }

    let note: Note
    let isSaving: Bool
    let onSave: (Note, String, String) -> Void
    let onRefresh: (Note) -> Void
    let onResolve: (Note, Bool) -> Void

    @State private var title: String
    @State private var bodyText: String
    @State private var isShowingSourceVersion = false
    @State private var displayMode: DisplayMode = .edit

    init(
        note: Note,
        isSaving: Bool,
        onSave: @escaping (Note, String, String) -> Void,
        onRefresh: @escaping (Note) -> Void,
        onResolve: @escaping (Note, Bool) -> Void
    ) {
        self.note = note
        self.isSaving = isSaving
        self.onSave = onSave
        self.onRefresh = onRefresh
        self.onResolve = onResolve
        _title = State(initialValue: note.title)
        _bodyText = State(initialValue: note.plainText)
    }

    var body: some View {
        VStack(spacing: 0) {
            if note.syncStatus.needsAttention || note.syncStatus == .localModified {
                statusBanner
                Divider()
            }

            editor
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: note.sourceModifiedAt) { _, _ in
            title = note.title
            bodyText = note.plainText
        }
    }

    private var isDirty: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
            != note.title.trimmingCharacters(in: .whitespacesAndNewlines)
            || bodyText != note.plainText
    }

    private var isBodyDirty: Bool {
        bodyText != note.plainText
    }

    /// Draft previews fall back to escaped plain text so the pane never shows
    /// stale rich content while the editor has unsaved body changes.
    private var previewHTML: String {
        if isBodyDirty {
            return NoteContentTransformer.html(fromPlainText: bodyText)
        }

        if note.contentHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return NoteContentTransformer.html(fromPlainText: bodyText)
        }

        return note.contentHTML
    }

    private var previewIsEmpty: Bool {
        previewHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasConflict: Bool {
        note.syncStatus == .conflict
    }

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                if displayMode == .edit {
                    TextField("Title", text: $title)
                        .textFieldStyle(.plain)
                        .font(.title2.weight(.semibold))
                } else {
                    Text(trimmedTitle.isEmpty ? "Untitled" : title)
                        .font(.title2.weight(.semibold))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 12)

                Picker("Display", selection: $displayMode) {
                    ForEach(DisplayMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 150)
            }

            HStack(spacing: 8) {
                Label(note.displayFolder, systemImage: "folder")
                Text("·")
                Text("Edited \(note.modifiedDescription)")

                if let synced = note.lastSyncedDescription {
                    Text("·")
                    Text("Synced \(synced)")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Divider()

            if displayMode == .edit {
                TextEditor(text: $bodyText)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                preview
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isBodyDirty {
                Label(
                    "Showing your plain-text draft. Save to keep Apple Notes formatting.",
                    systemImage: "pencil"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }

            if previewIsEmpty {
                ContentUnavailableView {
                    Label("Empty note", systemImage: "note.text")
                } description: {
                    Text("This note has no content to preview.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                NoteHTMLPreview(contentHTML: previewHTML, title: note.title)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(.quaternary, lineWidth: 1)
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if isSaving {
                ProgressView()
                    .controlSize(.small)
            }

            if isDirty {
                Label("Unsaved changes", systemImage: "pencil")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if note.syncStatus == .synced {
                Label("Saved in Apple Notes", systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                onRefresh(note)
            } label: {
                Label("Reload from Apple Notes", systemImage: "arrow.down.circle")
            }
            .disabled(isSaving || isDirty || hasConflict)
            .help(hasConflict ? "Resolve the conflict before reloading." : "Discard local edits and reload from Apple Notes")

            Button {
                onSave(note, title, bodyText)
            } label: {
                Label("Save", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
            .disabled(isSaving || !isDirty || hasConflict || trimmedTitle.isEmpty)
            .help(hasConflict ? "Resolve the conflict first." : "Write your changes to Apple Notes")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var statusBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: note.statusSystemImage)
                    .foregroundStyle(note.statusColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(note.syncStatus.title)
                        .font(.callout.weight(.semibold))

                    if let message = note.lastErrorMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 0)
            }

            if note.syncStatus == .conflict, note.remotePlainText != nil {
                HStack(spacing: 10) {
                    Button("Keep My Version") {
                        var edited = note
                        edited.title = trimmedTitle
                        edited.plainText = bodyText
                        onResolve(edited, true)
                    }
                    .disabled(isSaving || trimmedTitle.isEmpty)

                    Button("Use Apple Notes Version") {
                        onResolve(note, false)
                    }
                    .disabled(isSaving)

                    Spacer(minLength: 0)

                    Button(isShowingSourceVersion ? "Hide Apple Notes Version" : "Show Apple Notes Version") {
                        isShowingSourceVersion.toggle()
                    }
                    .buttonStyle(.link)
                }
                .controlSize(.small)

                if isShowingSourceVersion {
                    if let remoteHTML = note.remoteContentHTML,
                       !remoteHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        NoteHTMLPreview(
                            contentHTML: remoteHTML,
                            title: note.remoteTitle ?? note.title
                        )
                            .frame(height: 200)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(.quaternary, lineWidth: 1)
                            }
                    } else {
                        ScrollView {
                            Text(note.remotePlainText ?? "")
                                .font(.callout)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 140)
                        .padding(10)
                        .background(
                            .quaternary.opacity(0.4),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(note.statusColor.opacity(0.08))
    }
}
