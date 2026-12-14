import Foundation

/// A client platform that can be paired with Nexora.
enum DevicePlatform: String, CaseIterable, Codable, Sendable {
    case macOS
    case iOS
    case harmonyOS
    case android
    case web

    var title: String {
        switch self {
        case .macOS: return "macOS"
        case .iOS: return "iPhone / iPad"
        case .harmonyOS: return "HarmonyOS"
        case .android: return "Android"
        case .web: return "Web / PWA"
        }
    }

    var systemImage: String {
        switch self {
        case .macOS: return "desktopcomputer"
        case .iOS: return "iphone"
        case .harmonyOS: return "ipad.and.iphone"
        case .android: return "smartphone"
        case .web: return "safari"
        }
    }
}

enum DeviceStatus: String, CaseIterable, Sendable {
    case active
    case revoked

    var title: String {
        switch self {
        case .active: return "Active"
        case .revoked: return "Revoked"
        }
    }

    var isRevoked: Bool {
        self == .revoked
    }
}

/// A capability a paired device can be granted.
///
/// Capabilities are least-privilege: a new device starts with `.status` only,
/// and every read or write scope is granted explicitly by the host.
enum DeviceCapability: String, CaseIterable, Codable, Sendable {
    case status
    case notesRead
    case notesWrite
    case filesRead
    case filesWrite
    case filesManage
    case clipboard
    case stock
    case homeRead
    case homeControl

    var title: String {
        switch self {
        case .status: return "Status"
        case .notesRead: return "Read notes"
        case .notesWrite: return "Write notes"
        case .filesRead: return "Read files"
        case .filesWrite: return "Upload files"
        case .filesManage: return "Rename & delete files"
        case .clipboard: return "Clipboard"
        case .stock: return "Stock quotes"
        case .homeRead: return "Read home state"
        case .homeControl: return "Control home devices"
        }
    }

    var detail: String {
        switch self {
        case .status: return "Read Nexora's availability and version."
        case .notesRead: return "List and read cached Apple Notes."
        case .notesWrite: return "Create and edit notes through Nexora."
        case .filesRead: return "Browse and download from the shared folder."
        case .filesWrite: return "Upload files into the shared folder."
        case .filesManage: return "Rename and delete items in the shared folder."
        case .clipboard: return "Read the clipboard history and re-copy items to this Mac."
        case .stock: return "View read-only watchlists, quotes, and charts."
        case .homeRead: return "View rooms, nodes, scenes, schedules, and latest state."
        case .homeControl: return "Send endpoint commands and run scenes. Includes read access."
        }
    }

    /// Capabilities whose access is included by granting this one.
    var impliedCapabilities: Set<DeviceCapability> {
        switch self {
        case .homeControl:
            return [.homeRead]
        case .status, .notesRead, .notesWrite, .filesRead, .filesWrite,
             .filesManage, .clipboard, .stock, .homeRead:
            return []
        }
    }

    /// Capabilities that expose private content or mutate it. The UI labels
    /// them so the host grants them deliberately.
    var isSensitive: Bool {
        switch self {
        case .status: return false
        case .notesRead, .notesWrite, .filesRead, .filesWrite, .filesManage,
             .clipboard, .stock, .homeRead, .homeControl:
            return true
        }
    }
}

/// A paired client device.
///
/// `Device` is the host's record only. The plaintext device credential is never
/// stored here; the repository keeps a SHA-256 hash in `device_credentials`.
struct Device: Identifiable, Equatable, Sendable {
    static let defaultCapabilities: Set<DeviceCapability> = [.status]

    let id: UUID
    var name: String
    var platform: DevicePlatform
    var status: DeviceStatus
    var capabilities: Set<DeviceCapability>
    var note: String?
    let createdAt: Date
    var lastSeenAt: Date?
    var revokedAt: Date?

    init(
        id: UUID = UUID(),
        name: String,
        platform: DevicePlatform,
        status: DeviceStatus = .active,
        capabilities: Set<DeviceCapability> = Device.defaultCapabilities,
        note: String? = nil,
        createdAt: Date = Date(),
        lastSeenAt: Date? = nil,
        revokedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.platform = platform
        self.status = status
        self.capabilities = capabilities
        self.note = note
        self.createdAt = createdAt
        self.lastSeenAt = lastSeenAt
        self.revokedAt = revokedAt
    }

    var isActive: Bool {
        status == .active
    }

    func can(_ capability: DeviceCapability) -> Bool {
        guard isActive else { return false }

        if capabilities.contains(capability) {
            return true
        }

        return capabilities.contains { $0.impliedCapabilities.contains(capability) }
    }

    /// Capabilities in a stable display order.
    var orderedCapabilities: [DeviceCapability] {
        DeviceCapability.allCases.filter(capabilities.contains)
    }
}

/// An active pairing code.
///
/// The plaintext code lives only in `DevicesService` memory so the host can
/// display it. The database stores a hash, matching credential handling.
struct PairingCode: Identifiable, Equatable, Sendable {
    static let lifetime: TimeInterval = 5 * 60

    let id: UUID
    let code: String
    let createdAt: Date
    let expiresAt: Date

    func isExpired(at date: Date) -> Bool {
        date >= expiresAt
    }
}

/// A credential returned exactly once, immediately after pairing or rotation.
struct IssuedDeviceCredential: Identifiable, Equatable, Sendable {
    let id: UUID
    let deviceID: UUID
    let deviceName: String
    let token: String
    let issuedAt: Date

    init(
        id: UUID = UUID(),
        deviceID: UUID,
        deviceName: String,
        token: String,
        issuedAt: Date = Date()
    ) {
        self.id = id
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.token = token
        self.issuedAt = issuedAt
    }
}

/// A device whose credential was accepted by `DeviceAuthService`.
struct AuthenticatedDevice: Equatable, Sendable {
    let device: Device
    let credentialID: UUID
}

enum DeviceAuthenticationResult: Equatable, Sendable {
    case authorized(AuthenticatedDevice)
    case invalidCredential
    case revoked
    case insufficientPermission
    case unavailable

    var isAuthorized: Bool {
        if case .authorized = self { return true }
        return false
    }
}

enum DevicePairingError: LocalizedError, Equatable {
    case emptyName
    case invalidCode
    case expiredCode
    case consumedCode
    case deviceNotFound
    case deviceRevoked
    case activeDeviceCannotBeRemoved
    case emptyCapabilitySelection
    case unavailable

    var errorDescription: String? {
        switch self {
        case .emptyName:
            return "Enter a name for the device."
        case .invalidCode:
            return "That pairing code is not valid. Generate a new code and try again."
        case .expiredCode:
            return "The pairing code expired. Generate a new one."
        case .consumedCode:
            return "The pairing code was already used. Generate a new one."
        case .deviceNotFound:
            return "The device no longer exists."
        case .deviceRevoked:
            return "This device has been revoked. Pair it again to restore access."
        case .activeDeviceCannotBeRemoved:
            return "Revoke the device before removing it."
        case .emptyCapabilitySelection:
            return "A device must keep at least the Status capability."
        case .unavailable:
            return "The device store is unavailable. Try again."
        }
    }
}
