import AppKit
import SwiftUI

struct DevicesView: View {
    let environment: AppEnvironment

    @State private var sheet: DevicesSheet?
    @State private var alert: DevicesAlert?
    @State private var renameText = ""
    @State private var pendingAction: PendingDeviceAction?

    private var service: DevicesService? {
        environment.devicesService
    }

    var body: some View {
        Group {
            if let service {
                content(service)
                    .toolbar {
                        toolbar(service)
                    }
                    .sheet(item: $sheet) { sheet in
                        switch sheet {
                        case .pair:
                            PairDeviceSheet(service: service) { issued in
                                self.sheet = .credential(issued)
                            }
                        case .credential(let issued):
                            IssuedCredentialSheet(credential: issued) {
                                service.dismissIssuedCredential()
                                self.sheet = nil
                            }
                        }
                    }
                    .alert(
                        alert?.title ?? "",
                        isPresented: alertBinding,
                        presenting: alert
                    ) { alert in
                        switch alert {
                        case .error:
                            Button("OK", role: .cancel) {
                                service.clearError()
                            }
                        case .rename(let device):
                            TextField("Device name", text: $renameText)
                            Button("Cancel", role: .cancel) {}
                            Button("Save") {
                                let name = renameText
                                Task { await service.rename(device, to: name) }
                            }
                        }
                    } message: { alert in
                        Text(alert.message)
                    }
                    .onChange(of: service.lastErrorMessage) { _, message in
                        guard let message else { return }
                        alert = .error(message)
                    }
                    .confirmationDialog(
                        pendingAction?.title ?? "",
                        isPresented: pendingActionBinding,
                        presenting: pendingAction
                    ) { action in
                        switch action {
                        case .revoke:
                            Button("Revoke Access", role: .destructive) {
                                if let device = action.device {
                                    Task { await service.revoke(device) }
                                }
                            }
                        case .remove:
                            Button("Remove Device", role: .destructive) {
                                if let device = action.device {
                                    Task { await service.remove(device) }
                                }
                            }
                        }
                    } message: { action in
                        Text(action.message)
                    }
            } else {
                ContentUnavailableView {
                    Label("Devices are not ready", systemImage: "desktopcomputer")
                } description: {
                    Text("The device module is still initializing.")
                }
            }
        }
        .navigationTitle("Devices")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Content

    @ViewBuilder
    private func content(_ service: DevicesService) -> some View {
        if service.devices.isEmpty {
            ContentUnavailableView {
                Label("No paired devices", systemImage: "desktopcomputer")
            } description: {
                Text("Pair a device to issue its credential and set permissions. Every new device starts with status access only; enable the LAN Server in Settings for over-the-network pairing and read access.")
            } actions: {
                Button("Pair Device") {
                    sheet = .pair
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.contentSpacing) {
                    summary(service)

                    if let lanServer = environment.lanServerService {
                        lanBanner(lanServer)
                    }

                    ForEach(service.devices) { device in
                        DeviceCard(
                            device: device,
                            isBusy: service.isWorking,
                            onRename: {
                                renameText = device.name
                                alert = .rename(device)
                            },
                            onRotate: {
                                Task {
                                    if let issued = await service.rotateCredential(for: device) {
                                        sheet = .credential(issued)
                                    }
                                }
                            },
                            onRevoke: {
                                pendingAction = .revoke(device)
                            },
                            onRemove: {
                                pendingAction = .remove(device)
                            },
                            onSetCapability: { capability, enabled in
                                Task {
                                    await service.setCapability(capability, enabled: enabled, for: device)
                                }
                            }
                        )
                    }
                }
                .padding(Theme.contentPadding)
            }
        }
    }

    private func summary(_ service: DevicesService) -> some View {
        let columns = [GridItem(.adaptive(minimum: 220), spacing: Theme.cardSpacing)]

        return LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.cardSpacing) {
            StatusCard(
                title: "Active",
                systemImage: "checkmark.shield",
                value: "\(service.activeCount)",
                detail: "Devices whose credentials are currently valid."
            )

            StatusCard(
                title: "Revoked",
                systemImage: "xmark.shield",
                value: "\(service.revokedCount)",
                detail: "Credentials disabled; rows kept for reference."
            )

            StatusCard(
                title: "Credentials",
                systemImage: "key",
                value: "Hashed",
                detail: "Tokens are stored as SHA-256 hashes, never as plaintext."
            )
        }
    }

    private func lanBanner(_ lanServer: LANServerService) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("LAN Server · \(lanServer.state.label)", systemImage: "network")
                    .font(.headline)
                Spacer()
                Button(lanButtonTitle(lanServer)) {
                    Task {
                        await lanServer.setEnabled(!lanServer.isRunning)
                    }
                }
                .buttonStyle(.bordered)
                .disabled(lanServer.state == .starting)
            }

            if let error = lanServer.lastErrorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            } else if lanServer.isRunning {
                Text("Reachable at: \(lanServer.endpointURLs.joined(separator: " · "))")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            } else {
                Text("Enable the HTTPS LAN Server here or in Settings so paired devices can connect over your local network.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(Theme.cardPadding)
        .background(
            .quaternary.opacity(0.35),
            in: RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
        )
    }

    private func lanButtonTitle(_ lanServer: LANServerService) -> String {
        switch lanServer.state {
        case .running: return "Stop"
        case .starting: return "Starting…"
        case .stopped, .failed: return "Start"
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func toolbar(_ service: DevicesService) -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                Task { await service.reload() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .help("Reload the device list")

            Button {
                sheet = .pair
            } label: {
                Label("Pair Device", systemImage: "plus")
            }
            .keyboardShortcut("n", modifiers: [.command])
            .help("Register a new device with a one-time pairing code")
        }
    }

    // MARK: - Bindings

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { alert != nil },
            set: { isPresented in
                guard !isPresented else { return }

                if case .error = alert {
                    service?.clearError()
                }

                alert = nil
            }
        )
    }

    private var pendingActionBinding: Binding<Bool> {
        Binding(
            get: { pendingAction != nil },
            set: { isPresented in
                if !isPresented {
                    pendingAction = nil
                }
            }
        )
    }
}

// MARK: - Sheets and actions

private enum DevicesSheet: Identifiable {
    case pair
    case credential(IssuedDeviceCredential)

    var id: String {
        switch self {
        case .pair: return "pair"
        case .credential(let issued): return "credential-\(issued.id.uuidString)"
        }
    }
}

private enum DevicesAlert: Identifiable {
    case error(String)
    case rename(Device)

    var id: String {
        switch self {
        case .error(let message): return "error-\(message)"
        case .rename(let device): return "rename-\(device.id.uuidString)"
        }
    }

    var title: String {
        switch self {
        case .error: return "Devices"
        case .rename: return "Rename Device"
        }
    }

    var message: String {
        switch self {
        case .error(let message): return message
        case .rename: return "Choose a name the host can recognize."
        }
    }
}

private enum PendingDeviceAction: Identifiable {
    case revoke(Device)
    case remove(Device)

    var id: String {
        switch self {
        case .revoke(let device): return "revoke-\(device.id.uuidString)"
        case .remove(let device): return "remove-\(device.id.uuidString)"
        }
    }

    var device: Device? {
        switch self {
        case .revoke(let device), .remove(let device): return device
        }
    }

    var title: String {
        switch self {
        case .revoke(let device): return "Revoke \"\(device.name)\"?"
        case .remove(let device): return "Remove \"\(device.name)\"?"
        }
    }

    var message: String {
        switch self {
        case .revoke:
            return "Its credential stops working immediately. The device must pair again to regain access."
        case .remove:
            return "The device record and its credential history are deleted. This cannot be undone."
        }
    }
}

// MARK: - Device card

private struct DeviceCard: View {
    let device: Device
    let isBusy: Bool
    let onRename: () -> Void
    let onRotate: () -> Void
    let onRevoke: () -> Void
    let onRemove: () -> Void
    let onSetCapability: (DeviceCapability, Bool) -> Void

    @State private var isAccessExpanded = false

    private let columns = [
        GridItem(.adaptive(minimum: 240), spacing: 12)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            HStack(spacing: 16) {
                Label(lastSeenText, systemImage: "clock")
                Label(accessSummary, systemImage: "lock.shield")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            DisclosureGroup("Access", isExpanded: $isAccessExpanded) {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                    ForEach(DeviceCapability.allCases, id: \.self) { capability in
                        capabilityToggle(capability)
                    }
                }
                .padding(.top, 8)
            }
            .font(.callout.weight(.medium))
        }
        .padding(Theme.cardPadding)
        .background(
            .quaternary.opacity(0.35),
            in: RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
        )
        .opacity(device.isActive ? 1 : 0.72)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: device.platform.systemImage)
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text(device.name)
                    .font(.headline)

                Text(detailText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            statusBadge

            menu
        }
    }

    private var detailText: String {
        let platform = device.platform.title
        let paired = device.createdAt.formatted(date: .abbreviated, time: .shortened)

        if let revokedAt = device.revokedAt {
            return "\(platform) · Revoked \(revokedAt.formatted(date: .abbreviated, time: .shortened))"
        }

        return "\(platform) · Paired \(paired)"
    }

    private var lastSeenText: String {
        guard let lastSeenAt = device.lastSeenAt else { return "Never connected" }
        return "Last seen \(lastSeenAt.formatted(date: .abbreviated, time: .shortened))"
    }

    private var accessSummary: String {
        guard device.isActive else { return "Access revoked" }

        let titles = device.orderedCapabilities.map(\.title)
        if titles == [DeviceCapability.status.title] {
            return "Status only"
        }

        return titles.isEmpty ? "No access" : titles.joined(separator: ", ")
    }

    private var statusBadge: some View {
        Text(device.status.title)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(statusColor.opacity(0.15), in: Capsule())
            .foregroundStyle(statusColor)
    }

    private var statusColor: Color {
        device.isActive ? .green : .secondary
    }

    private var menu: some View {
        Menu {
            Button("Rename…", action: onRename)

            if device.isActive {
                Button("Rotate Credential", action: onRotate)
            }

            Divider()

            if device.isActive {
                Button("Revoke Access", role: .destructive, action: onRevoke)
            } else {
                Button("Remove Device", role: .destructive, action: onRemove)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(isBusy)
    }

    private func capabilityToggle(_ capability: DeviceCapability) -> some View {
        Toggle(
            isOn: Binding(
                get: { device.capabilities.contains(capability) },
                set: { enabled in onSetCapability(capability, enabled) }
            )
        ) {
            VStack(alignment: .leading, spacing: 1) {
                Text(capability.title)
                    .font(.callout)

                Text(capability.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch)
        .disabled(!device.isActive || capability == .status || isBusy)
        .help(capability == .status ? "Status access is always granted." : capability.detail)
    }
}

// MARK: - Pairing sheet

private struct PairDeviceSheet: View {
    let service: DevicesService
    let onPaired: (IssuedDeviceCredential) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var platform: DevicePlatform = .macOS
    @State private var isPairing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Pair a device")
                    .font(.title2.weight(.semibold))

                Text("Generate a one-time code to pair a client over the LAN server, or complete pairing directly here on the host.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Device name")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                TextField("For example: Living room iPad", text: $name)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Platform")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Picker("Platform", selection: $platform) {
                    ForEach(DevicePlatform.allCases, id: \.self) { platform in
                        Text(platform.title).tag(platform)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }

            pairingCode

            HStack {
                Spacer()

                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(isPairing ? "Pairing…" : "Pair Device") {
                    pair()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canPair)
            }
        }
        .padding(24)
        .frame(width: 480)
        .task {
            if service.activePairingCode == nil {
                await service.generatePairingCode()
            }
        }
    }

    private var canPair: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && service.activePairingCode != nil
            && !isPairing
    }

    private var pairingCode: some View {
        VStack(spacing: 8) {
            Text("One-time pairing code")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            if let code = service.activePairingCode {
                Text(code.code)
                    .font(.system(size: 30, weight: .semibold, design: .monospaced))
                    .textSelection(.enabled)

                Text(timerInterval: Date.now...max(code.expiresAt, Date.now), countsDown: true)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("Generate New Code") {
                    Task { await service.generatePairingCode() }
                }
                .buttonStyle(.link)
                .disabled(isPairing)
            } else {
                Text("No active code")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                Button("Generate Code") {
                    Task { await service.generatePairingCode() }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(
            .quaternary.opacity(0.4),
            in: RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
        )
    }

    private func pair() {
        guard let code = service.activePairingCode else { return }

        isPairing = true

        Task {
            if let issued = await service.pair(
                using: code.code,
                name: name,
                platform: platform
            ) {
                onPaired(issued)
            } else {
                isPairing = false
            }
        }
    }
}

// MARK: - Credential sheet

private struct IssuedCredentialSheet: View {
    static let concealedPasteboardType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    let credential: IssuedDeviceCredential
    let onDone: () -> Void

    @State private var didCopy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Device paired", systemImage: "checkmark.seal.fill")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.green)

            Text("Copy the credential for \"\(credential.deviceName)\" now. Nexora stores only its hash, so it cannot be shown again.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(credential.token)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    .quaternary.opacity(0.4),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )

            HStack {
                Button(didCopy ? "Copied" : "Copy Credential") {
                    copyCredential()
                }

                Spacer()

                Button("Done") {
                    onDone()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
        .onDisappear(perform: onDone)
    }

    private func copyCredential() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(credential.token, forType: .string)
        pasteboard.setString("", forType: Self.concealedPasteboardType)
        didCopy = true
    }
}
