import SwiftUI

struct ClipboardView: View {
    let environment: AppEnvironment

    @State private var selection: ClipboardItem.ID?
    @State private var searchText = ""
    @State private var isConfirmingClear = false
    @State private var copiedItemID: ClipboardItem.ID?
    @State private var errorMessage: String?

    private var service: ClipboardService? {
        environment.clipboardService
    }

    var body: some View {
        Group {
            if let service {
                content(service)
                    .toolbar {
                        toolbar(service)
                    }
                    .confirmationDialog(
                        "Clear clipboard history?",
                        isPresented: $isConfirmingClear
                    ) {
                        Button("Clear History", role: .destructive) {
                            Task {
                                await service.clearHistory()
                                selection = nil
                            }
                        }
                    } message: {
                        Text("Pinned items are removed too. This cannot be undone.")
                    }
                    .alert("Clip", isPresented: errorBinding) {
                        Button("OK", role: .cancel) {}
                    } message: {
                        Text(errorMessage ?? "")
                    }
            } else {
                ContentUnavailableView {
                    Label("Clip is not ready", systemImage: "doc.on.clipboard")
                } description: {
                    Text("The clipboard module is still initializing.")
                }
            }
        }
        .navigationTitle("Clip")
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search clipboard history")
        .task(id: searchText) {
            guard let service else { return }

            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }

            await service.updateSearch(searchText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder
    private func toolbar(_ service: ClipboardService) -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                service.togglePause()
            } label: {
                Label(
                    service.isPaused ? "Resume Capture" : "Pause Capture",
                    systemImage: service.isPaused ? "play.fill" : "pause.fill"
                )
            }
            .help(service.isPaused ? "Resume capturing clipboard items" : "Stop capturing clipboard items")

            Button(role: .destructive) {
                isConfirmingClear = true
            } label: {
                Label("Clear History", systemImage: "trash")
            }
            .disabled(service.items.isEmpty)
            .help("Delete all clipboard history")
        }
    }

    @ViewBuilder
    private func content(_ service: ClipboardService) -> some View {
        VStack(spacing: 0) {
            if service.isPaused {
                pauseBanner
            }

            if service.items.isEmpty {
                emptyState(service)
            } else {
                HSplitView {
                    historyList(service)
                    preview(service)
                }
            }
        }
    }

    private func historyList(_ service: ClipboardService) -> some View {
        List(selection: $selection) {
            ForEach(service.items) { item in
                ClipboardRowView(item: item)
                    .tag(item.id)
                    .contextMenu {
                        Button("Copy") {
                            copy(item, service: service)
                        }

                        Button(item.isPinned ? "Unpin" : "Pin") {
                            Task { await service.togglePin(item) }
                        }

                        Divider()

                        Button("Delete", role: .destructive) {
                            if selection == item.id {
                                selection = nil
                            }
                            Task { await service.delete(item) }
                        }
                    }
            }
        }
        .listStyle(.inset)
        .frame(minWidth: 340, idealWidth: 400, maxWidth: 520)
    }

    private func preview(_ service: ClipboardService) -> some View {
        let selected = service.items.first { $0.id == selection }

        return ClipboardPreviewView(
            item: selected,
            attachmentURL: selected.flatMap { service.attachmentURL(for: $0) },
            isCopied: selected?.id == copiedItemID,
            onCopy: { item in copy(item, service: service) },
            onTogglePin: { item in
                Task { await service.togglePin(item) }
            },
            onDelete: { item in
                if selection == item.id {
                    selection = nil
                }
                Task { await service.delete(item) }
            }
        )
        .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyState(_ service: ClipboardService) -> some View {
        ContentUnavailableView {
            Label(
                searchText.isEmpty ? "No clipboard history yet" : "No matches",
                systemImage: searchText.isEmpty ? "doc.on.clipboard" : "magnifyingglass"
            )
        } description: {
            Text(
                searchText.isEmpty
                    ? "Copy text, links, images, files, or colors and they will appear here."
                    : "Try a different search term."
            )
        } actions: {
            if searchText.isEmpty {
                Text(service.isPaused ? "Capture is paused." : "Monitoring is active.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pauseBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "pause.circle.fill")
                .foregroundStyle(.orange)

            Text("Clipboard capture is paused.")
                .font(.callout)

            Spacer()

            Button("Resume") {
                service?.setPaused(false)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.orange.opacity(0.12))
    }

    private func copy(_ item: ClipboardItem, service: ClipboardService) {
        Task {
            await service.copyToPasteboard(item)

            if let message = service.lastErrorMessage {
                errorMessage = message
                return
            }

            copiedItemID = item.id
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if copiedItemID == item.id {
                copiedItemID = nil
            }
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { newValue in
                if !newValue {
                    errorMessage = nil
                }
            }
        )
    }
}
