import Foundation

/// A credential row as stored in SQLite.
///
/// Only the hash is persisted; the plaintext token is returned to the caller
/// once by `DevicesService` and never stored.
struct StoredDeviceCredential: Equatable, Sendable {
    let id: UUID
    let deviceID: UUID
    let tokenHash: String
    let createdAt: Date
    let lastUsedAt: Date?
    let revokedAt: Date?
}

struct StoredPairingCode: Equatable, Sendable {
    let id: UUID
    let codeHash: String
    let createdAt: Date
    let expiresAt: Date
    let consumedAt: Date?
}

/// Persists paired devices, credential hashes, and one-time pairing codes.
///
/// The repository never generates secrets and never sees plaintext credentials
/// after pairing; hashing and issuance belong to the services.
actor DevicesRepository {
    private let database: DatabaseManager

    init(database: DatabaseManager) {
        self.database = database
    }

    // MARK: - Devices

    func allDevices() async throws -> [Device] {
        let rows = try await database.query(
            """
            SELECT * FROM devices
            ORDER BY CASE status WHEN 'active' THEN 0 ELSE 1 END,
                     COALESCE(last_seen_at, created_at) DESC,
                     name COLLATE NOCASE;
            """
        )

        return rows.compactMap(Self.device(from:))
    }

    func device(id: UUID) async throws -> Device? {
        let rows = try await database.query(
            "SELECT * FROM devices WHERE id = ? LIMIT 1;",
            bindings: [.text(id.uuidString)]
        )

        return rows.first.flatMap(Self.device(from:))
    }

    /// Updates an existing device. A plain UPDATE is deliberate: if the row was
    /// deleted concurrently, it must not be resurrected without credentials.
    func save(_ device: Device) async throws {
        try await database.run(
            """
            UPDATE devices
            SET name = ?, platform = ?, status = ?, capabilities = ?,
                note = ?, last_seen_at = ?, revoked_at = ?
            WHERE id = ?;
            """,
            bindings: [
                .text(device.name),
                .text(device.platform.rawValue),
                .text(device.status.rawValue),
                .text(Self.serialize(device.capabilities)),
                device.note.map(SQLiteValue.text) ?? .null,
                device.lastSeenAt.map { .real($0.timeIntervalSince1970) } ?? .null,
                device.revokedAt.map { .real($0.timeIntervalSince1970) } ?? .null,
                .text(device.id.uuidString)
            ]
        )
    }

    /// Creates the device and its first credential in one transaction.
    func create(_ device: Device, credential: StoredDeviceCredential) async throws {
        try await database.transaction { connection in
            try connection.run(
                """
                INSERT INTO devices (
                    id, name, platform, status, capabilities, note,
                    created_at, last_seen_at, revoked_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                bindings: Self.bindings(for: device)
            )

            try connection.run(Self.insertCredentialSQL, bindings: Self.bindings(for: credential))
        }
    }

    func delete(id: UUID) async throws {
        try await database.run(
            "DELETE FROM devices WHERE id = ?;",
            bindings: [.text(id.uuidString)]
        )
    }

    /// Marks the device revoked and disables every credential atomically, so a
    /// revocation can never leave a usable token behind.
    func revokeDevice(_ device: Device, at date: Date) async throws {
        try await database.transaction { connection in
            try connection.run(
                """
                UPDATE devices
                SET name = ?, platform = ?, status = ?, capabilities = ?,
                    note = ?, last_seen_at = ?, revoked_at = ?
                WHERE id = ?;
                """,
                bindings: [
                    .text(device.name),
                    .text(device.platform.rawValue),
                    .text(device.status.rawValue),
                    .text(Self.serialize(device.capabilities)),
                    device.note.map(SQLiteValue.text) ?? .null,
                    device.lastSeenAt.map { .real($0.timeIntervalSince1970) } ?? .null,
                    .real(date.timeIntervalSince1970),
                    .text(device.id.uuidString)
                ]
            )

            try connection.run(
                """
                UPDATE device_credentials
                SET revoked_at = ?
                WHERE device_id = ? AND revoked_at IS NULL;
                """,
                bindings: [.real(date.timeIntervalSince1970), .text(device.id.uuidString)]
            )
        }
    }

    func deviceCount() async throws -> Int {
        let rows = try await database.query("SELECT COUNT(*) AS count FROM devices;")

        guard case .integer(let count)? = rows.first?["count"] else { return 0 }
        return Int(count)
    }

    // MARK: - Credentials

    func insertCredential(_ credential: StoredDeviceCredential) async throws {
        try await database.run(
            Self.insertCredentialSQL,
            bindings: Self.bindings(for: credential)
        )
    }

    func credential(tokenHash: String) async throws -> StoredDeviceCredential? {
        let rows = try await database.query(
            "SELECT * FROM device_credentials WHERE token_hash = ? LIMIT 1;",
            bindings: [.text(tokenHash)]
        )

        return rows.first.flatMap(Self.credential(from:))
    }

    func activeCredential(deviceID: UUID) async throws -> StoredDeviceCredential? {
        let rows = try await database.query(
            """
            SELECT * FROM device_credentials
            WHERE device_id = ? AND revoked_at IS NULL
            ORDER BY created_at DESC
            LIMIT 1;
            """,
            bindings: [.text(deviceID.uuidString)]
        )

        return rows.first.flatMap(Self.credential(from:))
    }

    /// Revokes every active credential for the device and installs a new one.
    func replaceCredential(
        deviceID: UUID,
        credential: StoredDeviceCredential,
        at date: Date
    ) async throws {
        try await database.transaction { connection in
            try connection.run(
                """
                UPDATE device_credentials
                SET revoked_at = ?
                WHERE device_id = ? AND revoked_at IS NULL;
                """,
                bindings: [.real(date.timeIntervalSince1970), .text(deviceID.uuidString)]
            )

            try connection.run(Self.insertCredentialSQL, bindings: Self.bindings(for: credential))
        }
    }

    func revokeCredentials(deviceID: UUID, at date: Date) async throws {
        try await database.run(
            """
            UPDATE device_credentials
            SET revoked_at = ?
            WHERE device_id = ? AND revoked_at IS NULL;
            """,
            bindings: [.real(date.timeIntervalSince1970), .text(deviceID.uuidString)]
        )
    }

    func recordUse(credentialID: UUID, deviceID: UUID, at date: Date) async throws {
        try await database.transaction { connection in
            try connection.run(
                "UPDATE device_credentials SET last_used_at = ? WHERE id = ?;",
                bindings: [.real(date.timeIntervalSince1970), .text(credentialID.uuidString)]
            )

            try connection.run(
                "UPDATE devices SET last_seen_at = ? WHERE id = ?;",
                bindings: [.real(date.timeIntervalSince1970), .text(deviceID.uuidString)]
            )
        }
    }

    // MARK: - Pairing codes

    func insertPairingCode(_ code: StoredPairingCode) async throws {
        try await database.run(
            Self.insertPairingCodeSQL,
            bindings: Self.bindings(for: code)
        )
    }

    /// Invalidates every unused code and inserts the new one atomically.
    ///
    /// This is what guarantees "one active code" even if two generate requests
    /// race: the database serializes the transactions.
    func replacePairingCode(_ code: StoredPairingCode, at date: Date) async throws {
        try await database.transaction { connection in
            try connection.run(
                """
                UPDATE device_pairing_codes
                SET consumed_at = ?
                WHERE consumed_at IS NULL;
                """,
                bindings: [.real(date.timeIntervalSince1970)]
            )

            try connection.run(
                Self.insertPairingCodeSQL,
                bindings: Self.bindings(for: code)
            )
        }
    }

    func pairingCode(codeHash: String) async throws -> StoredPairingCode? {
        let rows = try await database.query(
            "SELECT * FROM device_pairing_codes WHERE code_hash = ? LIMIT 1;",
            bindings: [.text(codeHash)]
        )

        return rows.first.flatMap(Self.pairingCode(from:))
    }

    /// Marks the code used only if it is still unused. Returns whether this
    /// caller won the race, so a code can never pair two devices.
    func consumePairingCode(id: UUID, at date: Date) async throws -> Bool {
        try await database.transaction { connection in
            try connection.run(
                """
                UPDATE device_pairing_codes
                SET consumed_at = ?
                WHERE id = ? AND consumed_at IS NULL;
                """,
                bindings: [.real(date.timeIntervalSince1970), .text(id.uuidString)]
            )

            let rows = try connection.query("SELECT changes() AS changed;")
            return (rows.first?.int64("changed") ?? 0) > 0
        }
    }

    func invalidateActivePairingCodes(at date: Date) async throws {
        try await database.run(
            """
            UPDATE device_pairing_codes
            SET consumed_at = ?
            WHERE consumed_at IS NULL;
            """,
            bindings: [.real(date.timeIntervalSince1970)]
        )
    }

    /// Removes expired codes and used codes older than a day.
    ///
    /// Recently used codes are kept briefly so a repeated attempt reports
    /// "already used" instead of "not valid". The hash is useless once consumed.
    func prunePairingCodes(at date: Date) async throws {
        try await database.run(
            """
            DELETE FROM device_pairing_codes
            WHERE expires_at < ?
               OR (consumed_at IS NOT NULL AND consumed_at < ?);
            """,
            bindings: [
                .real(date.timeIntervalSince1970),
                .real(date.addingTimeInterval(-86_400).timeIntervalSince1970)
            ]
        )
    }

    func pairingCodeCount() async throws -> Int {
        let rows = try await database.query(
            "SELECT COUNT(*) AS count FROM device_pairing_codes;"
        )

        guard case .integer(let count)? = rows.first?["count"] else { return 0 }
        return Int(count)
    }

    // MARK: - Mapping

    private static let insertCredentialSQL = """
        INSERT INTO device_credentials (
            id, device_id, token_hash, created_at, last_used_at, revoked_at
        ) VALUES (?, ?, ?, ?, ?, ?);
        """

    private static let insertPairingCodeSQL = """
        INSERT INTO device_pairing_codes (
            id, code_hash, created_at, expires_at, consumed_at
        ) VALUES (?, ?, ?, ?, ?);
        """

    private static func bindings(for code: StoredPairingCode) -> [SQLiteValue] {
        [
            .text(code.id.uuidString),
            .text(code.codeHash),
            .real(code.createdAt.timeIntervalSince1970),
            .real(code.expiresAt.timeIntervalSince1970),
            code.consumedAt.map { .real($0.timeIntervalSince1970) } ?? .null
        ]
    }

    private static func bindings(for device: Device) -> [SQLiteValue] {
        [
            .text(device.id.uuidString),
            .text(device.name),
            .text(device.platform.rawValue),
            .text(device.status.rawValue),
            .text(serialize(device.capabilities)),
            device.note.map(SQLiteValue.text) ?? .null,
            .real(device.createdAt.timeIntervalSince1970),
            device.lastSeenAt.map { .real($0.timeIntervalSince1970) } ?? .null,
            device.revokedAt.map { .real($0.timeIntervalSince1970) } ?? .null
        ]
    }

    private static func bindings(for credential: StoredDeviceCredential) -> [SQLiteValue] {
        [
            .text(credential.id.uuidString),
            .text(credential.deviceID.uuidString),
            .text(credential.tokenHash),
            .real(credential.createdAt.timeIntervalSince1970),
            credential.lastUsedAt.map { .real($0.timeIntervalSince1970) } ?? .null,
            credential.revokedAt.map { .real($0.timeIntervalSince1970) } ?? .null
        ]
    }

    static func serialize(_ capabilities: Set<DeviceCapability>) -> String {
        capabilities
            .map(\.rawValue)
            .sorted()
            .joined(separator: ",")
    }

    static func deserialize(_ value: String) -> Set<DeviceCapability> {
        Set(
            value
                .split(separator: ",")
                .compactMap { DeviceCapability(rawValue: String($0)) }
        )
    }

    private static func device(from row: SQLiteRow) -> Device? {
        guard let idString = row.text("id"),
              let id = UUID(uuidString: idString),
              let name = row.text("name"),
              let platform = row.text("platform").flatMap(DevicePlatform.init(rawValue:)),
              let status = row.text("status").flatMap(DeviceStatus.init(rawValue:)),
              let createdAt = row.double("created_at") else {
            return nil
        }

        return Device(
            id: id,
            name: name,
            platform: platform,
            status: status,
            capabilities: deserialize(row.text("capabilities") ?? ""),
            note: row.text("note"),
            createdAt: Date(timeIntervalSince1970: createdAt),
            lastSeenAt: row.double("last_seen_at").map(Date.init(timeIntervalSince1970:)),
            revokedAt: row.double("revoked_at").map(Date.init(timeIntervalSince1970:))
        )
    }

    private static func credential(from row: SQLiteRow) -> StoredDeviceCredential? {
        guard let idString = row.text("id"),
              let id = UUID(uuidString: idString),
              let deviceIDString = row.text("device_id"),
              let deviceID = UUID(uuidString: deviceIDString),
              let tokenHash = row.text("token_hash"),
              let createdAt = row.double("created_at") else {
            return nil
        }

        return StoredDeviceCredential(
            id: id,
            deviceID: deviceID,
            tokenHash: tokenHash,
            createdAt: Date(timeIntervalSince1970: createdAt),
            lastUsedAt: row.double("last_used_at").map(Date.init(timeIntervalSince1970:)),
            revokedAt: row.double("revoked_at").map(Date.init(timeIntervalSince1970:))
        )
    }

    private static func pairingCode(from row: SQLiteRow) -> StoredPairingCode? {
        guard let idString = row.text("id"),
              let id = UUID(uuidString: idString),
              let codeHash = row.text("code_hash"),
              let createdAt = row.double("created_at"),
              let expiresAt = row.double("expires_at") else {
            return nil
        }

        return StoredPairingCode(
            id: id,
            codeHash: codeHash,
            createdAt: Date(timeIntervalSince1970: createdAt),
            expiresAt: Date(timeIntervalSince1970: expiresAt),
            consumedAt: row.double("consumed_at").map(Date.init(timeIntervalSince1970:))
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
