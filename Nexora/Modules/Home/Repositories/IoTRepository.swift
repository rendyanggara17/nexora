import Foundation

enum IoTRepositoryError: LocalizedError {
    case missingRow

    var errorDescription: String? {
        switch self {
        case .missingRow:
            return "An IoT record was written but could not be read back."
        }
    }
}

actor IoTRepository {
    private let database: DatabaseManager

    init(database: DatabaseManager) {
        self.database = database
    }

    // MARK: - Nodes

    func allNodes() async throws -> [IoTNode] {
        let rows = try await database.query(
            "SELECT * FROM iot_nodes ORDER BY name COLLATE NOCASE;"
        )
        return rows.compactMap(Self.node(from:))
    }

    func node(id: UUID) async throws -> IoTNode? {
        let rows = try await database.query(
            "SELECT * FROM iot_nodes WHERE id = ? LIMIT 1;",
            bindings: [.text(id.uuidString)]
        )
        return rows.first.flatMap(Self.node(from:))
    }

    func node(clientID: String) async throws -> IoTNode? {
        let rows = try await database.query(
            "SELECT * FROM iot_nodes WHERE client_id = ? LIMIT 1;",
            bindings: [.text(clientID)]
        )
        return rows.first.flatMap(Self.node(from:))
    }

    func activeCredentials() async throws -> [IoTNodeCredential] {
        let rows = try await database.query(
            "SELECT * FROM iot_nodes WHERE revoked_at IS NULL ORDER BY name COLLATE NOCASE;"
        )

        return rows.compactMap { row in
            guard let node = Self.node(from: row),
                  let tokenHash = row.text("token_hash") else {
                return nil
            }
            return IoTNodeCredential(node: node, tokenHash: tokenHash)
        }
    }

    func createNode(_ node: IoTNode, tokenHash: String) async throws {
        try await database.run(
            """
            INSERT INTO iot_nodes (
                id, client_id, name, token_hash, created_at, last_seen_at, revoked_at, room_id
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?);
            """,
            bindings: [
                .text(node.id.uuidString),
                .text(node.clientID),
                .text(node.name),
                .text(tokenHash),
                .real(node.createdAt.timeIntervalSince1970),
                node.lastSeenAt.map { .real($0.timeIntervalSince1970) } ?? .null,
                node.revokedAt.map { .real($0.timeIntervalSince1970) } ?? .null,
                node.roomID.map { .text($0.uuidString) } ?? .null
            ]
        )
    }

    func assignRoom(nodeID: UUID, roomID: UUID?) async throws {
        try await database.run(
            "UPDATE iot_nodes SET room_id = ? WHERE id = ?;",
            bindings: [
                roomID.map { .text($0.uuidString) } ?? .null,
                .text(nodeID.uuidString)
            ]
        )
    }

    // MARK: - Rooms

    func allRooms() async throws -> [IoTRoom] {
        let rows = try await database.query(
            "SELECT * FROM iot_rooms ORDER BY sort_order, name COLLATE NOCASE;"
        )
        return rows.compactMap(Self.room(from:))
    }

    func createRoom(_ room: IoTRoom) async throws {
        try await database.run(
            """
            INSERT INTO iot_rooms (id, name, sort_order, created_at)
            VALUES (?, ?, ?, ?);
            """,
            bindings: [
                .text(room.id.uuidString),
                .text(room.name),
                .integer(Int64(room.sortOrder)),
                .real(room.createdAt.timeIntervalSince1970)
            ]
        )
    }

    func renameRoom(id: UUID, name: String) async throws {
        try await database.run(
            "UPDATE iot_rooms SET name = ? WHERE id = ?;",
            bindings: [.text(name), .text(id.uuidString)]
        )
    }

    func deleteRoom(id: UUID) async throws {
        try await database.transaction { connection in
            try connection.run(
                "UPDATE iot_nodes SET room_id = NULL WHERE room_id = ?;",
                bindings: [.text(id.uuidString)]
            )
            try connection.run(
                "DELETE FROM iot_rooms WHERE id = ?;",
                bindings: [.text(id.uuidString)]
            )
        }
    }

    // MARK: - Scenes

    func allScenes() async throws -> [IoTScene] {
        let rows = try await database.query(
            "SELECT * FROM iot_scenes ORDER BY name COLLATE NOCASE;"
        )
        return rows.compactMap(Self.scene(from:))
    }

    func allSceneActions() async throws -> [IoTSceneAction] {
        let rows = try await database.query(
            """
            SELECT * FROM iot_scene_actions
            ORDER BY scene_id, sort_order, id;
            """
        )
        return rows.compactMap(Self.sceneAction(from:))
    }

    func createScene(_ scene: IoTScene, actions: [IoTSceneAction]) async throws {
        try await database.transaction { connection in
            try connection.run(
                """
                INSERT INTO iot_scenes (id, name, icon, created_at)
                VALUES (?, ?, ?, ?);
                """,
                bindings: [
                    .text(scene.id.uuidString),
                    .text(scene.name),
                    .text(scene.icon),
                    .real(scene.createdAt.timeIntervalSince1970)
                ]
            )

            for action in actions {
                try connection.run(
                    """
                    INSERT INTO iot_scene_actions (
                        id, scene_id, endpoint_id, raw_value, sort_order
                    ) VALUES (?, ?, ?, ?, ?);
                    """,
                    bindings: [
                        .text(action.id.uuidString),
                        .text(scene.id.uuidString),
                        .text(action.endpointID.uuidString),
                        .text(action.rawValue),
                        .integer(Int64(action.sortOrder))
                    ]
                )
            }
        }
    }

    func deleteScene(id: UUID) async throws {
        try await database.run(
            "DELETE FROM iot_scenes WHERE id = ?;",
            bindings: [.text(id.uuidString)]
        )
    }

    func renameScene(id: UUID, name: String, icon: String) async throws {
        try await database.run(
            "UPDATE iot_scenes SET name = ?, icon = ? WHERE id = ?;",
            bindings: [.text(name), .text(icon), .text(id.uuidString)]
        )
    }

    // MARK: - Schedules

    func allSchedules() async throws -> [IoTSchedule] {
        let rows = try await database.query(
            "SELECT * FROM iot_schedules ORDER BY hour, minute, name COLLATE NOCASE;"
        )
        return rows.compactMap(Self.schedule(from:))
    }

    func createSchedule(_ schedule: IoTSchedule) async throws {
        try await database.run(
            """
            INSERT INTO iot_schedules (
                id, name, scene_id, hour, minute, weekdays, enabled, last_run_at, created_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            bindings: [
                .text(schedule.id.uuidString),
                .text(schedule.name),
                .text(schedule.sceneID.uuidString),
                .integer(Int64(schedule.hour)),
                .integer(Int64(schedule.minute)),
                .integer(Int64(schedule.weekdayMask)),
                .integer(schedule.isEnabled ? 1 : 0),
                schedule.lastRunAt.map { .real($0.timeIntervalSince1970) } ?? .null,
                .real(schedule.createdAt.timeIntervalSince1970)
            ]
        )
    }

    func setScheduleEnabled(id: UUID, enabled: Bool) async throws {
        try await database.run(
            "UPDATE iot_schedules SET enabled = ? WHERE id = ?;",
            bindings: [.integer(enabled ? 1 : 0), .text(id.uuidString)]
        )
    }

    func deleteSchedule(id: UUID) async throws {
        try await database.run(
            "DELETE FROM iot_schedules WHERE id = ?;",
            bindings: [.text(id.uuidString)]
        )
    }

    func markScheduleRun(id: UUID, at date: Date) async throws {
        try await database.run(
            "UPDATE iot_schedules SET last_run_at = ? WHERE id = ?;",
            bindings: [.real(date.timeIntervalSince1970), .text(id.uuidString)]
        )
    }

    func deleteNode(id: UUID) async throws {
        try await database.run(
            "DELETE FROM iot_nodes WHERE id = ?;",
            bindings: [.text(id.uuidString)]
        )
    }

    func updateLastSeen(nodeID: UUID, at date: Date) async throws {
        try await database.run(
            "UPDATE iot_nodes SET last_seen_at = ? WHERE id = ?;",
            bindings: [.real(date.timeIntervalSince1970), .text(nodeID.uuidString)]
        )
    }

    // MARK: - Endpoints

    func allEndpoints() async throws -> [IoTEndpoint] {
        let rows = try await database.query(
            "SELECT * FROM iot_endpoints ORDER BY endpoint_key COLLATE NOCASE;"
        )
        return rows.compactMap(Self.endpoint(from:))
    }

    func upsertEndpoint(
        nodeID: UUID,
        key: String,
        name: String,
        kind: IoTEndpointKind,
        unit: String?,
        writable: Bool,
        at date: Date
    ) async throws -> IoTEndpoint {
        try await database.transaction { connection in
            try connection.run(
                """
                INSERT INTO iot_endpoints (
                    id, node_id, endpoint_key, name, kind, unit, writable, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(node_id, endpoint_key) DO UPDATE SET
                    name = excluded.name,
                    kind = excluded.kind,
                    unit = excluded.unit,
                    writable = excluded.writable,
                    updated_at = excluded.updated_at;
                """,
                bindings: [
                    .text(UUID().uuidString),
                    .text(nodeID.uuidString),
                    .text(key),
                    .text(name),
                    .text(kind.rawValue),
                    unit.map(SQLiteValue.text) ?? .null,
                    .integer(writable ? 1 : 0),
                    .real(date.timeIntervalSince1970)
                ]
            )

            let rows = try connection.query(
                """
                SELECT * FROM iot_endpoints
                WHERE node_id = ? AND endpoint_key = ?
                LIMIT 1;
                """,
                bindings: [.text(nodeID.uuidString), .text(key)]
            )

            guard let endpoint = rows.first.flatMap(Self.endpoint(from:)) else {
                throw IoTRepositoryError.missingRow
            }
            return endpoint
        }
    }

    // MARK: - State and history

    func saveState(endpointID: UUID, rawValue: String, at date: Date) async throws {
        try await database.run(
            """
            INSERT INTO iot_endpoint_state (endpoint_id, raw_value, updated_at)
            VALUES (?, ?, ?)
            ON CONFLICT(endpoint_id) DO UPDATE SET
                raw_value = excluded.raw_value,
                updated_at = excluded.updated_at;
            """,
            bindings: [
                .text(endpointID.uuidString),
                .text(rawValue),
                .real(date.timeIntervalSince1970)
            ]
        )
    }

    func states() async throws -> [UUID: IoTEndpointState] {
        let rows = try await database.query("SELECT * FROM iot_endpoint_state;")

        var result: [UUID: IoTEndpointState] = [:]
        for row in rows {
            guard let state = Self.state(from: row) else { continue }
            result[state.endpointID] = state
        }
        return result
    }

    func recordEvent(nodeID: UUID, topic: String, payload: String, at date: Date) async throws {
        try await database.run(
            """
            INSERT INTO iot_events (node_id, topic, payload, created_at)
            VALUES (?, ?, ?, ?);
            """,
            bindings: [
                .text(nodeID.uuidString),
                .text(topic),
                .text(payload),
                .real(date.timeIntervalSince1970)
            ]
        )
    }

    /// Keeps telemetry history bounded by both age and row count. The UI never
    /// loads this table into memory; retention exists for future history views.
    func pruneEvents(before cutoff: Date, maxCount: Int) async throws {
        guard maxCount > 0 else { return }

        try await database.transaction { connection in
            try connection.run(
                "DELETE FROM iot_events WHERE created_at < ?;",
                bindings: [.real(cutoff.timeIntervalSince1970)]
            )
            try connection.run(
                """
                DELETE FROM iot_events
                WHERE id NOT IN (
                    SELECT id FROM iot_events
                    ORDER BY created_at DESC
                    LIMIT ?
                );
                """,
                bindings: [.integer(Int64(maxCount))]
            )
        }
    }

    func eventCount() async throws -> Int {
        let rows = try await database.query("SELECT COUNT(*) AS count FROM iot_events;")
        guard case .integer(let count)? = rows.first?["count"] else { return 0 }
        return Int(count)
    }

    // MARK: - Commands

    func createCommand(_ command: IoTCommand) async throws {
        try await database.run(
            """
            INSERT INTO iot_commands (
                id, node_id, endpoint_key, payload, status, created_at, expires_at, acknowledged_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?);
            """,
            bindings: [
                .text(command.id.uuidString),
                .text(command.nodeID.uuidString),
                .text(command.endpointKey),
                .text(command.payload),
                .text(command.status.rawValue),
                .real(command.createdAt.timeIntervalSince1970),
                .real(command.expiresAt.timeIntervalSince1970),
                command.acknowledgedAt.map { .real($0.timeIntervalSince1970) } ?? .null
            ]
        )
    }

    func acknowledgeCommand(id: UUID, at date: Date) async throws {
        try await database.run(
            """
            UPDATE iot_commands
            SET status = 'acknowledged', acknowledged_at = ?
            WHERE id = ? AND status = 'pending';
            """,
            bindings: [.real(date.timeIntervalSince1970), .text(id.uuidString)]
        )
    }

    func pruneCommands(before cutoff: Date) async throws {
        try await database.run(
            "DELETE FROM iot_commands WHERE created_at < ?;",
            bindings: [.real(cutoff.timeIntervalSince1970)]
        )
    }

    func commandCount() async throws -> Int {
        let rows = try await database.query("SELECT COUNT(*) AS count FROM iot_commands;")
        guard case .integer(let count)? = rows.first?["count"] else { return 0 }
        return Int(count)
    }

    // MARK: - Mapping

    private static func node(from row: SQLiteRow) -> IoTNode? {
        guard let id = row.text("id").flatMap(UUID.init(uuidString:)),
              let clientID = row.text("client_id"),
              let name = row.text("name"),
              let createdAt = row.double("created_at") else {
            return nil
        }

        return IoTNode(
            id: id,
            clientID: clientID,
            name: name,
            createdAt: Date(timeIntervalSince1970: createdAt),
            lastSeenAt: row.double("last_seen_at").map(Date.init(timeIntervalSince1970:)),
            revokedAt: row.double("revoked_at").map(Date.init(timeIntervalSince1970:)),
            roomID: row.text("room_id").flatMap(UUID.init(uuidString:))
        )
    }

    private static func room(from row: SQLiteRow) -> IoTRoom? {
        guard let id = row.text("id").flatMap(UUID.init(uuidString:)),
              let name = row.text("name"),
              let createdAt = row.double("created_at") else {
            return nil
        }

        return IoTRoom(
            id: id,
            name: name,
            sortOrder: Int(row.int64("sort_order") ?? 0),
            createdAt: Date(timeIntervalSince1970: createdAt)
        )
    }

    private static func scene(from row: SQLiteRow) -> IoTScene? {
        guard let id = row.text("id").flatMap(UUID.init(uuidString:)),
              let name = row.text("name"),
              let createdAt = row.double("created_at") else {
            return nil
        }

        return IoTScene(
            id: id,
            name: name,
            icon: row.text("icon") ?? "sparkles",
            createdAt: Date(timeIntervalSince1970: createdAt)
        )
    }

    private static func sceneAction(from row: SQLiteRow) -> IoTSceneAction? {
        guard let id = row.text("id").flatMap(UUID.init(uuidString:)),
              let sceneID = row.text("scene_id").flatMap(UUID.init(uuidString:)),
              let endpointID = row.text("endpoint_id").flatMap(UUID.init(uuidString:)),
              let rawValue = row.text("raw_value") else {
            return nil
        }

        return IoTSceneAction(
            id: id,
            sceneID: sceneID,
            endpointID: endpointID,
            rawValue: rawValue,
            sortOrder: Int(row.int64("sort_order") ?? 0)
        )
    }

    private static func schedule(from row: SQLiteRow) -> IoTSchedule? {
        guard let id = row.text("id").flatMap(UUID.init(uuidString:)),
              let name = row.text("name"),
              let sceneID = row.text("scene_id").flatMap(UUID.init(uuidString:)),
              let hour = row.int64("hour"),
              let minute = row.int64("minute"),
              let weekdayMask = row.int64("weekdays"),
              let createdAt = row.double("created_at") else {
            return nil
        }

        return IoTSchedule(
            id: id,
            name: name,
            sceneID: sceneID,
            hour: Int(hour),
            minute: Int(minute),
            weekdays: IoTSchedule.weekdays(from: Int(weekdayMask)),
            isEnabled: (row.int64("enabled") ?? 0) != 0,
            lastRunAt: row.double("last_run_at").map(Date.init(timeIntervalSince1970:)),
            createdAt: Date(timeIntervalSince1970: createdAt)
        )
    }

    private static func endpoint(from row: SQLiteRow) -> IoTEndpoint? {
        guard let id = row.text("id").flatMap(UUID.init(uuidString:)),
              let nodeID = row.text("node_id").flatMap(UUID.init(uuidString:)),
              let key = row.text("endpoint_key"),
              let name = row.text("name"),
              let kindRaw = row.text("kind"),
              let kind = IoTEndpointKind(rawValue: kindRaw),
              let updatedAt = row.double("updated_at") else {
            return nil
        }

        return IoTEndpoint(
            id: id,
            nodeID: nodeID,
            key: key,
            name: name,
            kind: kind,
            unit: row.text("unit"),
            isWritable: (row.int64("writable") ?? 0) != 0,
            updatedAt: Date(timeIntervalSince1970: updatedAt)
        )
    }

    private static func state(from row: SQLiteRow) -> IoTEndpointState? {
        guard let endpointID = row.text("endpoint_id").flatMap(UUID.init(uuidString:)),
              let rawValue = row.text("raw_value"),
              let updatedAt = row.double("updated_at") else {
            return nil
        }

        return IoTEndpointState(
            endpointID: endpointID,
            rawValue: rawValue,
            updatedAt: Date(timeIntervalSince1970: updatedAt)
        )
    }
}

private extension SQLiteRow {
    func text(_ key: String) -> String? {
        if case .text(let value)? = self[key] { return value }
        return nil
    }

    func int64(_ key: String) -> Int64? {
        if case .integer(let value)? = self[key] { return value }
        return nil
    }

    func double(_ key: String) -> Double? {
        switch self[key] {
        case .real(let value)?:
            return value
        case .integer(let value)?:
            return Double(value)
        default:
            return nil
        }
    }
}
