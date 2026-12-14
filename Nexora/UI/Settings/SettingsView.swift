import AppKit
import SwiftUI

struct SettingsView: View {
    let environment: AppEnvironment

    @State private var captureEnabled: Bool
    @State private var retentionHours: Int
    @State private var excludedBundleIDs: [String]
    @State private var lanEnabled: Bool
    @State private var lanPortText: String
    @State private var lanBindScope: LANBindScope
    @State private var lanBonjourEnabled: Bool
    @State private var mqttEnabled: Bool
    @State private var mqttPortText: String
    @State private var ollamaBaseURLText: String
    @State private var aiTimeoutSeconds: Double
    @State private var aiClipboardEnabled: Bool
    @State private var isConfirmingFilesClear = false
    @State private var isConfirmingNotesClear = false
    @State private var isConfirmingCertRegeneration = false
    @State private var shareRootDisplay: String?
    @State private var shareErrorMessage: String?
    @State private var shareEnabled: Bool
    @State private var shareRules: [ShareFolderRule] = []
    @State private var notesAutoSyncInterval: NotesAutoSyncInterval
    @State private var disabledModuleIdentifiers: Set<String>

    init(environment: AppEnvironment) {
        self.environment = environment

        let configuration = environment.configuration
        _captureEnabled = State(initialValue: configuration.isClipboardCaptureEnabled)
        _retentionHours = State(initialValue: configuration.clipboardRetentionHours)
        _excludedBundleIDs = State(initialValue: configuration.clipboardExcludedBundleIDs)
        _lanEnabled = State(initialValue: configuration.isLANServerEnabled)
        _lanPortText = State(initialValue: "\(configuration.lanServerPort)")
        _lanBindScope = State(initialValue: configuration.lanServerBindScope)
        _lanBonjourEnabled = State(initialValue: configuration.isLANBonjourEnabled)
        _mqttEnabled = State(initialValue: configuration.isMQTTBrokerEnabled)
        _mqttPortText = State(initialValue: "\(configuration.mqttBrokerPort)")
        _ollamaBaseURLText = State(initialValue: configuration.aiBaseURLString)
        _aiTimeoutSeconds = State(initialValue: configuration.aiRequestTimeoutSeconds)
        _aiClipboardEnabled = State(initialValue: configuration.isAIClipboardAssistanceEnabled)
        _shareRootDisplay = State(initialValue: configuration.shareRootDisplayPath)
        _shareEnabled = State(initialValue: configuration.isShareEnabled)
        _shareRules = State(initialValue: configuration.shareAccessPolicy.rules)
        _notesAutoSyncInterval = State(initialValue: configuration.notesAutoSyncInterval)
        _disabledModuleIdentifiers = State(initialValue: configuration.disabledModuleIdentifiers)
    }

    var body: some View {
        Form {
            Section("Modules") {
                ForEach(ModuleCatalog.descriptors.filter(\.canBeDisabled)) { descriptor in
                    Toggle(isOn: moduleBinding(for: descriptor)) {
                        Label(descriptor.title, systemImage: descriptor.systemImage)
                    }
                }

                Text("A disabled module is never started, so its services, timers, and memory stay off. Changes apply the next time Nexora starts: quit with ⌘Q and reopen the app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Clipboard") {
                Toggle("Capture clipboard activity", isOn: $captureEnabled)
                    .onChange(of: captureEnabled) { _, newValue in
                        environment.configuration.isClipboardCaptureEnabled = newValue
                    }

                LabeledContent("Unpinned retention") {
                    Stepper("\(retentionHours) h", value: $retentionHours, in: 1...720)
                        .onChange(of: retentionHours) { _, newValue in
                            environment.configuration.clipboardRetentionHours = newValue
                        }
                }

                Text("Pinned items are never removed by retention cleanup. Monitoring runs while Nexora is open.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Excluded Applications") {
                if excludedBundleIDs.isEmpty {
                    Text("No exclusions.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(excludedBundleIDs, id: \.self) { bundleID in
                        HStack {
                            Text(displayName(for: bundleID))
                            Spacer()
                            Button {
                                remove(bundleID)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove exclusion")
                        }
                    }
                }

                Menu("Add Running Application…") {
                    let candidates = availableApplications

                    if candidates.isEmpty {
                        Text("No eligible applications are running.")
                    } else {
                        ForEach(candidates, id: \.bundleID) { candidate in
                            Button(candidate.name) {
                                add(candidate.bundleID)
                            }
                        }
                    }
                }

                Text("Clipboard activity from these applications is ignored.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let files = environment.filesService {
                Section("Files") {
                    LabeledContent("Folder") {
                        Text(files.rootDisplayPath ?? "Not selected")
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }

                    HStack {
                        Button("Choose Folder…") {
                            files.chooseRoot()
                        }

                        Button("Index Now") {
                            files.refreshIndex()
                        }
                        .disabled(!files.hasRoot || files.isIndexing)

                        if files.isIndexing {
                            Button("Cancel") {
                                files.cancelIndex()
                            }
                        }
                    }

                    LabeledContent("Indexed items", value: "\(files.stats.total)")
                    LabeledContent("Last indexed", value: files.lastIndexedDescription)

                    Button("Clear Local Index", role: .destructive) {
                        isConfirmingFilesClear = true
                    }
                    .disabled(files.stats.total == 0 || files.isIndexing)

                    if let error = files.lastErrorMessage {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Text("Google Drive for desktop keeps files in sync. Nexora only stores a local metadata index; it never uploads or downloads file contents.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Google Drive API") {
                    Text("Cloud API access is not enabled in this build. Google Drive for desktop is the synchronization engine; OAuth and incremental Drive API indexing remain outstanding for Phase 3.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Shared Folder (LAN)") {
                LabeledContent("Status", value: shareEnabled ? "On" : "Off")

                LabeledContent("Folder") {
                    Text(shareEnabled ? sharedFolderDescription : "Sharing is off")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                HStack {
                    Button("Choose Folder…") {
                        chooseShareRoot()
                    }

                    Button("Use Files Folder") {
                        useFilesFolderForSharing()
                    }
                }

                if shareEnabled {
                    Button("Remove Shared Folder", role: .destructive) {
                        stopSharing()
                    }
                } else {
                    Text("Sharing is off. Choose a folder or use the Files folder to turn it back on.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let shareErrorMessage {
                    Text(shareErrorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                DisclosureGroup("Folder rules (\(shareRules.count))") {
                    if shareRules.isEmpty {
                        Text("No overrides. Every subfolder keeps the same access as the shared folder.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    ForEach($shareRules) { $rule in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(rule.displayPath)
                                    .font(.callout.monospaced())
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Button(role: .destructive) {
                                    removeShareRule(rule.id)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .help("Remove this folder rule")
                            }

                            Toggle("Read", isOn: $rule.canRead)
                            Toggle("Upload", isOn: $rule.canUpload)
                            Toggle("Rename & delete", isOn: $rule.canManage)
                        }
                        .padding(.vertical, 4)
                        .onChange(of: rule) { _, _ in
                            saveShareRules()
                        }
                    }

                    Button("Add Folder Rule…") {
                        addShareRule()
                    }

                    Text("A rule applies to the folder and everything inside it. The most specific rule wins; a folder without a rule keeps full access. Device capabilities still apply on top of these rules.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text("Paired devices with the Read files capability can browse and download this folder over HTTPS. Access is limited to private LAN addresses (10/8, 172.16/12, 192.168/16, link-local) and loopback; nothing is uploaded and no internet or mobile-data relay is used.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let notes = environment.notesService {
                Section("Notes") {
                    LabeledContent("Source", value: "Apple Notes")
                    LabeledContent("Cached notes", value: "\(notes.syncState.noteCount)")
                    LabeledContent("Last sync", value: notes.lastSyncedDescription)
                    LabeledContent("Automation access", value: notes.syncState.permission.title)

                    Picker("Auto-refresh", selection: $notesAutoSyncInterval) {
                        ForEach(NotesAutoSyncInterval.allCases) { interval in
                            Text(interval.title).tag(interval)
                        }
                    }
                    .onChange(of: notesAutoSyncInterval) { _, newValue in
                        environment.configuration.notesAutoSyncInterval = newValue
                        notes.startAutoSync(every: newValue)
                    }

                    HStack {
                        Button("Sync Now") {
                            Task {
                                await notes.sync()
                            }
                        }
                        .disabled(notes.isSyncing)

                        if notes.permissionDenied {
                            Button("Open Automation Settings…") {
                                notes.openAutomationSettings()
                            }
                        }
                    }

                    Button("Clear Local Cache", role: .destructive) {
                        isConfirmingNotesClear = true
                    }
                    .disabled(notes.syncState.noteCount == 0)

                    if let error = notes.lastErrorMessage {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Text("Nexora reads Apple Notes through macOS Automation when you sync or on the auto-refresh schedule. Auto-refresh stays idle until you have granted access and only runs while Apple Notes is open. Nexora writes only when you save, create a note, or resolve a conflict; Apple Notes remains the source of truth and nothing is uploaded.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Notes LAN Access") {
                    Text("Read-only access to cached notes is available over HTTPS when the LAN Server is enabled and a paired device has the Read notes capability. Full note editing in the PWA belongs to Phase 7.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let lanServer = environment.lanServerService {
                lanServerSection(lanServer)
            }

            if let iot = environment.iotService {
                mqttSection(iot)
            }

            if let ai = environment.aiService {
                aiSection(ai)
            }

            Section("About") {
                LabeledContent("Version", value: environment.appVersion)
                LabeledContent("Database", value: environment.databaseInfo?.fileName ?? "—")
                LabeledContent("Modules", value: "\(environment.moduleRegistry.entries.count)")
                LabeledContent("Clipboard records", value: "\(environment.clipboardService?.items.count ?? 0)")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .confirmationDialog(
            "Clear the local file index?",
            isPresented: $isConfirmingFilesClear
        ) {
            Button("Clear Index", role: .destructive) {
                Task {
                    await environment.filesService?.clearIndex()
                }
            }
        } message: {
            Text("Metadata records and favorites are removed. Files on disk are not changed.")
        }
        .confirmationDialog(
            "Clear the local notes cache?",
            isPresented: $isConfirmingNotesClear
        ) {
            Button("Clear Cache", role: .destructive) {
                Task {
                    await environment.notesService?.clearCache()
                }
            }
        } message: {
            Text("Cached notes are removed from Nexora. Notes in Apple Notes are not changed.")
        }
        .confirmationDialog(
            "Regenerate the LAN TLS certificate?",
            isPresented: $isConfirmingCertRegeneration
        ) {
            Button("Regenerate Certificate", role: .destructive) {
                Task {
                    await environment.lanServerService?.regenerateTLSCertificate()
                }
            }
        } message: {
            Text("Clients that pinned the previous certificate fingerprint will need to trust or re-pin the new certificate.")
        }
    }

    @ViewBuilder
    private func moduleBinding(for descriptor: ModuleDescriptor) -> Binding<Bool> {
        Binding(
            get: { !disabledModuleIdentifiers.contains(descriptor.identifier.rawValue) },
            set: { isEnabled in
                if isEnabled {
                    disabledModuleIdentifiers.remove(descriptor.identifier.rawValue)
                } else {
                    disabledModuleIdentifiers.insert(descriptor.identifier.rawValue)
                }
                environment.configuration.disabledModuleIdentifiers = disabledModuleIdentifiers
            }
        )
    }

    private func lanServerSection(_ lanServer: LANServerService) -> some View {
        Section("LAN Server") {
            Toggle("Enable HTTPS LAN Server", isOn: $lanEnabled)
                .onChange(of: lanEnabled) { _, newValue in
                    Task {
                        await lanServer.setEnabled(newValue)
                    }
                }

            LabeledContent("Status", value: lanServer.state.label)

            Picker("Listening scope", selection: $lanBindScope) {
                ForEach(LANBindScope.allCases, id: \.self) { scope in
                    Text(scope.title).tag(scope)
                }
            }
            .onChange(of: lanBindScope) { _, newValue in
                Task {
                    await lanServer.updateBindScope(newValue)
                }
            }

            LabeledContent("Port") {
                HStack(spacing: 8) {
                    TextField("Port", text: $lanPortText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                        .onSubmit {
                            applyLANPort(lanServer)
                        }

                    Button("Apply") {
                        applyLANPort(lanServer)
                    }
                }
            }

            if lanBindScope == .lan {
                Toggle("Advertise via Bonjour (_nexora._tcp)", isOn: $lanBonjourEnabled)
                    .onChange(of: lanBonjourEnabled) { _, newValue in
                        Task {
                            await lanServer.updateBonjourEnabled(newValue)
                        }
                    }

                LabeledContent("Bonjour name", value: lanServer.bonjourServiceName)
            }

            ForEach(lanServer.endpointURLs, id: \.self) { url in
                LabeledContent("Endpoint") {
                    HStack(spacing: 8) {
                        Text(url)
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                        Button("Copy") {
                            copyPlainText(url)
                        }
                    }
                }
            }

            if let snapshot = lanServer.tlsSnapshot {
                LabeledContent("TLS Fingerprint (SHA-256)") {
                    Text(snapshot.fingerprintSHA256)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(2)
                        .textSelection(.enabled)
                }

                HStack {
                    Button("Copy Fingerprint") {
                        copyPlainText(snapshot.fingerprintSHA256)
                    }

                    Button("Copy Certificate (PEM)") {
                        copyPlainText(snapshot.pemString)
                    }

                    Button("Regenerate Certificate") {
                        isConfirmingCertRegeneration = true
                    }
                }
            }

            HStack {
                Button("Refresh Addresses") {
                    lanServer.refreshNetworkAddresses()
                }
            }

            if let error = lanServer.lastErrorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Text("LAN-only by default. Enabling the server may trigger a macOS firewall prompt asking whether Nexora may accept incoming network connections. Android and HarmonyOS browsers that fail mDNS (.local) resolution can open the explicit IP:port URL above.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func mqttSection(_ iot: IoTService) -> some View {
        Section("Home MQTT Broker") {
            Toggle("Enable MQTT Broker", isOn: $mqttEnabled)
                .onChange(of: mqttEnabled) { _, newValue in
                    Task {
                        await iot.setEnabled(newValue)
                    }
                }

            LabeledContent("Status", value: iot.brokerState.label)
            LabeledContent("Connected nodes", value: "\(iot.connectedClientCount)")
            LabeledContent("Registered nodes", value: "\(iot.activeNodeCount)")

            HStack(spacing: 8) {
                TextField("8883", text: $mqttPortText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 90)
                    .onSubmit {
                        applyMQTTPort(iot)
                    }

                Button("Apply Port") {
                    applyMQTTPort(iot)
                }
            }

            if let error = iot.lastErrorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Text("MQTT 3.1.1 over TLS. Nodes authenticate with the client ID and one-time token created in Home. The listener accepts only private LAN and loopback peers; enabling it may trigger a macOS firewall prompt. QoS 2, persistent sessions, and MQTT 5 are intentionally not supported.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func applyMQTTPort(_ iot: IoTService) {
        let trimmed = mqttPortText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = Int(trimmed) else {
            mqttPortText = "\(environment.configuration.mqttBrokerPort)"
            return
        }

        let clamped = min(
            max(parsed, ConfigurationManager.validLANPortRange.lowerBound),
            ConfigurationManager.validLANPortRange.upperBound
        )
        mqttPortText = "\(clamped)"

        Task {
            await iot.updatePort(clamped)
        }
    }

    private func applyLANPort(_ lanServer: LANServerService) {
        let trimmed = lanPortText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = Int(trimmed) else {
            lanPortText = "\(environment.configuration.lanServerPort)"
            return
        }
        let clamped = min(
            max(parsed, ConfigurationManager.validLANPortRange.lowerBound),
            ConfigurationManager.validLANPortRange.upperBound
        )
        lanPortText = "\(clamped)"
        Task {
            await lanServer.updatePort(clamped)
        }
    }

    private func copyPlainText(_ value: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
    }

    @ViewBuilder
    private func aiSection(_ ai: AIService) -> some View {
        Section("AI (Local Ollama)") {
            LabeledContent("Runtime", value: ai.runtimeStatus.label)

            LabeledContent("Ollama URL") {
                HStack(spacing: 8) {
                    TextField("http://127.0.0.1:11434", text: $ollamaBaseURLText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                        .onSubmit {
                            Task { await ai.updateBaseURL(ollamaBaseURLText) }
                        }

                    Button("Check Models") {
                        Task { await ai.updateBaseURL(ollamaBaseURLText) }
                    }
                    .disabled(ai.isRefreshing)
                }
            }

            if !ai.models.isEmpty {
                Picker("Active model", selection: Binding(
                    get: { ai.selectedModel ?? "" },
                    set: { ai.selectModel($0) }
                )) {
                    ForEach(ai.models) { model in
                        Text(model.summaryLabel).tag(model.name)
                    }
                }
            } else {
                LabeledContent("Active model", value: ai.selectedModel ?? "None (check Ollama)")
            }

            LabeledContent("Request timeout") {
                Stepper("\(Int(aiTimeoutSeconds)) s", value: $aiTimeoutSeconds, in: 10...300, step: 10)
                    .onChange(of: aiTimeoutSeconds) { _, newValue in
                        ai.updateTimeout(newValue)
                    }
            }

            Toggle("Allow opt-in clipboard assistance", isOn: $aiClipboardEnabled)
                .onChange(of: aiClipboardEnabled) { _, newValue in
                    ai.setClipboardAssistanceEnabled(newValue)
                }

            Text("Local-only inference via Ollama. Models are discovered dynamically from your local Ollama installation (`ollama list` / `/api/tags`) and never hardcoded.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var sharedFolderDescription: String {
        if let shareRootDisplay, !shareRootDisplay.isEmpty {
            return shareRootDisplay
        }
        if let filesPath = environment.filesService?.rootDisplayPath {
            return "\(filesPath) (Files folder)"
        }
        return "Not selected"
    }

    private func chooseShareRoot() {
        let panel = NSOpenPanel()
        panel.title = "Choose Shared Folder"
        panel.message = "Paired devices on your local network can browse and download this folder. Nexora never uploads it and never uses the internet or mobile data."
        panel.prompt = "Share Folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false

        if let shareRootDisplay, !shareRootDisplay.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: shareRootDisplay)
        }

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let previousRoot = resolvedShareRootURL()?
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path

        do {
            let standardized = url.standardizedFileURL
            let bookmark = try SecurityScopedRootAccessProvider().makeBookmark(for: standardized)
            let display = displayPath(for: standardized)

            if previousRoot != standardized.resolvingSymlinksInPath().standardizedFileURL.path {
                clearShareRules()
            }

            environment.configuration.shareRootBookmarkData = bookmark
            environment.configuration.shareRootDisplayPath = display
            environment.configuration.isShareEnabled = true
            shareRootDisplay = display
            shareEnabled = true
            shareErrorMessage = nil
        } catch {
            shareErrorMessage = "Nexora could not save access to this folder: \(error.localizedDescription)"
        }
    }

    private func useFilesFolderForSharing() {
        environment.configuration.shareRootBookmarkData = nil
        environment.configuration.shareRootDisplayPath = nil
        environment.configuration.isShareEnabled = true
        shareRootDisplay = nil
        shareEnabled = true
        shareErrorMessage = nil
        clearShareRules()
    }

    private func stopSharing() {
        environment.configuration.shareRootBookmarkData = nil
        environment.configuration.shareRootDisplayPath = nil
        environment.configuration.isShareEnabled = false
        shareRootDisplay = nil
        shareEnabled = false
        shareErrorMessage = nil
        clearShareRules()
    }

    private func resolvedShareRootURL() -> URL? {
        let configuration = environment.configuration
        let bookmarks = [
            configuration.shareRootBookmarkData,
            configuration.filesRootBookmarkData
        ].compactMap { $0 }

        let provider = SecurityScopedRootAccessProvider()
        for bookmark in bookmarks {
            if let resolved = try? provider.resolveBookmark(bookmark) {
                return resolved.url.standardizedFileURL
            }
        }
        return nil
    }

    private func addShareRule() {
        guard let root = resolvedShareRootURL() else {
            shareErrorMessage = "Choose a shared folder first, then add folder rules."
            return
        }

        let panel = NSOpenPanel()
        panel.title = "Choose Folder Rule"
        panel.message = "Pick a folder inside the shared folder. The rule applies to it and everything inside it."
        panel.prompt = "Add Rule"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.directoryURL = root

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let selected = url.resolvingSymlinksInPath().standardizedFileURL
        let relative: String

        if selected.path == resolvedRoot.path {
            relative = ""
        } else if selected.path.hasPrefix(resolvedRoot.path + "/") {
            relative = String(selected.path.dropFirst(resolvedRoot.path.count + 1))
        } else {
            shareErrorMessage = "That folder is outside the shared folder."
            return
        }

        guard !shareRules.contains(where: { $0.path == relative }) else {
            shareErrorMessage = "A rule already exists for \(relative.isEmpty ? "/" : "/" + relative)."
            return
        }

        shareRules.append(ShareFolderRule(path: relative))
        saveShareRules()
        shareErrorMessage = nil
    }

    private func removeShareRule(_ id: UUID) {
        shareRules.removeAll { $0.id == id }
        saveShareRules()
    }

    private func saveShareRules() {
        environment.configuration.shareAccessPolicy = ShareAccessPolicy(rules: shareRules)
    }

    private func clearShareRules() {
        shareRules = []
        environment.configuration.shareAccessPolicy = .allowAll
    }

    private func displayPath(for url: URL) -> String {
        let path = url.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path

        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }

    private struct AppCandidate {
        let bundleID: String
        let name: String
    }

    private var availableApplications: [AppCandidate] {
        let ownBundleID = Bundle.main.bundleIdentifier
        var seen = Set<String>()

        return NSWorkspace.shared.runningApplications
            .compactMap { application -> AppCandidate? in
                guard let bundleID = application.bundleIdentifier,
                      bundleID != ownBundleID,
                      !excludedBundleIDs.contains(bundleID),
                      seen.insert(bundleID).inserted else {
                    return nil
                }

                return AppCandidate(
                    bundleID: bundleID,
                    name: application.localizedName ?? bundleID
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func displayName(for bundleID: String) -> String {
        NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == bundleID })?
            .localizedName ?? bundleID
    }

    private func add(_ bundleID: String) {
        guard !excludedBundleIDs.contains(bundleID) else { return }
        excludedBundleIDs.append(bundleID)
        persistExclusions()
    }

    private func remove(_ bundleID: String) {
        excludedBundleIDs.removeAll { $0 == bundleID }
        persistExclusions()
    }

    private func persistExclusions() {
        environment.configuration.clipboardExcludedBundleIDs = excludedBundleIDs
    }
}
