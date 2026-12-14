import SwiftUI

struct FilesView: View {
    let environment: AppEnvironment

    @State private var selection: IndexedFile.ID?
    @State private var searchText = ""

    private var service: FilesService? {
        environment.filesService
    }

    var body: some View {
        Group {
            if let service {
                content(service)
                    .searchable(text: $searchText, placement: .toolbar, prompt: "Search files")
                    .toolbar {
                        toolbar(service)
                    }
                    .alert("Files", isPresented: errorBinding(service)) {
                        Button("OK", role: .cancel) {}
                    } message: {
                        Text(service.lastErrorMessage ?? "")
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
                    Label("Files is not ready", systemImage: "folder")
                } description: {
                    Text("The Files module is still initializing.")
                }
            }
        }
        .navigationTitle("Files")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Content

    private func content(_ service: FilesService) -> some View {
        VStack(spacing: 0) {
            header(service)
            Divider()

            if service.isIndexing {
                indexingBar(service)
                Divider()
            }

            if !service.hasRoot {
                setupView(service)
            } else if service.files.isEmpty {
                emptyView(service)
            } else {
                HSplitView {
                    table(service)
                        .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)

                    detail(service)
                        .frame(minWidth: 280, idealWidth: 320, maxWidth: 380, maxHeight: .infinity)
                }
            }
        }
    }

    private func header(_ service: FilesService) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("Section", selection: sectionBinding(service)) {
                ForEach(FilesSection.allCases) { section in
                    Text(section.title).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if service.section == .overview {
                HStack(spacing: 18) {
                    statItem("Indexed", value: service.stats.total)
                    statItem("Files", value: service.stats.files)
                    statItem("Cloud", value: service.stats.cloudOnly)
                    statItem("Favorites", value: service.stats.favorites)

                    Spacer(minLength: 12)

                    Text("Last indexed: \(service.lastIndexedDescription)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text(service.rootDisplayPath ?? "No folder selected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)

                Spacer(minLength: 12)

                if service.isIndexing {
                    Text("Indexing…")
                        .font(.caption)
                        .foregroundStyle(.blue)
                }

                Menu {
                    ForEach(FileSizeFilter.allCases) { filter in
                        Button {
                            Task { await service.updateSizeFilter(filter) }
                        } label: {
                            if filter == service.sizeFilter {
                                Label(filter.title, systemImage: "checkmark")
                            } else {
                                Text(filter.title)
                            }
                        }
                    }
                } label: {
                    Label(
                        service.sizeFilter == .all ? "All sizes" : service.sizeFilter.title,
                        systemImage: "line.3.horizontal.decrease.circle"
                    )
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Filter shown files by size. Folders are always shown.")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func statItem(_ title: String, value: Int) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)

            Text("\(value)")
                .font(.callout.weight(.medium))
                .monospacedDigit()
        }
    }

    private func indexingBar(_ service: FilesService) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)

            Text(
                service.progress.isCancelling
                    ? "Cancelling indexing…"
                    : "Indexing metadata… \(service.progress.scannedCount) entries"
            )
            .font(.callout)

            Spacer()

            if !service.progress.isCancelling {
                Button("Cancel") {
                    service.cancelIndex()
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.blue.opacity(0.08))
    }

    private func table(_ service: FilesService) -> some View {
        Table(service.files, selection: $selection) {
            TableColumn("Name") { file in
                HStack(spacing: 7) {
                    Image(systemName: file.kind.systemImage)
                        .foregroundStyle(.secondary)
                        .frame(width: 16)

                    Text(file.name)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if file.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption2)
                            .foregroundStyle(.yellow)
                    }
                }
            }

            TableColumn("Type") { file in
                Text(file.kind.title)
                    .foregroundStyle(.secondary)
            }

            TableColumn("Size") { file in
                Text(file.sizeDescription)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            TableColumn("Location") { file in
                Text(file.location)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            TableColumn("Availability") { file in
                Label(file.availability.title, systemImage: file.availability.systemImage)
                    .foregroundStyle(file.availabilityColor)
            }

            TableColumn("Modified") { file in
                Text(file.modifiedDescription)
                    .foregroundStyle(.secondary)
            }
        }
        .contextMenu(forSelectionType: IndexedFile.ID.self) { ids in
            if let file = file(in: ids, service: service) {
                contextMenu(file, service: service)
            }
        } primaryAction: { ids in
            if let file = file(in: ids, service: service) {
                service.open(file)
            }
        }
    }

    @ViewBuilder
    private func contextMenu(_ file: IndexedFile, service: FilesService) -> some View {
        Button("Open") {
            service.open(file)
        }

        Button("Reveal in Finder") {
            service.reveal(file)
        }

        Button("Copy Path") {
            service.copyPath(file)
        }

        Divider()

        Button(file.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
            Task { await service.toggleFavorite(file) }
        }
    }

    private func detail(_ service: FilesService) -> some View {
        let file = selectedFile(service)

        return FileDetailView(
            file: file,
            url: file.flatMap(service.url(for:)),
            onOpen: { file in service.open(file) },
            onReveal: { file in service.reveal(file) },
            onCopyPath: { file in service.copyPath(file) },
            onToggleFavorite: { file in
                Task { await service.toggleFavorite(file) }
            }
        )
    }

    private func setupView(_ service: FilesService) -> some View {
        ContentUnavailableView {
            Label("Connect a Google Drive folder", systemImage: "folder.badge.plus")
        } description: {
            Text(
                "Choose the folder Nexora should index. Google Drive for desktop remains responsible for syncing files; Nexora only stores a local metadata catalog."
            )
        } actions: {
            Button("Choose Folder…") {
                service.chooseRoot()
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyView(_ service: FilesService) -> some View {
        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isFiltering = service.sizeFilter != .all

        return ContentUnavailableView {
            Label(
                isSearching
                    ? "No matches"
                    : (isFiltering ? "No files match this size filter" : service.section.emptyTitle),
                systemImage: isSearching
                    ? "magnifyingglass"
                    : (isFiltering ? "line.3.horizontal.decrease.circle" : "folder")
            )
        } description: {
            if isSearching {
                Text(isFiltering ? "Try a different search term or show all sizes." : "Try a different search term.")
            } else if isFiltering {
                Text("Increase the minimum size or show all sizes. Folders are always included.")
            } else {
                Text(service.section.emptyDescription)
            }
        } actions: {
            if isFiltering {
                Button("Show All Sizes") {
                    Task {
                        await service.updateSizeFilter(.all)
                    }
                }
                .buttonStyle(.borderedProminent)
            } else if !isSearching, !service.isIndexing {
                Button("Index Now") {
                    service.refreshIndex()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder
    private func toolbar(_ service: FilesService) -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                service.chooseRoot()
            } label: {
                Label("Choose Folder", systemImage: "folder.badge.plus")
            }
            .help("Choose the folder to index")

            Button {
                service.refreshIndex()
            } label: {
                Label("Index Now", systemImage: "arrow.clockwise")
            }
            .disabled(!service.hasRoot || service.isIndexing)
            .help("Re-scan the selected folder")
        }
    }

    // MARK: - Helpers

    private func sectionBinding(_ service: FilesService) -> Binding<FilesSection> {
        Binding(
            get: { service.section },
            set: { service.select($0) }
        )
    }

    private func selectedFile(_ service: FilesService) -> IndexedFile? {
        guard let selection else { return nil }
        return service.files.first { $0.id == selection }
    }

    private func file(in ids: Set<IndexedFile.ID>, service: FilesService) -> IndexedFile? {
        guard let id = ids.first else { return nil }
        return service.files.first { $0.id == id }
    }

    private func errorBinding(_ service: FilesService) -> Binding<Bool> {
        Binding(
            get: { service.lastErrorMessage != nil },
            set: { newValue in
                if !newValue {
                    service.clearError()
                }
            }
        )
    }
}
