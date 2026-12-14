@testable import Nexora
import XCTest

final class IoTAutomationTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var repository: IoTRepository!

    override func setUp() async throws {
        try await super.setUp()

        directory = try TestSupport.makeTemporaryDirectory()
        database = DatabaseManager(
            databaseURL: directory.appendingPathComponent("automation.sqlite"),
            migrations: DatabaseMigrations.all,
            logger: TestLogger()
        )
        try await database.initialize()
        repository = IoTRepository(database: database)
    }

    override func tearDown() async throws {
        await database.close()

        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }

        try await super.tearDown()
    }

    // MARK: - Schema

    func testSchemaVersionSixAddsAutomationTables() async throws {
        let version = try await database.schemaVersion()
        XCTAssertEqual(version, 6)

        let rows = try await database.query(
            "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name;"
        )
        let tableNames = rows.compactMap { row -> String? in
            if case .text(let name)? = row["name"] { return name }
            return nil
        }

        for table in [
            "iot_rooms",
            "iot_scenes",
            "iot_scene_actions",
            "iot_schedules"
        ] {
            XCTAssertTrue(tableNames.contains(table), "Missing table \(table)")
        }

        let columns = try await database.query("PRAGMA table_info(iot_nodes);")
        let columnNames = columns.compactMap { row -> String? in
            if case .text(let name)? = row["name"] { return name }
            return nil
        }
        XCTAssertTrue(columnNames.contains("room_id"))
    }

    // MARK: - Rooms

    func testRoomLifecycleAndNodeAssignment() async throws {
        let room = IoTRoom(
            id: UUID(),
            name: "Living Room",
            sortOrder: 0,
            createdAt: Date(timeIntervalSince1970: 1_000)
        )
        try await repository.createRoom(room)

        let node = makeNode(clientID: "esp32-living", name: "Living", roomID: room.id)
        try await repository.createNode(node, tokenHash: "hash")

        var storedRooms = try await repository.allRooms()
        XCTAssertEqual(storedRooms.map(\.name), ["Living Room"])

        var storedNodes = try await repository.allNodes()
        XCTAssertEqual(storedNodes.first?.roomID, room.id)

        try await repository.assignRoom(nodeID: node.id, roomID: nil)
        storedNodes = try await repository.allNodes()
        XCTAssertNil(storedNodes.first?.roomID)

        try await repository.assignRoom(nodeID: node.id, roomID: room.id)
        try await repository.deleteRoom(id: room.id)

        storedRooms = try await repository.allRooms()
        XCTAssertTrue(storedRooms.isEmpty)
        storedNodes = try await repository.allNodes()
        XCTAssertNil(storedNodes.first?.roomID, "Deleting a room clears node assignments")
    }

    // MARK: - Scenes

    func testScenePersistsActionsAndCascadesOnDelete() async throws {
        let scene = IoTScene(
            id: UUID(),
            name: "Good Night",
            icon: "moon.stars",
            createdAt: Date(timeIntervalSince1970: 2_000)
        )
        let device = makeNode(clientID: "esp32-bed", name: "Bedroom")
        try await repository.createNode(device, tokenHash: "hash")

        let light = try await repository.upsertEndpoint(
            nodeID: device.id,
            key: "light",
            name: "Light",
            kind: .toggle,
            unit: nil,
            writable: true,
            at: Date()
        )
        let curtain = try await repository.upsertEndpoint(
            nodeID: device.id,
            key: "curtain",
            name: "Curtain",
            kind: .number,
            unit: "%",
            writable: true,
            at: Date()
        )

        let actions = [
            IoTSceneAction(
                id: UUID(),
                sceneID: scene.id,
                endpointID: light.id,
                rawValue: "false",
                sortOrder: 0
            ),
            IoTSceneAction(
                id: UUID(),
                sceneID: scene.id,
                endpointID: curtain.id,
                rawValue: "100",
                sortOrder: 1
            )
        ]

        try await repository.createScene(scene, actions: actions)

        let storedScenes = try await repository.allScenes()
        XCTAssertEqual(storedScenes.map(\.name), ["Good Night"])

        let storedActions = try await repository.allSceneActions()
        XCTAssertEqual(storedActions.count, 2)
        XCTAssertEqual(storedActions.first?.value, .boolean(false))

        try await repository.deleteScene(id: scene.id)

        let remainingScenes = try await repository.allScenes()
        let remainingActions = try await repository.allSceneActions()
        XCTAssertTrue(remainingScenes.isEmpty)
        XCTAssertTrue(remainingActions.isEmpty, "Scene actions are removed with the scene")
    }

    // MARK: - Schedules

    func testScheduleLifecycleAndWeekdayMask() async throws {
        let scene = IoTScene(id: UUID(), name: "Morning", icon: "sun.max", createdAt: Date())
        try await repository.createScene(scene, actions: [])

        let weekdays: Set<Int> = [2, 3, 4, 5, 6]
        let schedule = IoTSchedule(
            id: UUID(),
            name: "Weekday sunrise",
            sceneID: scene.id,
            hour: 6,
            minute: 30,
            weekdays: weekdays,
            isEnabled: true,
            lastRunAt: nil,
            createdAt: Date(timeIntervalSince1970: 3_000)
        )
        try await repository.createSchedule(schedule)

        var stored = try await repository.allSchedules()
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored.first?.weekdays, weekdays)
        XCTAssertEqual(stored.first?.weekdayMask, 62)

        try await repository.setScheduleEnabled(id: schedule.id, enabled: false)
        stored = try await repository.allSchedules()
        XCTAssertEqual(stored.first?.isEnabled, false)

        let runDate = Date(timeIntervalSince1970: 5_000)
        try await repository.markScheduleRun(id: schedule.id, at: runDate)
        stored = try await repository.allSchedules()
        XCTAssertEqual(stored.first?.lastRunAt, runDate)

        try await repository.deleteScene(id: scene.id)
        stored = try await repository.allSchedules()
        XCTAssertTrue(stored.isEmpty, "Deleting a scene cascades to its schedules")
    }

    // MARK: - Schedule model

    func testScheduleIsDueOnlyInMatchingEnabledMinute() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))

        let schedule = IoTSchedule(
            id: UUID(),
            name: "Evening",
            sceneID: UUID(),
            hour: 19,
            minute: 45,
            weekdays: [2], // Monday
            isEnabled: true,
            lastRunAt: nil,
            createdAt: Date()
        )

        // Monday 2026-12-07 19:45 UTC
        let mondayAtTime = try makeDate(
            year: 2026, month: 12, day: 7, hour: 19, minute: 45, calendar: calendar
        )
        XCTAssertTrue(schedule.isDue(at: mondayAtTime, calendar: calendar))

        let mondayOtherMinute = try makeDate(
            year: 2026, month: 12, day: 7, hour: 19, minute: 46, calendar: calendar
        )
        XCTAssertFalse(schedule.isDue(at: mondayOtherMinute, calendar: calendar))

        // Tuesday is not selected.
        let tuesdayAtTime = try makeDate(
            year: 2026, month: 12, day: 8, hour: 19, minute: 45, calendar: calendar
        )
        XCTAssertFalse(schedule.isDue(at: tuesdayAtTime, calendar: calendar))

        var alreadyRun = schedule
        alreadyRun.lastRunAt = mondayAtTime.addingTimeInterval(5)
        XCTAssertFalse(
            alreadyRun.isDue(at: mondayAtTime.addingTimeInterval(20), calendar: calendar),
            "A schedule runs at most once per minute"
        )

        var disabled = schedule
        disabled.isEnabled = false
        XCTAssertFalse(disabled.isDue(at: mondayAtTime, calendar: calendar))
    }

    func testScheduleNextRunFindsNextSelectedWeekday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))

        let schedule = IoTSchedule(
            id: UUID(),
            name: "Weekday morning",
            sceneID: UUID(),
            hour: 7,
            minute: 0,
            weekdays: [2, 3, 4, 5, 6], // Mon-Fri
            isEnabled: true,
            lastRunAt: nil,
            createdAt: Date()
        )

        // Friday 2026-12-11 08:00 UTC -> next is Monday 2026-12-14 07:00.
        let fridayAfterRun = try makeDate(
            year: 2026, month: 12, day: 11, hour: 8, minute: 0, calendar: calendar
        )
        let next = try XCTUnwrap(schedule.nextRun(after: fridayAfterRun, calendar: calendar))

        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: next)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 12)
        XCTAssertEqual(components.day, 14)
        XCTAssertEqual(components.hour, 7)
        XCTAssertEqual(components.minute, 0)
        XCTAssertEqual(components.weekday, 2)
    }

    // MARK: - Helpers

    private func makeDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        calendar: Calendar
    ) throws -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = 0
        return try XCTUnwrap(calendar.date(from: components))
    }

    private func makeNode(clientID: String, name: String, roomID: UUID? = nil) -> IoTNode {
        IoTNode(
            id: UUID(),
            clientID: clientID,
            name: name,
            createdAt: Date(),
            lastSeenAt: nil,
            revokedAt: nil,
            roomID: roomID
        )
    }
}
