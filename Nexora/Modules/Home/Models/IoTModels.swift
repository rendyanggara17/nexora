import CoreFoundation
import Foundation

struct IoTNode: Identifiable, Equatable, Sendable {
    let id: UUID
    var clientID: String
    var name: String
    let createdAt: Date
    var lastSeenAt: Date?
    var revokedAt: Date?
    var roomID: UUID? = nil

    var isRevoked: Bool { revokedAt != nil }
}

/// A room or zone. Nodes are assigned to a room; endpoints inherit it.
struct IoTRoom: Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var sortOrder: Int
    let createdAt: Date
}

struct IoTSceneAction: Identifiable, Equatable, Sendable {
    let id: UUID
    let sceneID: UUID
    let endpointID: UUID
    let rawValue: String
    var sortOrder: Int

    var value: IoTValue { IoTValue(raw: rawValue) }
}

struct IoTScene: Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var icon: String
    let createdAt: Date
}

/// A recurring local-time scene run. `weekdays` uses `Calendar` weekday
/// numbers (1 = Sunday ... 7 = Saturday).
struct IoTSchedule: Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    let sceneID: UUID
    var hour: Int
    var minute: Int
    var weekdays: Set<Int>
    var isEnabled: Bool
    var lastRunAt: Date?
    let createdAt: Date

    var weekdayMask: Int {
        Self.mask(from: weekdays)
    }

    static func mask(from weekdays: Set<Int>) -> Int {
        weekdays
            .filter { (1...7).contains($0) }
            .reduce(0) { $0 | (1 << ($1 - 1)) }
    }

    static func weekdays(from mask: Int) -> Set<Int> {
        Set((1...7).filter { mask & (1 << ($0 - 1)) != 0 })
    }

    func isDue(at date: Date, calendar: Calendar = .current) -> Bool {
        guard isEnabled,
              weekdays.contains(calendar.component(.weekday, from: date)),
              calendar.component(.hour, from: date) == hour,
              calendar.component(.minute, from: date) == minute else {
            return false
        }

        if let lastRunAt {
            let startOfMinute = calendar.dateInterval(of: .minute, for: date)?.start ?? date
            if lastRunAt >= startOfMinute {
                return false
            }
        }

        return true
    }

    func nextRun(after date: Date, calendar: Calendar = .current) -> Date? {
        guard isEnabled, !weekdays.isEmpty else { return nil }

        for dayOffset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: date)) else {
                continue
            }

            let weekday = calendar.component(.weekday, from: day)
            guard weekdays.contains(weekday) else { continue }

            guard let candidate = calendar.date(
                bySettingHour: hour,
                minute: minute,
                second: 0,
                of: day
            ) else {
                continue
            }

            if candidate > date {
                return candidate
            }
        }

        return nil
    }
}

enum IoTEndpointKind: String, Codable, Sendable {
    case toggle
    case number
    case sensor
    case text

    var isWritable: Bool {
        switch self {
        case .toggle, .number: return true
        case .sensor, .text: return false
        }
    }
}

struct IoTEndpoint: Identifiable, Equatable, Sendable {
    let id: UUID
    let nodeID: UUID
    let key: String
    var name: String
    var kind: IoTEndpointKind
    var unit: String?
    var isWritable: Bool
    var updatedAt: Date

    static func displayName(forKey key: String) -> String {
        let leaf = key.split(separator: "/").last.map(String.init) ?? key
        return leaf
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(separator: " ")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    static func kind(forKey key: String, value: IoTValue) -> IoTEndpointKind {
        switch value {
        case .boolean:
            return .toggle
        case .number:
            let lowered = key.lowercased()
            let sensorHints = ["sensor", "temp", "humidity", "power", "current", "voltage", "energy", "pressure", "lux"]
            return sensorHints.contains(where: { lowered.contains($0) }) ? .sensor : .number
        case .text:
            return .text
        }
    }
}

struct IoTEndpointState: Equatable, Sendable {
    let endpointID: UUID
    let rawValue: String
    let updatedAt: Date

    var value: IoTValue {
        IoTValue(raw: rawValue)
    }
}

struct IoTNodeCredential: Equatable, Sendable {
    let node: IoTNode
    let tokenHash: String
}

struct IoTCommand: Identifiable, Equatable, Sendable {
    enum Status: String, Sendable {
        case pending
        case acknowledged
        case expired
    }

    let id: UUID
    let nodeID: UUID
    let endpointKey: String
    let payload: String
    var status: Status
    let createdAt: Date
    let expiresAt: Date
    var acknowledgedAt: Date?
}

enum IoTValue: Equatable, Sendable {
    case boolean(Bool)
    case number(Double)
    case text(String)

    init(raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            self = .text("")
            return
        }

        if let data = trimmed.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let value = object["value"] {
            if let number = value as? NSNumber {
                if CFGetTypeID(number) == CFBooleanGetTypeID() {
                    self = .boolean(number.boolValue)
                } else {
                    self = .number(number.doubleValue)
                }
                return
            }
            if let string = value as? String {
                self = .text(string)
                return
            }
        }

        switch trimmed.lowercased() {
        case "true", "on":
            self = .boolean(true)
        case "false", "off":
            self = .boolean(false)
        default:
            if let number = Double(trimmed) {
                self = .number(number)
            } else {
                self = .text(trimmed)
            }
        }
    }

    var boolValue: Bool? {
        if case .boolean(let value) = self { return value }
        return nil
    }

    var numberValue: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    var displayText: String {
        switch self {
        case .boolean(let value):
            return value ? "On" : "Off"
        case .number(let value):
            return Self.format(value)
        case .text(let value):
            return value.isEmpty ? "—" : value
        }
    }

    var rawValue: String {
        switch self {
        case .boolean(let value):
            return value ? "true" : "false"
        case .number(let value):
            return Self.format(value)
        case .text(let value):
            return value
        }
    }

    static func commandPayload(id: UUID, value: IoTValue, expiresAt: Date) -> Data {
        var object: [String: Any] = [
            "id": id.uuidString,
            "expires_at": expiresAt.timeIntervalSince1970
        ]

        switch value {
        case .boolean(let value):
            object["value"] = value
        case .number(let value):
            object["value"] = value
        case .text(let value):
            object["value"] = value
        }

        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    private static func format(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        if value == value.rounded() && abs(value) < Double(Int64.max) {
            return String(Int64(value))
        }
        return String(format: "%.2f", value)
    }
}
