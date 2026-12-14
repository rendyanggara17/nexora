import AppKit
import SwiftUI

struct HomeView: View {
    let environment: AppEnvironment

    @State private var isAddingNode = false
    @State private var isCreatingScene = false
    @State private var isCreatingSchedule = false
    @State private var isCreatingRoom = false
    @State private var newRoomName = ""
    @State private var nodeToRemove: IoTNode?
    @State private var roomFilter: RoomFilter = .all

    private enum RoomFilter: Hashable {
        case all
        case unassigned
        case room(UUID)
    }

    var body: some View {
        Group {
            if let service = environment.iotService {
                content(service)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "house")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("Home module unavailable")
                        .font(.headline)
                    Text("The Home module did not initialize. Check the module status in Overview.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Home")
    }

    private func content(_ service: IoTService) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                brokerHeader(service)
                scenesSection(service)
                schedulesSection(service)
                roomsSection(service)

                let visibleNodes = filteredNodes(service)
                if service.nodes.isEmpty {
                    emptyState
                } else if visibleNodes.isEmpty {
                    Text("No nodes in this room.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                } else {
                    ForEach(visibleNodes) { node in
                        nodeCard(node, service: service)
                    }
                }
            }
            .padding(24)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        isAddingNode = true
                    } label: {
                        Label("Add Node", systemImage: "plus")
                    }
                    Button {
                        isCreatingScene = true
                    } label: {
                        Label("New Scene", systemImage: "sparkles")
                    }
                    Button {
                        isCreatingSchedule = true
                    } label: {
                        Label("New Schedule", systemImage: "clock")
                    }
                    Divider()
                    Button {
                        newRoomName = ""
                        isCreatingRoom = true
                    } label: {
                        Label("New Room", systemImage: "square.grid.2x2")
                    }
                } label: {
                    Label("Add", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $isAddingNode) {
            AddIoTNodeSheet(service: service)
        }
        .sheet(isPresented: $isCreatingScene) {
            CreateSceneSheet(service: service)
        }
        .sheet(isPresented: $isCreatingSchedule) {
            CreateScheduleSheet(service: service)
        }
        .alert("New Room", isPresented: $isCreatingRoom) {
            TextField("Room name", text: $newRoomName)
            Button("Create") {
                let name = newRoomName
                newRoomName = ""
                Task {
                    _ = try? await service.createRoom(name: name)
                }
            }
            Button("Cancel", role: .cancel) {
                newRoomName = ""
            }
        } message: {
            Text("Rooms group nodes so the Home screen and PWA stay small.")
        }
        .confirmationDialog(
            "Remove \(nodeToRemove?.name ?? "node")?",
            isPresented: Binding(
                get: { nodeToRemove != nil },
                set: { if !$0 { nodeToRemove = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove Node", role: .destructive) {
                if let node = nodeToRemove {
                    Task { await service.removeNode(node) }
                }
                nodeToRemove = nil
            }
            Button("Cancel", role: .cancel) {
                nodeToRemove = nil
            }
        } message: {
            Text("The node token is deleted immediately. The device must be provisioned again.")
        }
    }

    private func filteredNodes(_ service: IoTService) -> [IoTNode] {
        switch roomFilter {
        case .all:
            return service.nodes
        case .unassigned:
            return service.unassignedNodes()
        case .room(let id):
            return service.nodes(in: id)
        }
    }

    private func brokerHeader(_ service: IoTService) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(brokerColor(service.brokerState))
                .frame(width: 10, height: 10)

            VStack(alignment: .leading, spacing: 2) {
                Text("MQTT Broker")
                    .font(.headline)
                Text(service.brokerState.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("\(service.connectedClientCount) connected")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button(service.isRunning ? "Stop" : "Start") {
                Task {
                    await service.setEnabled(!service.isRunning)
                }
            }
            .disabled(service.brokerState == .starting)
        }
        .padding(16)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private func scenesSection(_ service: IoTService) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Scenes")
                    .font(.headline)
                Spacer()
                Button {
                    isCreatingScene = true
                } label: {
                    Label("New Scene", systemImage: "plus")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Create a scene")
            }

            if service.scenes.isEmpty {
                Text("A scene sends several endpoint commands at once, such as “Leave home”.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(service.scenes) { scene in
                            sceneCard(scene, service: service)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
    }

    private func sceneCard(_ scene: IoTScene, service: IoTService) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: scene.icon)
                    .foregroundStyle(.tint)
                Spacer()
                Menu {
                    Button("Delete Scene", role: .destructive) {
                        Task { await service.deleteScene(scene) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            Text(scene.name)
                .font(.callout.weight(.semibold))
                .lineLimit(1)

            Text("\(service.actions(for: scene).count) actions")
                .font(.caption2)
                .foregroundStyle(.secondary)

            Button {
                service.runScene(scene)
            } label: {
                Label("Run", systemImage: "play.fill")
                    .font(.caption)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(!service.isRunning)
        }
        .padding(12)
        .frame(width: 150, alignment: .leading)
        .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(.quaternary)
        }
    }

    @ViewBuilder
    private func schedulesSection(_ service: IoTService) -> some View {
        if !service.schedules.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Schedules")
                        .font(.headline)
                    Spacer()
                    Button {
                        isCreatingSchedule = true
                    } label: {
                        Label("New Schedule", systemImage: "plus")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help("Create a schedule")
                }

                ForEach(service.schedules) { schedule in
                    scheduleRow(schedule, service: service)
                    if schedule.id != service.schedules.last?.id {
                        Divider()
                    }
                }
            }
            .padding(16)
            .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func scheduleRow(_ schedule: IoTSchedule, service: IoTService) -> some View {
        HStack(spacing: 10) {
            Toggle(
                "",
                isOn: Binding(
                    get: { schedule.isEnabled },
                    set: { enabled in
                        Task { await service.setScheduleEnabled(schedule, enabled: enabled) }
                    }
                )
            )
            .labelsHidden()

            VStack(alignment: .leading, spacing: 2) {
                Text(schedule.name)
                    .font(.callout.weight(.medium))
                Text(scheduleDetail(schedule, service: service))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(role: .destructive) {
                Task { await service.deleteSchedule(schedule) }
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete schedule")
        }
        .padding(.vertical, 2)
    }

    private func scheduleDetail(_ schedule: IoTSchedule, service: IoTService) -> String {
        let sceneName = service.scenes.first { $0.id == schedule.sceneID }?.name ?? "Missing scene"
        let time = String(format: "%02d:%02d", schedule.hour, schedule.minute)
        let days = Self.weekdaySummary(schedule.weekdays)

        if !schedule.isEnabled {
            return "\(time) · \(days) · \(sceneName) · paused"
        }

        if let next = service.nextRun(for: schedule) {
            let formatted = next.formatted(date: .abbreviated, time: .shortened)
            return "\(time) · \(days) · \(sceneName) · next \(formatted)"
        }

        return "\(time) · \(days) · \(sceneName)"
    }

    static func weekdaySummary(_ weekdays: Set<Int>) -> String {
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        guard !weekdays.isEmpty else { return "No days" }
        if weekdays.count == 7 { return "Every day" }
        return weekdays.sorted().map { names[$0 - 1] }.joined(separator: ", ")
    }

    private func roomsSection(_ service: IoTService) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                roomChip("All", filter: .all)
                ForEach(service.rooms) { room in
                    roomChip(room.name, filter: .room(room.id))
                        .contextMenu {
                            Button("Delete Room", role: .destructive) {
                                if roomFilter == .room(room.id) {
                                    roomFilter = .all
                                }
                                Task { await service.deleteRoom(room) }
                            }
                        }
                }
                if !service.unassignedNodes().isEmpty {
                    roomChip("Unassigned", filter: .unassigned)
                }
                Button {
                    newRoomName = ""
                    isCreatingRoom = true
                } label: {
                    Label("Room", systemImage: "plus")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
            }
            .padding(.vertical, 2)
        }
    }

    private func roomChip(_ title: String, filter: RoomFilter) -> some View {
        Button {
            roomFilter = filter
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    roomFilter == filter ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08),
                    in: Capsule()
                )
                .overlay {
                    Capsule()
                        .strokeBorder(roomFilter == filter ? Color.accentColor.opacity(0.5) : .clear)
                }
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "lightbulb")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("No home nodes yet")
                .font(.headline)
            Text("Add an MQTT node, then configure its client ID and token in the firmware.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Add Node") {
                isAddingNode = true
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(32)
    }

    private func nodeCard(_ node: IoTNode, service: IoTService) -> some View {
        let nodeEndpoints = service.endpoints(for: node)
        let online = service.isOnline(node)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(online ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
                Text(node.name)
                    .font(.headline)
                Text(node.clientID)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)

                Spacer()

                Menu {
                    Button("No Room") {
                        Task { await service.assignRoom(nil, to: node) }
                    }
                    if !service.rooms.isEmpty {
                        Divider()
                        ForEach(service.rooms) { room in
                            Button(room.name) {
                                Task { await service.assignRoom(room, to: node) }
                            }
                        }
                    }
                } label: {
                    Label(service.roomName(for: node) ?? "Unassigned", systemImage: "square.grid.2x2")
                        .font(.caption)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Text(online ? "Online" : "Offline")
                    .font(.caption)
                    .foregroundStyle(online ? .green : .secondary)

                Button {
                    nodeToRemove = node
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Remove node")
            }

            if nodeEndpoints.isEmpty {
                Text("Waiting for the node to publish nexora/\(node.clientID)/<endpoint>/state.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(nodeEndpoints) { endpoint in
                    IoTEndpointRow(
                        endpoint: endpoint,
                        state: service.state(for: endpoint)
                    ) { value in
                        service.sendCommand(node: node, endpoint: endpoint, value: value)
                    }

                    if endpoint.id != nodeEndpoints.last?.id {
                        Divider()
                    }
                }
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
    }

    private func brokerColor(_ state: IoTService.BrokerState) -> Color {
        switch state {
        case .stopped: return .secondary
        case .starting: return .orange
        case .running: return .green
        case .failed: return .red
        }
    }
}

private struct IoTEndpointRow: View {
    let endpoint: IoTEndpoint
    let state: IoTEndpointState?
    let onSend: (IoTValue) -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(endpoint.name)
                if let unit = endpoint.unit, !unit.isEmpty {
                    Text(unit)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()
            control
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var control: some View {
        switch endpoint.kind {
        case .toggle:
            Toggle(
                "",
                isOn: Binding(
                    get: { state?.value.boolValue ?? false },
                    set: { onSend(.boolean($0)) }
                )
            )
            .labelsHidden()
            .disabled(!endpoint.isWritable)

        case .number:
            HStack(spacing: 8) {
                Text(state?.value.displayText ?? "—")
                    .monospacedDigit()
                    .frame(minWidth: 48, alignment: .trailing)

                Stepper("") {
                    onSend(.number((state?.value.numberValue ?? 0) + 1))
                } onDecrement: {
                    onSend(.number((state?.value.numberValue ?? 0) - 1))
                }
                .labelsHidden()
                .disabled(!endpoint.isWritable)
            }

        case .sensor, .text:
            Text(state?.value.displayText ?? "—")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }
}

private struct AddIoTNodeSheet: View {
    let service: IoTService

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var clientID = ""
    @State private var roomID: UUID?
    @State private var token: String?
    @State private var errorMessage: String?
    @State private var isWorking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(token == nil ? "Add MQTT Node" : "Node Created")
                .font(.title3.bold())

            if let token {
                Text("Copy this token now. Nexora stores only its hash, so it cannot be shown again.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                Text(token)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))

                HStack {
                    Button("Copy Token") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(token, forType: .string)
                    }
                    Spacer()
                    Button("Done") {
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }

                Text("Configure the firmware with broker port 8883, client ID '\(clientID)', and this token as the password.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                TextField("Name", text: $name)
                TextField("Client ID", text: $clientID)
                    .font(.system(.body, design: .monospaced))

                Picker("Room", selection: $roomID) {
                    Text("No Room").tag(UUID?.none)
                    ForEach(service.rooms) { room in
                        Text(room.name).tag(Optional(room.id))
                    }
                }

                Text("Lowercase letters, numbers, hyphen, or underscore. This becomes the MQTT username and topic prefix.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                HStack {
                    Button("Cancel") {
                        dismiss()
                    }
                    Spacer()
                    Button("Create") {
                        create()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking || clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(24)
        .frame(width: 460)
        .onChange(of: name) { _, newValue in
            guard clientID.isEmpty else { return }
            clientID = Self.slug(newValue)
        }
    }

    private func create() {
        isWorking = true
        errorMessage = nil

        Task {
            do {
                let generated = try await service.provisionNode(
                    name: name,
                    clientID: clientID,
                    roomID: roomID
                )
                await MainActor.run {
                    token = generated
                    isWorking = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isWorking = false
                }
            }
        }
    }

    private static func slug(_ value: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-_")
        let lowered = value
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
        return String(lowered.filter { allowed.contains($0) })
    }
}

private struct CreateSceneSheet: View {
    let service: IoTService

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var icon = "sparkles"
    @State private var drafts: [ActionDraft] = []
    @State private var errorMessage: String?
    @State private var isWorking = false

    private struct ActionDraft: Identifiable {
        let id = UUID()
        let endpointID: UUID
        let endpointName: String
        var value: IoTValue
    }

    private static let icons = [
        "sparkles", "sun.max", "moon.stars", "house", "lightbulb",
        "fan", "party.popper", "leaf", "lock", "figure.walk"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Scene")
                .font(.title3.bold())

            TextField("Scene name", text: $name)

            Picker("Icon", selection: $icon) {
                ForEach(Self.icons, id: \.self) { symbol in
                    Label(symbol, systemImage: symbol).tag(symbol)
                }
            }

            HStack {
                Text("Actions")
                    .font(.headline)
                Spacer()
                addActionMenu
            }

            if drafts.isEmpty {
                Text("Add at least one writable endpoint.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach($drafts) { $draft in
                    draftRow($draft)
                    Divider()
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("Cancel") {
                    dismiss()
                }
                Spacer()
                Button("Create") {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isWorking || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || drafts.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private var addActionMenu: some View {
        Menu("Add Action") {
            ForEach(service.nodes) { node in
                let writable = service.endpoints(for: node).filter(\.isWritable)
                if !writable.isEmpty {
                    Section(node.name) {
                        ForEach(writable) { endpoint in
                            Button(endpoint.name) {
                                drafts.append(
                                    ActionDraft(
                                        endpointID: endpoint.id,
                                        endpointName: endpoint.name,
                                        value: defaultValue(for: endpoint)
                                    )
                                )
                            }
                        }
                    }
                }
            }
        }
        .disabled(service.endpoints.allSatisfy { !$0.isWritable })
    }

    private func defaultValue(for endpoint: IoTEndpoint) -> IoTValue {
        let current = service.state(for: endpoint)?.value
        switch endpoint.kind {
        case .toggle:
            return current ?? .boolean(false)
        case .number:
            return current ?? .number(0)
        case .sensor, .text:
            return current ?? .text("")
        }
    }

    @ViewBuilder
    private func draftRow(_ draft: Binding<ActionDraft>) -> some View {
        HStack {
            Text(draft.wrappedValue.endpointName)

            Spacer()

            if let endpoint = service.endpoints.first(where: { $0.id == draft.wrappedValue.endpointID }) {
                switch endpoint.kind {
                case .toggle:
                    Toggle("", isOn: Binding(
                        get: { draft.wrappedValue.value.boolValue ?? false },
                        set: { draft.wrappedValue.value = .boolean($0) }
                    ))
                    .labelsHidden()

                case .number:
                    TextField(
                        "Value",
                        value: Binding(
                            get: { draft.wrappedValue.value.numberValue ?? 0 },
                            set: { draft.wrappedValue.value = .number($0) }
                        ),
                        format: .number
                    )
                    .frame(width: 80)

                case .sensor, .text:
                    TextField(
                        "Value",
                        text: Binding(
                            get: {
                                if case .text(let value) = draft.wrappedValue.value { return value }
                                return draft.wrappedValue.value.displayText
                            },
                            set: { draft.wrappedValue.value = .text($0) }
                        )
                    )
                    .frame(width: 160)
                }
            }

            Button {
                drafts.removeAll { $0.id == draft.wrappedValue.id }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
        }
    }

    private func save() {
        isWorking = true
        errorMessage = nil

        let selections = drafts.map { (endpointID: $0.endpointID, value: $0.value) }

        Task {
            do {
                _ = try await service.createScene(name: name, icon: icon, selections: selections)
                await MainActor.run {
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isWorking = false
                }
            }
        }
    }
}

private struct CreateScheduleSheet: View {
    let service: IoTService

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var sceneID: UUID?
    @State private var time = Date()
    @State private var weekdays: Set<Int> = Set(1...7)
    @State private var errorMessage: String?
    @State private var isWorking = false

    private static let daySymbols = ["S", "M", "T", "W", "T", "F", "S"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Schedule")
                .font(.title3.bold())

            TextField("Schedule name", text: $name)

            if service.scenes.isEmpty {
                Text("Create a scene first. A schedule runs one scene.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Picker("Scene", selection: $sceneID) {
                    Text("Choose a scene").tag(UUID?.none)
                    ForEach(service.scenes) { scene in
                        Text(scene.name).tag(Optional(scene.id))
                    }
                }

                DatePicker(
                    "Time",
                    selection: $time,
                    displayedComponents: .hourAndMinute
                )

                VStack(alignment: .leading, spacing: 6) {
                    Text("Days")
                        .font(.headline)
                    HStack(spacing: 8) {
                        ForEach(Array(Self.daySymbols.enumerated()), id: \.offset) { index, symbol in
                            let weekday = index + 1
                            Button {
                                if weekdays.contains(weekday) {
                                    weekdays.remove(weekday)
                                } else {
                                    weekdays.insert(weekday)
                                }
                            } label: {
                                Text(symbol)
                                    .font(.caption.weight(.semibold))
                                    .frame(width: 30, height: 30)
                                    .background(
                                        weekdays.contains(weekday)
                                            ? Color.accentColor.opacity(0.2)
                                            : Color.secondary.opacity(0.08),
                                        in: Circle()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("Cancel") {
                    dismiss()
                }
                Spacer()
                Button("Create") {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    isWorking
                        || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || sceneID == nil
                        || weekdays.isEmpty
                )
            }
        }
        .padding(24)
        .frame(width: 460)
        .onAppear {
            if sceneID == nil {
                sceneID = service.scenes.first?.id
            }
        }
    }

    private func save() {
        guard let sceneID,
              let scene = service.scenes.first(where: { $0.id == sceneID }) else {
            return
        }

        isWorking = true
        errorMessage = nil

        let components = Calendar.current.dateComponents([.hour, .minute], from: time)
        let hour = components.hour ?? 0
        let minute = components.minute ?? 0

        Task {
            do {
                _ = try await service.createSchedule(
                    name: name,
                    scene: scene,
                    hour: hour,
                    minute: minute,
                    weekdays: weekdays
                )
                await MainActor.run {
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isWorking = false
                }
            }
        }
    }
}
