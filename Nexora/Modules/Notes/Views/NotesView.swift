import SwiftUI

struct NotesView: View {
    let environment: AppEnvironment

    @State private var selection: Note.ID?
    @State private var searchText = ""
    @State private var isCreating = false
    @AppStorage(ConfigurationManager.notesAutoSyncIntervalDefaultsKey)
    private var autoSyncIntervalSeconds = NotesAutoSyncInterval.fiveMinutes.rawValue

    private var service: NotesService? {
        environment.notesService
    }

    private var autoSyncInterval: NotesAutoSyncInterval {
        NotesAutoSyncInterval(rawValue: autoSyncIntervalSeconds) ?? .fiveMinutes
    }

    var body: some View {
        Group {
            if let service {
                content(service)
                    .searchable(text: $searchText, placement: .toolbar, prompt: "Search notes")
                    .toolbar {
                        toolbar(service)
                    }
                    .alert("Notes", isPresented: errorBinding(service)) {
                        Button("OK", role: .cancel) {}
                    } message: {
                        Text(service.lastErrorMessage ?? "")
                    }
                    .sheet(isPresented: $isCreating) {
                        NewNoteSheet(service: service, isPresented: $isCreating)
                    }
                    .task {
                        await service.start()
                    }
                    .task(id: searchText) {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        guard !Task.isCancelled else { return }
                        await service.updateSearch(searchText)
                    }
            } else {
                ContentUnavailableView {
                    Label("Notes is not ready", systemImage: "note.text")
                } description: {
                    Text("The Notes module is still initializing.")
                }
            }
        }
        .navigationTitle("Notes")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: autoSyncIntervalSeconds) { _, _ in
            service?.startAutoSync(every: autoSyncInterval)
        }
    }

    // MARK: - Content

    private func content(_ service: NotesService) -> some View {
        VStack(spacing: 0) {
            header(service)
            Divider()
            staleCacheBanner(service)

            if service.permissionDenied {
                permissionView(service)
            } else if service.notes.isEmpty {
                emptyView(service)
            } else {
                HSplitView {
                    list(service)
                        .frame(minWidth: 280, idealWidth: 320, maxWidth: 420, maxHeight: .infinity)

                    detail(service)
                        .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func header(_ service: NotesService) -> some View {
        HStack(spacing: 12) {
            Picker("Folder", selection: folderBinding(service)) {
                Text("All Notes").tag(String?.none)

                ForEach(service.folders) { folder in
                    Text(folder.displayName).tag(Optional(folder.id))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: 260, alignment: .leading)

            Spacer(minLength: 12)

            if service.isSyncing {
                ProgressView()
                    .controlSize(.small)
            }

            Text(statusText(service))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func statusText(_ service: NotesService) -> String {
        var text = "\(service.syncState.noteCount) cached · Last sync: \(service.lastSyncedDescription)"
        if autoSyncInterval != .off {
            text += " · Auto-refresh: \(autoSyncInterval.compactTitle)"
        }
        return text
    }

    /// Nexora only reads the local Apple Notes app and never syncs in the
    /// background. A visible hint avoids confusing a stale cache with broken
    /// iCloud sync.
    @ViewBuilder
    private func staleCacheBanner(_ service: NotesService) -> some View {
        if !service.notes.isEmpty,
           !service.permissionDenied,
           let lastSyncedAt = service.syncState.lastSyncedAt,
           Date().timeIntervalSince(lastSyncedAt) > 24 * 60 * 60 {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(.orange)

                Text(
                    "Showing Nexora's cache from \(service.lastSyncedDescription). Apple Notes may already have newer edits from iCloud."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Spacer(minLength: 8)

                Button("Sync Now") {
                    Task {
                        await service.sync()
                    }
                }
                .controlSize(.small)
                .disabled(service.isSyncing)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.orange.opacity(0.12))

            Divider()
        }
    }

    private func list(_ service: NotesService) -> some View {
        let sections = NoteTimeline.sections(from: service.notes)

        return List(selection: $selection) {
            ForEach(sections) { section in
                Section {
                    ForEach(section.notes) { note in
                        NoteRowView(note: note)
                            .tag(note.id)
                    }
                } header: {
                    Text(section.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .textCase(nil)
                }
            }
        }
        .listStyle(.inset)
        .onChange(of: selection) { _, newValue in
            Task {
                await service.select(newValue)
            }
        }
    }

    @ViewBuilder
    private func detail(_ service: NotesService) -> some View {
        if let note = service.selectedNote {
            NoteEditorView(
                note: note,
                isSaving: service.isSaving,
                onSave: { note, title, body in
                    Task {
                        _ = await service.save(note, title: title, body: body)
                    }
                },
                onRefresh: { note in
                    Task {
                        _ = await service.refreshFromSource(note)
                    }
                },
                onResolve: { note, keepLocal in
                    Task {
                        _ = await service.resolveConflict(note, keepLocal: keepLocal)
                    }
                }
            )
            .id(note.id)
        } else {
            ContentUnavailableView {
                Label("Select a note", systemImage: "note.text")
            } description: {
                Text("Choose a note to read or edit it. Changes are written back to Apple Notes when you save.")
            }
        }
    }

    private func permissionView(_ service: NotesService) -> some View {
        ContentUnavailableView {
            Label("Automation access is required", systemImage: "lock.shield")
        } description: {
            Text(
                "Nexora reads and updates Apple Notes through macOS Automation. Allow Nexora under Privacy & Security → Automation, then sync again. Nothing is uploaded."
            )
        } actions: {
            Button("Open System Settings") {
                service.openAutomationSettings()
            }
            .buttonStyle(.borderedProminent)

            Button("Try Again") {
                Task {
                    await service.sync()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyView(_ service: NotesService) -> some View {
        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return ContentUnavailableView {
            Label(
                isSearching ? "No matching notes" : "Bring Apple Notes into Nexora",
                systemImage: isSearching ? "magnifyingglass" : "note.text"
            )
        } description: {
            if isSearching {
                Text("Try a different search term or folder.")
            } else if service.syncState.lastSyncedAt != nil {
                Text("No notes are cached for this folder yet. Sync again to refresh the cache.")
            } else {
                Text(
                    "Nexora reads Apple Notes on this Mac with your permission, keeps a local searchable cache, and writes changes back only when you save. Nothing is uploaded."
                )
            }
        } actions: {
            if !isSearching {
                Button("Sync Apple Notes") {
                    Task {
                        await service.sync()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(service.isSyncing)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder
    private func toolbar(_ service: NotesService) -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                Task {
                    await service.sync()
                }
            } label: {
                Label("Sync Now", systemImage: "arrow.clockwise")
            }
            .disabled(service.isSyncing)
            .help("Read the latest notes from Apple Notes")

            Button {
                isCreating = true
            } label: {
                Label("New Note", systemImage: "square.and.pencil")
            }
            .disabled(service.isSyncing || service.isSaving)
            .help("Create a note in Apple Notes")
        }
    }

    // MARK: - Helpers

    private func folderBinding(_ service: NotesService) -> Binding<String?> {
        Binding(
            get: { service.selectedFolderID },
            set: { folderID in
                Task {
                    await service.selectFolder(folderID)
                }
            }
        )
    }

    private func errorBinding(_ service: NotesService) -> Binding<Bool> {
        Binding(
            get: { service.lastErrorMessage != nil && !service.permissionDenied && !isCreating },
            set: { newValue in
                if !newValue {
                    service.clearError()
                }
            }
        )
    }
}
