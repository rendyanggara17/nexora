import SwiftUI

struct DashboardView: View {
    let environment: AppEnvironment

    private let columns = [
        GridItem(.adaptive(minimum: 220), spacing: Theme.cardSpacing)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.contentSpacing) {
                header

                LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.cardSpacing) {
                    StatusCard(
                        title: "Core",
                        systemImage: "cpu",
                        value: "Ready",
                        detail: "Application foundation initialized."
                    )

                    StatusCard(
                        title: "Database",
                        systemImage: "cylinder.split.1x2",
                        value: databaseValue,
                        detail: databaseDetail
                    )

                    StatusCard(
                        title: "Modules",
                        systemImage: "square.stack.3d.up",
                        value: modulesValue,
                        detail: modulesDetail
                    )

                    StatusCard(
                        title: "Platform",
                        systemImage: "desktopcomputer",
                        value: "macOS",
                        detail: platformDetail
                    )

                    StatusCard(
                        title: "LAN Server",
                        systemImage: "network",
                        value: lanServerValue,
                        detail: lanServerDetail
                    )

                    StatusCard(
                        title: "Local AI",
                        systemImage: "sparkles",
                        value: aiValue,
                        detail: aiDetail
                    )

                    StatusCard(
                        title: "Home",
                        systemImage: "house",
                        value: homeValue,
                        detail: homeDetail
                    )
                }

                moduleList

                Text("Clip, Files, Notes, Devices, the HTTPS LAN server, MQTT Home, and local AI are delivered. SMB status reporting and cross-device clipboard remain future work.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(Theme.contentPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Overview")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Nexora")
                .font(.largeTitle.weight(.semibold))

            Text("Connect your digital world")
                .foregroundStyle(.secondary)
        }
    }

    private var moduleList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Modules")
                .font(.title3.weight(.semibold))

            VStack(spacing: 0) {
                ForEach(environment.moduleRegistry.entries) { entry in
                    ModuleStatusRow(entry: entry)
                }
            }
            .padding(.vertical, 6)
            .background(
                .quaternary.opacity(0.35),
                in: RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
            )
        }
    }

    private var databaseValue: String {
        guard let info = environment.databaseInfo else { return "Initializing" }
        return "SQLite · v\(info.schemaVersion)"
    }

    private var databaseDetail: String {
        guard let info = environment.databaseInfo else {
            return "Waiting for core initialization."
        }
        return info.fileName
    }

    private var modulesValue: String {
        let entries = environment.moduleRegistry.entries
        let ready = entries.filter { $0.status == .initialized }.count
        return "\(ready)/\(entries.count)"
    }

    private var modulesDetail: String {
        let failed = environment.moduleRegistry.entries.filter { $0.status.isFailure }.count
        return failed == 0 ? "All registered modules initialized." : "\(failed) module(s) failed."
    }

    private var platformDetail: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    private var lanServerValue: String {
        guard let lanServer = environment.lanServerService else { return "Unavailable" }
        return lanServer.isRunning ? "Running" : "Stopped"
    }

    private var lanServerDetail: String {
        guard let lanServer = environment.lanServerService else {
            return "Waiting for Devices module."
        }
        if let port = lanServer.activePort {
            return "HTTPS on port \(port)"
        }
        return "Enable in Settings or Devices."
    }

    private var aiValue: String {
        guard let ai = environment.aiService else { return "Unavailable" }
        return ai.runtimeStatus.isAvailable ? "Ready" : "Optional"
    }

    private var aiDetail: String {
        guard let ai = environment.aiService else {
            return "Waiting for AI module."
        }
        if let model = ai.selectedModel {
            return "Ollama · \(model)"
        }
        return "Ollama · No model selected"
    }

    private var homeValue: String {
        guard let home = environment.iotService else { return "Unavailable" }
        switch home.brokerState {
        case .running: return "Running"
        case .starting: return "Starting"
        case .failed: return "Failed"
        case .stopped: return "Stopped"
        }
    }

    private var homeDetail: String {
        guard let home = environment.iotService else {
            return "Waiting for Home module."
        }
        if case .running(let port) = home.brokerState {
            return "MQTT over TLS · port \(port) · \(home.activeNodeCount) node(s)"
        }
        return "Enable in Settings → Home."
    }
}

private struct ModuleStatusRow: View {
    let entry: ModuleRegistry.Entry

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: entry.module.systemImage)
                .frame(width: 22)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.module.title)
                    .font(.body.weight(.medium))

                Text(entry.module.availability.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(entry.status.label)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(statusColor.opacity(0.15), in: Capsule())
                .foregroundStyle(statusColor)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var statusColor: Color {
        switch entry.status {
        case .failed:
            return .red
        case .initialized:
            return .green
        case .registered, .initializing:
            return .secondary
        }
    }
}
