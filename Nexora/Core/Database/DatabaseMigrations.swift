import Foundation

enum DatabaseMigrations {
    /// Ordered, append-only list of schema migrations.
    static let all: [Migration] = [
        clipboardItemsV1,
        filesIndexV2,
        notesV3,
        devicesV4,
        iotV5,
        iotAutomationV6
    ]

    private static let clipboardItemsV1 = Migration(
        version: 1,
        name: "create_clipboard_items",
        statements: [
            """
            CREATE TABLE clipboard_items (
                id TEXT PRIMARY KEY NOT NULL,
                kind TEXT NOT NULL,
                text_content TEXT,
                rich_text_rtf BLOB,
                file_paths TEXT NOT NULL DEFAULT '[]',
                color_hex TEXT,
                attachment_file_name TEXT,
                byte_size INTEGER NOT NULL DEFAULT 0,
                source_app_name TEXT,
                source_app_bundle_id TEXT,
                created_at REAL NOT NULL,
                is_pinned INTEGER NOT NULL DEFAULT 0
            );
            """,
            """
            CREATE INDEX idx_clipboard_items_created_at
            ON clipboard_items (created_at DESC);
            """,
            """
            CREATE INDEX idx_clipboard_items_pinned
            ON clipboard_items (is_pinned);
            """
        ]
    )

    private static let filesIndexV2 = Migration(
        version: 2,
        name: "create_files_index",
        statements: [
            """
            CREATE TABLE indexed_files (
                relative_path TEXT PRIMARY KEY NOT NULL,
                name TEXT NOT NULL,
                kind TEXT NOT NULL,
                mime_type TEXT,
                byte_size INTEGER NOT NULL DEFAULT 0,
                modified_at REAL NOT NULL,
                is_directory INTEGER NOT NULL DEFAULT 0,
                availability TEXT NOT NULL DEFAULT 'unknown',
                offline_policy TEXT NOT NULL DEFAULT 'onDemand',
                section TEXT NOT NULL DEFAULT 'other',
                is_favorite INTEGER NOT NULL DEFAULT 0,
                indexed_at REAL NOT NULL,
                scan_token INTEGER NOT NULL DEFAULT 0
            );
            """,
            """
            CREATE INDEX idx_indexed_files_name
            ON indexed_files (name COLLATE NOCASE);
            """,
            """
            CREATE INDEX idx_indexed_files_modified_at
            ON indexed_files (modified_at DESC);
            """,
            """
            CREATE INDEX idx_indexed_files_section
            ON indexed_files (section);
            """,
            """
            CREATE INDEX idx_indexed_files_favorite
            ON indexed_files (is_favorite);
            """,
            """
            CREATE TABLE file_index_state (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                root_path TEXT,
                last_indexed_at REAL,
                file_count INTEGER NOT NULL DEFAULT 0,
                scan_token INTEGER NOT NULL DEFAULT 0
            );
            """,
            """
            INSERT INTO file_index_state (id, scan_token) VALUES (1, 0);
            """
        ]
    )

    private static let notesV3 = Migration(
        version: 3,
        name: "create_notes_cache",
        statements: [
            """
            CREATE TABLE notes (
                id TEXT PRIMARY KEY NOT NULL,
                source TEXT NOT NULL DEFAULT 'appleNotes',
                source_note_id TEXT NOT NULL,
                title TEXT NOT NULL DEFAULT '',
                content_html TEXT NOT NULL DEFAULT '',
                plain_text TEXT NOT NULL DEFAULT '',
                folder_id TEXT,
                folder_name TEXT,
                created_at REAL NOT NULL,
                modified_at REAL NOT NULL,
                source_modified_at REAL NOT NULL,
                revision INTEGER NOT NULL DEFAULT 1,
                sync_status TEXT NOT NULL DEFAULT 'synced',
                last_synced_at REAL,
                remote_title TEXT,
                remote_content_html TEXT,
                remote_modified_at REAL,
                last_error TEXT
            );
            """,
            """
            CREATE UNIQUE INDEX idx_notes_source_note
            ON notes (source, source_note_id);
            """,
            """
            CREATE INDEX idx_notes_folder
            ON notes (folder_id);
            """,
            """
            CREATE INDEX idx_notes_modified_at
            ON notes (modified_at DESC);
            """,
            """
            CREATE INDEX idx_notes_sync_status
            ON notes (sync_status);
            """,
            """
            CREATE TABLE note_folders (
                source TEXT NOT NULL,
                source_folder_id TEXT NOT NULL,
                name TEXT NOT NULL,
                account_name TEXT,
                synced_at REAL NOT NULL,
                PRIMARY KEY (source, source_folder_id)
            );
            """,
            """
            CREATE INDEX idx_note_folders_name
            ON note_folders (name COLLATE NOCASE);
            """,
            """
            CREATE TABLE note_sync_state (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                last_synced_at REAL,
                note_count INTEGER NOT NULL DEFAULT 0,
                permission_state TEXT NOT NULL DEFAULT 'unknown',
                last_error TEXT
            );
            """,
            """
            INSERT OR IGNORE INTO note_sync_state (id) VALUES (1);
            """
        ]
    )

    private static let devicesV4 = Migration(
        version: 4,
        name: "create_devices",
        statements: [
            """
            CREATE TABLE devices (
                id TEXT PRIMARY KEY NOT NULL,
                name TEXT NOT NULL,
                platform TEXT NOT NULL,
                status TEXT NOT NULL DEFAULT 'active',
                capabilities TEXT NOT NULL DEFAULT 'status',
                note TEXT,
                created_at REAL NOT NULL,
                last_seen_at REAL,
                revoked_at REAL
            );
            """,
            """
            CREATE INDEX idx_devices_status
            ON devices (status, last_seen_at DESC);
            """,
            """
            CREATE TABLE device_credentials (
                id TEXT PRIMARY KEY NOT NULL,
                device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
                token_hash TEXT NOT NULL UNIQUE,
                created_at REAL NOT NULL,
                last_used_at REAL,
                revoked_at REAL
            );
            """,
            """
            CREATE INDEX idx_device_credentials_device
            ON device_credentials (device_id, revoked_at);
            """,
            """
            CREATE TABLE device_pairing_codes (
                id TEXT PRIMARY KEY NOT NULL,
                code_hash TEXT NOT NULL UNIQUE,
                created_at REAL NOT NULL,
                expires_at REAL NOT NULL,
                consumed_at REAL
            );
            """,
            """
            CREATE INDEX idx_device_pairing_codes_expires
            ON device_pairing_codes (expires_at);
            """
        ]
    )

    private static let iotV5 = Migration(
        version: 5,
        name: "create_iot",
        statements: [
            """
            CREATE TABLE iot_nodes (
                id TEXT PRIMARY KEY NOT NULL,
                client_id TEXT NOT NULL UNIQUE,
                name TEXT NOT NULL,
                token_hash TEXT NOT NULL,
                created_at REAL NOT NULL,
                last_seen_at REAL,
                revoked_at REAL
            );
            """,
            """
            CREATE TABLE iot_endpoints (
                id TEXT PRIMARY KEY NOT NULL,
                node_id TEXT NOT NULL REFERENCES iot_nodes(id) ON DELETE CASCADE,
                endpoint_key TEXT NOT NULL,
                name TEXT NOT NULL,
                kind TEXT NOT NULL DEFAULT 'toggle',
                unit TEXT,
                writable INTEGER NOT NULL DEFAULT 1,
                updated_at REAL NOT NULL,
                UNIQUE(node_id, endpoint_key)
            );
            """,
            """
            CREATE INDEX idx_iot_endpoints_node
            ON iot_endpoints (node_id, endpoint_key);
            """,
            """
            CREATE TABLE iot_endpoint_state (
                endpoint_id TEXT PRIMARY KEY NOT NULL
                    REFERENCES iot_endpoints(id) ON DELETE CASCADE,
                raw_value TEXT NOT NULL,
                updated_at REAL NOT NULL
            );
            """,
            """
            CREATE TABLE iot_events (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                node_id TEXT NOT NULL,
                topic TEXT NOT NULL,
                payload TEXT NOT NULL,
                created_at REAL NOT NULL
            );
            """,
            """
            CREATE INDEX idx_iot_events_created
            ON iot_events (created_at);
            """,
            """
            CREATE TABLE iot_commands (
                id TEXT PRIMARY KEY NOT NULL,
                node_id TEXT NOT NULL,
                endpoint_key TEXT NOT NULL,
                payload TEXT NOT NULL,
                status TEXT NOT NULL,
                created_at REAL NOT NULL,
                expires_at REAL NOT NULL,
                acknowledged_at REAL
            );
            """,
            """
            CREATE INDEX idx_iot_commands_created
            ON iot_commands (created_at);
            """
        ]
    )

    private static let iotAutomationV6 = Migration(
        version: 6,
        name: "add_iot_automation",
        statements: [
            """
            CREATE TABLE iot_rooms (
                id TEXT PRIMARY KEY NOT NULL,
                name TEXT NOT NULL,
                sort_order INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL
            );
            """,
            """
            CREATE INDEX idx_iot_rooms_order
            ON iot_rooms (sort_order, name COLLATE NOCASE);
            """,
            """
            ALTER TABLE iot_nodes ADD COLUMN room_id TEXT;
            """,
            """
            CREATE INDEX idx_iot_nodes_room
            ON iot_nodes (room_id);
            """,
            """
            CREATE TABLE iot_scenes (
                id TEXT PRIMARY KEY NOT NULL,
                name TEXT NOT NULL,
                icon TEXT NOT NULL DEFAULT 'sparkles',
                created_at REAL NOT NULL
            );
            """,
            """
            CREATE TABLE iot_scene_actions (
                id TEXT PRIMARY KEY NOT NULL,
                scene_id TEXT NOT NULL REFERENCES iot_scenes(id) ON DELETE CASCADE,
                endpoint_id TEXT NOT NULL REFERENCES iot_endpoints(id) ON DELETE CASCADE,
                raw_value TEXT NOT NULL,
                sort_order INTEGER NOT NULL DEFAULT 0
            );
            """,
            """
            CREATE INDEX idx_iot_scene_actions_scene
            ON iot_scene_actions (scene_id, sort_order);
            """,
            """
            CREATE INDEX idx_iot_scene_actions_endpoint
            ON iot_scene_actions (endpoint_id);
            """,
            """
            CREATE TABLE iot_schedules (
                id TEXT PRIMARY KEY NOT NULL,
                name TEXT NOT NULL,
                scene_id TEXT NOT NULL REFERENCES iot_scenes(id) ON DELETE CASCADE,
                hour INTEGER NOT NULL,
                minute INTEGER NOT NULL,
                weekdays INTEGER NOT NULL,
                enabled INTEGER NOT NULL DEFAULT 1,
                last_run_at REAL,
                created_at REAL NOT NULL
            );
            """,
            """
            CREATE INDEX idx_iot_schedules_scene
            ON iot_schedules (scene_id);
            """
        ]
    )
}
