import AppKit

/// Efficient pasteboard change detection.
///
/// Polls only `changeCount` on a low-frequency timer instead of reading
/// pasteboard contents every tick, keeping idle cost negligible.
@MainActor
final class ClipboardMonitor {
    private let pasteboard: NSPasteboard
    private let configuration: ConfigurationManager
    private let captureService: ClipboardCaptureService
    private let logger: Logging
    private let skipOwnApplication: Bool

    private var timer: Timer?
    private var lastChangeCount: Int

    private(set) var isPaused = false

    /// Called on the main actor when supported content was captured.
    var onCapture: ((ClipboardItem) -> Void)?

    init(
        pasteboard: NSPasteboard = .general,
        configuration: ConfigurationManager,
        captureService: ClipboardCaptureService,
        logger: Logging,
        skipOwnApplication: Bool = true
    ) {
        self.pasteboard = pasteboard
        self.configuration = configuration
        self.captureService = captureService
        self.logger = logger
        self.skipOwnApplication = skipOwnApplication
        self.lastChangeCount = pasteboard.changeCount
    }

    func start(interval: TimeInterval = 0.75) {
        guard timer == nil else { return }

        lastChangeCount = pasteboard.changeCount

        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.poll()
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)

        logger.info("Clipboard monitoring started.")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        logger.info("Clipboard monitoring stopped.")
    }

    func pause() {
        isPaused = true
    }

    func resume() {
        isPaused = false
        // Ignore anything copied while paused.
        lastChangeCount = pasteboard.changeCount
    }

    /// Marks the current pasteboard contents as already seen.
    ///
    /// Used after Nexora writes to the pasteboard itself (for example from the
    /// LAN client) so the monitor does not store a duplicate history entry when
    /// Nexora is not the frontmost application.
    func ignoreNextChange() {
        lastChangeCount = pasteboard.changeCount
    }

    private func poll() {
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return }

        lastChangeCount = changeCount

        guard !isPaused, configuration.isClipboardCaptureEnabled else { return }

        let application = NSWorkspace.shared.frontmostApplication

        if let bundleID = application?.bundleIdentifier {
            if skipOwnApplication, bundleID == Bundle.main.bundleIdentifier {
                return
            }
            if configuration.clipboardExcludedBundleIDs.contains(bundleID) {
                logger.debug("Skipped clipboard capture for an excluded application.")
                return
            }
        }

        guard let item = captureService.capture(sourceApplication: application) else { return }

        logger.debug("Captured clipboard item of kind '\(item.kind.rawValue)'.")
        onCapture?(item)
    }
}
