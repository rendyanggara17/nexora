import AppKit
import CoreGraphics
import Observation

/// Owns display resolution and gamma-filter state.
///
/// Two deliberate choices keep this cheap and non-invasive:
/// - Resolution changes go through `CGDisplaySetDisplayMode`, the same public API
///   System Settings uses, so no private framework or helper tool is involved.
/// - Every brightness effect (warm tint and Reduce White Point, which also
///   serves as dim) is folded into
///   one gamma table per display instead of stacking a window over the screen:
///   about 12 KB per display total, no framebuffer, no click interception, and
///   screen recordings keep their original colors.
@MainActor
@Observable
final class DisplayService {
    struct DisplayInfo: Identifiable, Hashable {
        let id: CGDirectDisplayID
        let name: String
        let isMain: Bool
        let isBuiltIn: Bool
        let pointSize: String
    }

    private(set) var displays: [DisplayInfo] = []
    private(set) var options: [DisplayResolutionOption] = []
    private(set) var currentMode: DisplayModeDescriptor?
    private(set) var selectedDisplayID: CGDirectDisplayID = CGMainDisplayID()
    private(set) var isApplyingResolution = false
    private(set) var lastErrorMessage: String?

    /// 0 (neutral) to 1 (warmest), persisted.
    private(set) var warmth: Double
    private(set) var isWarmthEnabled: Bool

    /// iOS-style Reduce White Point, 0 (off) to 1, persisted. Doubles as the
    /// dim control because gamma offers no other way to lower brightness.
    private(set) var whitePoint: Double

    /// True when the display reports none of the requested presets, so the list
    /// falls back to whatever sizes it does support.
    private(set) var isUsingFallbackOptions = false

    private let logger: Logging
    private let configuration: ConfigurationManager

    private var modeByOptionID: [String: CGDisplayMode] = [:]
    private var baselineGamma: [CGDirectDisplayID: DisplayGammaTables] = [:]
    private var initialModes: [CGDirectDisplayID: CGDisplayMode] = [:]
    private var observers: [NSObjectProtocol] = []
    private var isStarted = false

    init(logger: Logging, configuration: ConfigurationManager) {
        self.logger = logger
        self.configuration = configuration
        self.warmth = configuration.displayWarmth
        self.isWarmthEnabled = configuration.isDisplayWarmthEnabled
        self.whitePoint = configuration.displayWhitePoint
    }

    /// The combination that is written to the display right now.
    var activeFilter: DisplayFilter {
        DisplayFilter(
            warmth: isWarmthEnabled ? warmth : 0,
            whitePoint: whitePoint
        )
    }

    /// True when at least one effect would change the picture.
    var hasActiveFilters: Bool { activeFilter.isActive }

    // MARK: - Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true

        refresh()
        observeSystemChanges()

        if hasActiveFilters {
            applyFilter()
        }
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false

        removeObservers()
        let restored = baselineGamma.count
        restoreAllGamma()
        baselineGamma.removeAll()
        logger.info("Display module stopped; restored gamma on \(restored) display(s).")
    }

    func dismissError() {
        lastErrorMessage = nil
    }

    // MARK: - Displays

    func refresh() {
        let screens = NSScreen.screens
        let previousSelection = selectedDisplayID

        displays = screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                as? NSNumber else {
                return nil
            }

            let id = CGDirectDisplayID(number.uint32Value)
            return DisplayInfo(
                id: id,
                name: screen.localizedName,
                isMain: CGDisplayIsMain(id) != 0,
                isBuiltIn: CGDisplayIsBuiltin(id) != 0,
                pointSize: "\(Int(screen.frame.width)) × \(Int(screen.frame.height))"
            )
        }

        if !displays.contains(where: { $0.id == previousSelection }) {
            selectedDisplayID = displays.first(where: \.isMain)?.id
                ?? displays.first?.id
                ?? CGMainDisplayID()
        }

        loadOptions()
    }

    func selectDisplay(_ id: CGDirectDisplayID) {
        guard id != selectedDisplayID else { return }
        selectedDisplayID = id
        loadOptions()
    }

    // MARK: - Resolution

    func applyResolution(_ option: DisplayResolutionOption) {
        guard !isApplyingResolution else { return }
        guard let mode = modeByOptionID[option.id] else {
            lastErrorMessage = "That resolution is no longer available on this display."
            return
        }

        isApplyingResolution = true
        let displayID = selectedDisplayID

        Task { @MainActor in
            // Let SwiftUI draw the disabled state before the blocking call.
            await Task.yield()

            let error = CGDisplaySetDisplayMode(displayID, mode, nil)
            isApplyingResolution = false

            guard error == .success else {
                lastErrorMessage = "macOS rejected the resolution change (error \(error.rawValue))."
                logger.error("Display mode change failed with CGError \(error.rawValue).")
                return
            }

            if displayID == selectedDisplayID {
                currentMode = option.mode
            }
            lastErrorMessage = nil
            logger.info("Display \(displayID) now looks like \(option.preset.title) points.")
        }
    }

    /// Returns the display to the mode it had when the app first saw it.
    func restoreInitialResolution() {
        guard let mode = initialModes[selectedDisplayID],
              !isApplyingResolution else {
            return
        }

        isApplyingResolution = true
        let displayID = selectedDisplayID

        Task { @MainActor in
            await Task.yield()

            let error = CGDisplaySetDisplayMode(displayID, mode, nil)
            isApplyingResolution = false

            guard error == .success else {
                lastErrorMessage = "The original resolution could not be restored (error \(error.rawValue))."
                return
            }

            if displayID == selectedDisplayID {
                currentMode = Self.descriptor(for: mode)
            }
            lastErrorMessage = nil
        }
    }

    /// Compares the mode a user can see, not the refresh rate: readback can
    /// report 59.94 Hz for a mode that was applied as 60 Hz.
    func isCurrent(_ option: DisplayResolutionOption) -> Bool {
        guard let currentMode else { return false }

        return currentMode.pointWidth == option.mode.pointWidth
            && currentMode.pointHeight == option.mode.pointHeight
            && currentMode.pixelWidth == option.mode.pixelWidth
            && currentMode.pixelHeight == option.mode.pixelHeight
    }

    // MARK: - Gamma filters

    func setWarmthEnabled(_ enabled: Bool) {
        guard enabled != isWarmthEnabled else { return }

        isWarmthEnabled = enabled
        configuration.isDisplayWarmthEnabled = enabled

        refreshGamma()
    }

    func setWarmth(_ value: Double) {
        let clamped = DisplayWarmth.clamp(value)
        guard clamped != warmth else { return }

        warmth = clamped
        configuration.displayWarmth = clamped

        refreshGamma()
    }

    func setWhitePoint(_ value: Double) {
        let clamped = DisplayWarmth.clamp(value)
        guard clamped != whitePoint else { return }

        whitePoint = clamped
        configuration.displayWhitePoint = clamped

        refreshGamma()
    }

    /// Clears every gamma effect, including the warm toggle.
    func resetFilters() {
        let hadWarmth = isWarmthEnabled && warmth > 0

        isWarmthEnabled = false
        warmth = 0
        whitePoint = 0

        configuration.isDisplayWarmthEnabled = false
        configuration.displayWarmth = 0
        configuration.displayWhitePoint = 0

        restoreAllGamma()

        if hadWarmth {
            logger.info("Display gamma filters reset.")
        }
    }

    /// Writes the current filter, or restores the baseline when nothing is on.
    private func refreshGamma() {
        if hasActiveFilters {
            applyFilter()
        } else {
            restoreAllGamma()
        }
    }

    // MARK: - Private: modes

    private func loadOptions() {
        modeByOptionID = [:]

        guard let modes = Self.copyModes(for: selectedDisplayID), !modes.isEmpty else {
            options = []
            currentMode = nil
            return
        }

        if initialModes[selectedDisplayID] == nil,
           let current = CGDisplayCopyDisplayMode(selectedDisplayID) {
            initialModes[selectedDisplayID] = current
        }

        let descriptors = modes.map { (mode: $0, descriptor: Self.descriptor(for: $0)) }
        let currentDescriptor = CGDisplayCopyDisplayMode(selectedDisplayID).map(Self.descriptor(for:))

        var matched = DisplayModeMatcher.options(from: descriptors.map(\.descriptor))
        isUsingFallbackOptions = matched.isEmpty

        if matched.isEmpty {
            matched = DisplayModeMatcher.allPointSizes(from: descriptors.map(\.descriptor))
        }

        // A panel that is still on 1920 × 1080 would otherwise show no checkmark.
        matched = DisplayModeMatcher.insertingCurrent(currentDescriptor, into: matched)

        for option in matched {
            guard let match = descriptors.first(where: { $0.descriptor == option.mode }) else {
                continue
            }
            modeByOptionID[option.id] = match.mode
        }

        options = matched.filter { modeByOptionID[$0.id] != nil }
        currentMode = currentDescriptor
    }

    private static func copyModes(for displayID: CGDirectDisplayID) -> [CGDisplayMode]? {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        return CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode]
    }

    private static func descriptor(for mode: CGDisplayMode) -> DisplayModeDescriptor {
        DisplayModeDescriptor(
            pointWidth: mode.width,
            pointHeight: mode.height,
            pixelWidth: mode.pixelWidth,
            pixelHeight: mode.pixelHeight,
            refreshRate: mode.refreshRate
        )
    }

    // MARK: - Private: gamma

    private func applyFilter() {
        var appliedCount = 0
        let filter = activeFilter

        for display in displays {
            guard let tables = filteredTables(for: display.id, filter: filter) else { continue }
            if applyGammaTables(tables, to: display.id) == .success {
                appliedCount += 1
            }
        }

        if appliedCount == 0 {
            lastErrorMessage = "The gamma filters are not available for the connected displays."
            logger.warning("Gamma filters could not be applied to any display.")
        } else {
            lastErrorMessage = nil
        }
    }

    private func filteredTables(
        for displayID: CGDirectDisplayID,
        filter: DisplayFilter
    ) -> DisplayGammaTables? {
        if baselineGamma[displayID] == nil {
            baselineGamma[displayID] = captureGammaTable(for: displayID)
        }

        return baselineGamma[displayID]?.applying(filter)
    }

    /// Reads the display's current gamma table. Exposed for tests and restore.
    func captureGammaTable(for displayID: CGDirectDisplayID) -> DisplayGammaTables? {
        let capacity = CGDisplayGammaTableCapacity(displayID)
        guard capacity > 1 else { return nil }

        let size = Int(capacity)
        var red = [CGGammaValue](repeating: 0, count: size)
        var green = [CGGammaValue](repeating: 0, count: size)
        var blue = [CGGammaValue](repeating: 0, count: size)
        var samples: UInt32 = 0

        let error = red.withUnsafeMutableBufferPointer { redBuffer in
            green.withUnsafeMutableBufferPointer { greenBuffer in
                blue.withUnsafeMutableBufferPointer { blueBuffer in
                    CGGetDisplayTransferByTable(
                        displayID,
                        capacity,
                        redBuffer.baseAddress,
                        greenBuffer.baseAddress,
                        blueBuffer.baseAddress,
                        &samples
                    )
                }
            }
        }

        guard error == .success, samples > 1 else { return nil }

        let count = Int(samples)
        return DisplayGammaTables(
            red: Array(red.prefix(count)),
            green: Array(green.prefix(count)),
            blue: Array(blue.prefix(count))
        )
    }

    @discardableResult
    func applyGammaTables(_ tables: DisplayGammaTables, to displayID: CGDirectDisplayID) -> CGError {
        guard tables.isValid else { return .failure }

        return tables.red.withUnsafeBufferPointer { red in
            tables.green.withUnsafeBufferPointer { green in
                tables.blue.withUnsafeBufferPointer { blue in
                    CGSetDisplayTransferByTable(
                        displayID,
                        UInt32(tables.count),
                        red.baseAddress,
                        green.baseAddress,
                        blue.baseAddress
                    )
                }
            }
        }
    }

    private func restoreAllGamma() {
        for (displayID, tables) in baselineGamma {
            _ = applyGammaTables(tables, to: displayID)
        }
    }

    // MARK: - Private: system changes

    private func observeSystemChanges() {
        let center = NotificationCenter.default
        let workspaceCenter = NSWorkspace.shared.notificationCenter

        observers.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleScreenParametersChanged()
            }
        })

        observers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleScreenParametersChanged()
            }
        })

        // Quitting with a warm screen would leave the display tinted, so the
        // baseline table is restored synchronously before the process exits.
        observers.append(center.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stop()
            }
        })
    }

    private func handleScreenParametersChanged() {
        refresh()

        // A mode change or wake can reset gamma, so the filter is re-applied.
        if hasActiveFilters {
            applyFilter()
        }
    }

    private func removeObservers() {
        let center = NotificationCenter.default
        let workspaceCenter = NSWorkspace.shared.notificationCenter

        for observer in observers {
            center.removeObserver(observer)
            workspaceCenter.removeObserver(observer)
        }
        observers.removeAll()
    }
}
