import Foundation

enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

enum LANBindScope: String, CaseIterable, Identifiable, Sendable {
    case lan
    case loopbackOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lan: return "Local network (LAN)"
        case .loopbackOnly: return "This Mac only (localhost)"
        }
    }
}

/// How often the Notes cache refreshes itself from the local Apple Notes app.
///
/// Automatic refresh is deliberately conservative: it stays idle until a
/// manual sync has been granted Automation access, and it never launches
/// Apple Notes just to refresh.
enum NotesAutoSyncInterval: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case oneMinute = 60
    case fiveMinutes = 300

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .off: return "Off"
        case .oneMinute: return "Every minute"
        case .fiveMinutes: return "Every 5 minutes"
        }
    }

    var compactTitle: String {
        switch self {
        case .off: return "Off"
        case .oneMinute: return "1 min"
        case .fiveMinutes: return "5 min"
        }
    }

    /// `nil` when automatic refresh is disabled.
    var seconds: TimeInterval? {
        self == .off ? nil : TimeInterval(rawValue)
    }
}

/// Minimal abstraction over a key-value preference store.
/// `UserDefaults` conforms directly; tests can supply an in-memory store.
protocol ConfigurationStoring: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)
}

extension UserDefaults: ConfigurationStoring {}

/// Stores non-secret application preferences.
///
/// Credentials and tokens must never be stored here; those belong in Keychain.
final class ConfigurationManager {
    enum Key: String, CaseIterable {
        case theme = "nexora.theme"
        case minimumLogLevel = "nexora.logging.minimumLevel"
        case clipboardRetentionHours = "nexora.clipboard.retentionHours"
        case clipboardCaptureEnabled = "nexora.clipboard.captureEnabled"
        case clipboardExcludedBundleIDs = "nexora.clipboard.excludedBundleIDs"
        case filesRootBookmark = "nexora.files.rootBookmark"
        case filesRootDisplayPath = "nexora.files.rootDisplayPath"
        case filesMinimumSizeBytes = "nexora.files.minimumSizeBytes"
        case shareRootBookmark = "nexora.share.rootBookmark"
        case shareRootDisplayPath = "nexora.share.rootDisplayPath"
        case shareEnabled = "nexora.share.enabled"
        case sharePolicy = "nexora.share.policy"
        case lanServerEnabled = "nexora.lan.enabled"
        case lanServerPort = "nexora.lan.port"
        case lanServerBindScope = "nexora.lan.bindScope"
        case lanBonjourEnabled = "nexora.lan.bonjourEnabled"
        case mqttBrokerEnabled = "nexora.mqtt.enabled"
        case mqttBrokerPort = "nexora.mqtt.port"
        case aiBaseURL = "nexora.ai.baseURL"
        case aiSelectedModel = "nexora.ai.selectedModel"
        case aiRequestTimeoutSeconds = "nexora.ai.requestTimeoutSeconds"
        case aiClipboardAssistanceEnabled = "nexora.ai.clipboardAssistanceEnabled"
        case notesAutoSyncIntervalSeconds = "nexora.notes.autoSyncIntervalSeconds"
        case displayWarmthEnabled = "nexora.display.warmthEnabled"
        case displayWarmth = "nexora.display.warmth"
        case displayWhitePoint = "nexora.display.whitePoint"
        case modulesDisabled = "nexora.modules.disabled"
        case stockSelectedPortfolio = "nexora.stock.selectedPortfolio"
    }

    static let defaultClipboardRetentionHours = 24
    static let defaultLANServerPort = 8443
    static let defaultMQTTBrokerPort = 8883
    static let validLANPortRange = 1024...65535
    static let defaultOllamaBaseURL = "http://127.0.0.1:11434"
    static let defaultAITimeoutSeconds: Double = 60
    static let validAITimeoutRange: ClosedRange<Double> = 10...300
    static let defaultNotesAutoSyncInterval: NotesAutoSyncInterval = .fiveMinutes
    static let notesAutoSyncIntervalDefaultsKey = "nexora.notes.autoSyncIntervalSeconds"
    static let defaultDisplayWarmth: Double = 0.35

    private let store: ConfigurationStoring

    init(store: ConfigurationStoring = UserDefaults.standard) {
        self.store = store
    }

    var theme: AppTheme {
        get {
            guard let rawValue = store.object(forKey: Key.theme.rawValue) as? String,
                  let theme = AppTheme(rawValue: rawValue) else {
                return .system
            }
            return theme
        }
        set {
            store.set(newValue.rawValue, forKey: Key.theme.rawValue)
        }
    }

    var minimumLogLevel: LogLevel {
        get {
            guard let rawValue = store.object(forKey: Key.minimumLogLevel.rawValue) as? Int,
                  let level = LogLevel(rawValue: rawValue) else {
                return .info
            }
            return level
        }
        set {
            store.set(newValue.rawValue, forKey: Key.minimumLogLevel.rawValue)
        }
    }

    var clipboardRetentionHours: Int {
        get {
            guard let hours = store.object(forKey: Key.clipboardRetentionHours.rawValue) as? Int else {
                return Self.defaultClipboardRetentionHours
            }
            return max(1, hours)
        }
        set {
            store.set(max(1, newValue), forKey: Key.clipboardRetentionHours.rawValue)
        }
    }

    /// Global capture switch. Pausing from the Clip screen is session-only;
    /// this preference survives relaunches.
    var isClipboardCaptureEnabled: Bool {
        get {
            guard let value = store.object(forKey: Key.clipboardCaptureEnabled.rawValue) as? Bool else {
                return true
            }
            return value
        }
        set {
            store.set(newValue, forKey: Key.clipboardCaptureEnabled.rawValue)
        }
    }

    /// Bundle identifiers of applications whose clipboard activity is ignored.
    var clipboardExcludedBundleIDs: [String] {
        get {
            store.object(forKey: Key.clipboardExcludedBundleIDs.rawValue) as? [String] ?? []
        }
        set {
            store.set(Array(Set(newValue)).sorted(), forKey: Key.clipboardExcludedBundleIDs.rawValue)
        }
    }

    /// App-scoped security-scoped bookmark for the user-selected Files root.
    /// A bookmark is a capability, not a credential; it stays inside the
    /// sandbox container and is cleared when the folder is disconnected.
    var filesRootBookmarkData: Data? {
        get {
            store.object(forKey: Key.filesRootBookmark.rawValue) as? Data
        }
        set {
            store.set(newValue, forKey: Key.filesRootBookmark.rawValue)
        }
    }

    /// Last known display path, used before the bookmark is resolved.
    var filesRootDisplayPath: String? {
        get {
            store.object(forKey: Key.filesRootDisplayPath.rawValue) as? String
        }
        set {
            store.set(newValue, forKey: Key.filesRootDisplayPath.rawValue)
        }
    }

    /// Persisted minimum size for the Files table. Zero shows every entry.
    /// Folders are always kept visible regardless of this value.
    var filesMinimumSizeBytes: Int {
        get {
            guard let value = store.object(forKey: Key.filesMinimumSizeBytes.rawValue) as? Int,
                  value > 0 else {
                return 0
            }
            return value
        }
        set {
            store.set(max(0, newValue), forKey: Key.filesMinimumSizeBytes.rawValue)
        }
    }

    /// App-scoped bookmark for the folder exposed to paired LAN devices.
    /// When unset, Share falls back to the Files root so the feature still
    /// works without a second permission prompt.
    var shareRootBookmarkData: Data? {
        get {
            store.object(forKey: Key.shareRootBookmark.rawValue) as? Data
        }
        set {
            store.set(newValue, forKey: Key.shareRootBookmark.rawValue)
        }
    }

    /// Last known display path for the shared folder.
    var shareRootDisplayPath: String? {
        get {
            store.object(forKey: Key.shareRootDisplayPath.rawValue) as? String
        }
        set {
            store.set(newValue, forKey: Key.shareRootDisplayPath.rawValue)
        }
    }

    /// Master switch for LAN Share. Removing the shared folder turns this off
    /// without revoking device credentials; choosing a folder turns it on again.
    var isShareEnabled: Bool {
        get {
            store.object(forKey: Key.shareEnabled.rawValue) as? Bool ?? true
        }
        set {
            store.set(newValue, forKey: Key.shareEnabled.rawValue)
        }
    }

    /// Per-folder permission overrides for LAN Share. An empty policy keeps the
    /// historical full-access behaviour.
    var shareAccessPolicy: ShareAccessPolicy {
        get {
            guard let data = store.object(forKey: Key.sharePolicy.rawValue) as? Data,
                  let policy = try? JSONDecoder().decode(ShareAccessPolicy.self, from: data) else {
                return .allowAll
            }
            return policy
        }
        set {
            store.set(try? JSONEncoder().encode(newValue), forKey: Key.sharePolicy.rawValue)
        }
    }

    /// Opt-in LAN server toggle. Disabled by default until the user enables
    /// network access from Settings or Devices.
    var isLANServerEnabled: Bool {
        get {
            store.object(forKey: Key.lanServerEnabled.rawValue) as? Bool ?? false
        }
        set {
            store.set(newValue, forKey: Key.lanServerEnabled.rawValue)
        }
    }

    /// Listening port for the HTTPS LAN server (clamped to unprivileged ports).
    var lanServerPort: Int {
        get {
            guard let port = store.object(forKey: Key.lanServerPort.rawValue) as? Int,
                  Self.validLANPortRange.contains(port) else {
                return Self.defaultLANServerPort
            }
            return port
        }
        set {
            let clamped = min(max(newValue, Self.validLANPortRange.lowerBound), Self.validLANPortRange.upperBound)
            store.set(clamped, forKey: Key.lanServerPort.rawValue)
        }
    }

    /// Controls whether the LAN listener accepts local network peers or stays
    /// restricted to loopback (`127.0.0.1` / `::1`).
    var lanServerBindScope: LANBindScope {
        get {
            guard let rawValue = store.object(forKey: Key.lanServerBindScope.rawValue) as? String,
                  let scope = LANBindScope(rawValue: rawValue) else {
                return .lan
            }
            return scope
        }
        set {
            store.set(newValue.rawValue, forKey: Key.lanServerBindScope.rawValue)
        }
    }

    /// Advertises `_nexora._tcp` over Bonjour when listening on the LAN.
    var isLANBonjourEnabled: Bool {
        get {
            store.object(forKey: Key.lanBonjourEnabled.rawValue) as? Bool ?? true
        }
        set {
            store.set(newValue, forKey: Key.lanBonjourEnabled.rawValue)
        }
    }

    /// Opt-in MQTT broker toggle. Disabled by default; enabling it exposes a
    /// LAN-only TLS listener for home nodes.
    var isMQTTBrokerEnabled: Bool {
        get {
            store.object(forKey: Key.mqttBrokerEnabled.rawValue) as? Bool ?? false
        }
        set {
            store.set(newValue, forKey: Key.mqttBrokerEnabled.rawValue)
        }
    }

    /// Listening port for the MQTT broker (clamped to unprivileged ports).
    var mqttBrokerPort: Int {
        get {
            guard let port = store.object(forKey: Key.mqttBrokerPort.rawValue) as? Int,
                  Self.validLANPortRange.contains(port) else {
                return Self.defaultMQTTBrokerPort
            }
            return port
        }
        set {
            let clamped = min(
                max(newValue, Self.validLANPortRange.lowerBound),
                Self.validLANPortRange.upperBound
            )
            store.set(clamped, forKey: Key.mqttBrokerPort.rawValue)
        }
    }

    /// Base URL for the local Ollama runtime. Defaults to localhost (`127.0.0.1:11434`).
    var aiBaseURLString: String {
        get {
            guard let raw = store.object(forKey: Key.aiBaseURL.rawValue) as? String,
                  !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return Self.defaultOllamaBaseURL
            }
            return raw
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            store.set(trimmed.isEmpty ? Self.defaultOllamaBaseURL : trimmed, forKey: Key.aiBaseURL.rawValue)
        }
    }

    /// User-selected Ollama model name (never hardcoded).
    var aiSelectedModel: String? {
        get {
            guard let raw = store.object(forKey: Key.aiSelectedModel.rawValue) as? String else {
                return nil
            }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        set {
            let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            store.set(trimmed?.isEmpty == true ? nil : trimmed, forKey: Key.aiSelectedModel.rawValue)
        }
    }

    /// Timeout for local Ollama inference requests (10...300 seconds).
    var aiRequestTimeoutSeconds: Double {
        get {
            guard let seconds = store.object(forKey: Key.aiRequestTimeoutSeconds.rawValue) as? Double else {
                return Self.defaultAITimeoutSeconds
            }
            return min(max(seconds, Self.validAITimeoutRange.lowerBound), Self.validAITimeoutRange.upperBound)
        }
        set {
            let clamped = min(max(newValue, Self.validAITimeoutRange.lowerBound), Self.validAITimeoutRange.upperBound)
            store.set(clamped, forKey: Key.aiRequestTimeoutSeconds.rawValue)
        }
    }

    /// Opt-in flag for clipboard summarization assistance (disabled by default).
    var isAIClipboardAssistanceEnabled: Bool {
        get {
            store.object(forKey: Key.aiClipboardAssistanceEnabled.rawValue) as? Bool ?? false
        }
        set {
            store.set(newValue, forKey: Key.aiClipboardAssistanceEnabled.rawValue)
        }
    }

    /// How often the Notes cache refreshes while the app is running.
    var notesAutoSyncInterval: NotesAutoSyncInterval {
        get {
            guard let seconds = store.object(forKey: Key.notesAutoSyncIntervalSeconds.rawValue) as? Int,
                  let interval = NotesAutoSyncInterval(rawValue: seconds) else {
                return Self.defaultNotesAutoSyncInterval
            }
            return interval
        }
        set {
            store.set(newValue.rawValue, forKey: Key.notesAutoSyncIntervalSeconds.rawValue)
        }
    }

    /// Persisted warm filter level, 0 (neutral) to 1 (warmest).
    ///
    /// The filter is display gamma, not a window overlay, so it costs a few
    /// kilobytes and never intercepts clicks.
    var displayWarmth: Double {
        get {
            guard let value = store.object(forKey: Key.displayWarmth.rawValue) as? Double else {
                return Self.defaultDisplayWarmth
            }
            return min(max(value, 0), 1)
        }
        set {
            store.set(min(max(newValue, 0), 1), forKey: Key.displayWarmth.rawValue)
        }
    }

    /// Whether the warm filter should be active, including after a relaunch.
    var isDisplayWarmthEnabled: Bool {
        get {
            store.object(forKey: Key.displayWarmthEnabled.rawValue) as? Bool ?? false
        }
        set {
            store.set(newValue, forKey: Key.displayWarmthEnabled.rawValue)
        }
    }

    /// Reduce White Point strength, 0 (off) to 1 (whitest white pulled down 80%).
    /// Also the module's dim control; both would change the same gamma table.
    var displayWhitePoint: Double {
        get {
            guard let value = store.object(forKey: Key.displayWhitePoint.rawValue) as? Double else {
                return 0
            }
            return min(max(value, 0), 1)
        }
        set {
            store.set(min(max(newValue, 0), 1), forKey: Key.displayWhitePoint.rawValue)
        }
    }

    /// Module identifiers the user turned off. A disabled module is never
    /// registered or initialized, so its services and memory stay off until the
    /// module is enabled again and Nexora restarts.
    var disabledModuleIdentifiers: Set<String> {
        get {
            Set(store.object(forKey: Key.modulesDisabled.rawValue) as? [String] ?? [])
        }
        set {
            store.set(Array(newValue).sorted(), forKey: Key.modulesDisabled.rawValue)
        }
    }

    func isModuleEnabled(_ identifier: ModuleIdentifier) -> Bool {
        !disabledModuleIdentifiers.contains(identifier.rawValue)
    }

    var selectedStockPortfolioID: String? {
        get {
            store.object(forKey: Key.stockSelectedPortfolio.rawValue) as? String
        }
        set {
            if let newValue {
                store.set(newValue, forKey: Key.stockSelectedPortfolio.rawValue)
            } else {
                store.removeObject(forKey: Key.stockSelectedPortfolio.rawValue)
            }
        }
    }

    func resetToDefaults() {
        for key in Key.allCases {
            store.removeObject(forKey: key.rawValue)
        }
    }
}
