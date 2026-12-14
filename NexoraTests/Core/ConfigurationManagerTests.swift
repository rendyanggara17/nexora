@testable import Nexora
import XCTest

final class ConfigurationManagerTests: XCTestCase {
    private var store: InMemoryConfigurationStore!
    private var configuration: ConfigurationManager!

    override func setUp() {
        super.setUp()
        store = InMemoryConfigurationStore()
        configuration = ConfigurationManager(store: store)
    }

    func testDefaultsWhenStoreIsEmpty() {
        XCTAssertEqual(configuration.theme, .system)
        XCTAssertEqual(configuration.minimumLogLevel, .info)
        XCTAssertEqual(configuration.clipboardRetentionHours, ConfigurationManager.defaultClipboardRetentionHours)
    }

    func testValuesPersistInStore() {
        configuration.theme = .dark
        configuration.minimumLogLevel = .debug
        configuration.clipboardRetentionHours = 48

        XCTAssertEqual(configuration.theme, .dark)
        XCTAssertEqual(configuration.minimumLogLevel, .debug)
        XCTAssertEqual(configuration.clipboardRetentionHours, 48)

        XCTAssertEqual(store.object(forKey: ConfigurationManager.Key.theme.rawValue) as? String, "dark")
        XCTAssertEqual(store.object(forKey: ConfigurationManager.Key.minimumLogLevel.rawValue) as? Int, LogLevel.debug.rawValue)
        XCTAssertEqual(store.object(forKey: ConfigurationManager.Key.clipboardRetentionHours.rawValue) as? Int, 48)
    }

    func testInvalidStoredValuesFallBackToDefaults() {
        store.set("neon", forKey: ConfigurationManager.Key.theme.rawValue)
        store.set(999, forKey: ConfigurationManager.Key.minimumLogLevel.rawValue)

        XCTAssertEqual(configuration.theme, .system)
        XCTAssertEqual(configuration.minimumLogLevel, .info)
    }

    func testRetentionIsClampedToAtLeastOneHour() {
        configuration.clipboardRetentionHours = 0
        XCTAssertEqual(configuration.clipboardRetentionHours, 1)

        configuration.clipboardRetentionHours = -5
        XCTAssertEqual(configuration.clipboardRetentionHours, 1)
    }

    func testNotesAutoSyncIntervalDefaultsAndPersists() {
        XCTAssertEqual(configuration.notesAutoSyncInterval, .fiveMinutes)

        configuration.notesAutoSyncInterval = .oneMinute
        XCTAssertEqual(configuration.notesAutoSyncInterval, .oneMinute)
        XCTAssertEqual(
            store.object(forKey: ConfigurationManager.Key.notesAutoSyncIntervalSeconds.rawValue) as? Int,
            NotesAutoSyncInterval.oneMinute.rawValue
        )

        store.set(42, forKey: ConfigurationManager.Key.notesAutoSyncIntervalSeconds.rawValue)
        XCTAssertEqual(
            configuration.notesAutoSyncInterval,
            .fiveMinutes,
            "Unknown interval values fall back to the default"
        )
    }

    func testClipboardPreferences() {
        XCTAssertTrue(configuration.isClipboardCaptureEnabled)
        XCTAssertTrue(configuration.clipboardExcludedBundleIDs.isEmpty)

        configuration.isClipboardCaptureEnabled = false
        configuration.clipboardExcludedBundleIDs = ["com.example.two", "com.example.one", "com.example.one"]

        XCTAssertFalse(configuration.isClipboardCaptureEnabled)
        XCTAssertEqual(configuration.clipboardExcludedBundleIDs, ["com.example.one", "com.example.two"])
    }

    func testFilesRootPreferences() {
        XCTAssertNil(configuration.filesRootBookmarkData)
        XCTAssertNil(configuration.filesRootDisplayPath)

        let bookmark = Data([0x01, 0x02, 0x03])
        configuration.filesRootBookmarkData = bookmark
        configuration.filesRootDisplayPath = "~/Google Drive/PEB"

        XCTAssertEqual(configuration.filesRootBookmarkData, bookmark)
        XCTAssertEqual(configuration.filesRootDisplayPath, "~/Google Drive/PEB")

        configuration.filesRootBookmarkData = nil
        XCTAssertNil(configuration.filesRootBookmarkData)
    }

    func testFilesMinimumSizeDefaultsAndPersists() {
        XCTAssertEqual(configuration.filesMinimumSizeBytes, 0)

        configuration.filesMinimumSizeBytes = FileSizeFilter.atLeast4KB.rawValue
        XCTAssertEqual(
            configuration.filesMinimumSizeBytes,
            FileSizeFilter.atLeast4KB.rawValue
        )

        configuration.filesMinimumSizeBytes = -1
        XCTAssertEqual(configuration.filesMinimumSizeBytes, 0)
    }

    func testShareRootPreferences() {
        XCTAssertNil(configuration.shareRootBookmarkData)
        XCTAssertNil(configuration.shareRootDisplayPath)
        XCTAssertTrue(configuration.isShareEnabled)

        configuration.isShareEnabled = false
        XCTAssertFalse(configuration.isShareEnabled)

        let bookmark = Data([0x0A, 0x0B])
        configuration.shareRootBookmarkData = bookmark
        configuration.shareRootDisplayPath = "~/Shared/Nexora"

        XCTAssertEqual(configuration.shareRootBookmarkData, bookmark)
        XCTAssertEqual(configuration.shareRootDisplayPath, "~/Shared/Nexora")

        XCTAssertTrue(configuration.shareAccessPolicy.rules.isEmpty)
        configuration.shareAccessPolicy = ShareAccessPolicy(rules: [
            ShareFolderRule(path: "Docs", canRead: true, canUpload: true)
        ])
        XCTAssertEqual(configuration.shareAccessPolicy.rules.count, 1)
        XCTAssertTrue(configuration.shareAccessPolicy.allows(.upload, at: "Docs/a.txt"))

        configuration.shareRootBookmarkData = nil
        configuration.shareRootDisplayPath = nil
        XCTAssertNil(configuration.shareRootBookmarkData)
        XCTAssertNil(configuration.shareRootDisplayPath)
    }

    func testResetToDefaults() {
        configuration.theme = .light
        configuration.isLANServerEnabled = true
        configuration.lanServerPort = 9443
        configuration.resetToDefaults()

        XCTAssertEqual(configuration.theme, .system)
        XCTAssertEqual(configuration.minimumLogLevel, .info)
        XCTAssertFalse(configuration.isLANServerEnabled)
        XCTAssertEqual(configuration.lanServerPort, ConfigurationManager.defaultLANServerPort)
        XCTAssertEqual(configuration.lanServerBindScope, .lan)
        XCTAssertTrue(configuration.isLANBonjourEnabled)
    }

    func testLANServerPreferencesAndPortClamping() {
        XCTAssertFalse(configuration.isLANServerEnabled)
        XCTAssertEqual(configuration.lanServerPort, ConfigurationManager.defaultLANServerPort)
        XCTAssertEqual(configuration.lanServerBindScope, .lan)
        XCTAssertTrue(configuration.isLANBonjourEnabled)

        configuration.isLANServerEnabled = true
        configuration.lanServerPort = 80
        XCTAssertEqual(configuration.lanServerPort, 1024)

        configuration.lanServerPort = 70_000
        XCTAssertEqual(configuration.lanServerPort, 65535)

        configuration.lanServerBindScope = .loopbackOnly
        configuration.isLANBonjourEnabled = false
        XCTAssertEqual(configuration.lanServerBindScope, .loopbackOnly)
        XCTAssertFalse(configuration.isLANBonjourEnabled)
    }

    func testDisplayFilterPreferencesDefaultOffAndClamp() {
        XCTAssertEqual(configuration.displayWarmth, ConfigurationManager.defaultDisplayWarmth)
        XCTAssertFalse(configuration.isDisplayWarmthEnabled)
        XCTAssertEqual(configuration.displayWhitePoint, 0)

        configuration.displayWhitePoint = 1.4

        XCTAssertEqual(configuration.displayWhitePoint, 1)
        XCTAssertEqual(
            store.object(forKey: ConfigurationManager.Key.displayWhitePoint.rawValue) as? Double,
            1
        )
    }

    func testAIPreferencesAndTimeoutClamping() {
        XCTAssertEqual(configuration.aiBaseURLString, ConfigurationManager.defaultOllamaBaseURL)
        XCTAssertNil(configuration.aiSelectedModel)
        XCTAssertEqual(configuration.aiRequestTimeoutSeconds, ConfigurationManager.defaultAITimeoutSeconds)
        XCTAssertFalse(configuration.isAIClipboardAssistanceEnabled)

        configuration.aiBaseURLString = "http://localhost:11434"
        configuration.aiSelectedModel = "qwen3.5:9b-mlx"
        configuration.aiRequestTimeoutSeconds = 2
        XCTAssertEqual(configuration.aiRequestTimeoutSeconds, 10)

        configuration.aiRequestTimeoutSeconds = 999
        XCTAssertEqual(configuration.aiRequestTimeoutSeconds, 300)

        configuration.isAIClipboardAssistanceEnabled = true
        XCTAssertEqual(configuration.aiBaseURLString, "http://localhost:11434")
        XCTAssertEqual(configuration.aiSelectedModel, "qwen3.5:9b-mlx")
        XCTAssertTrue(configuration.isAIClipboardAssistanceEnabled)
    }
}
