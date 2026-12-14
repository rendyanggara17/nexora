import Foundation

/// A "looks like" resolution offered by the Display module.
///
/// macOS exposes scaled display modes as point sizes backed by a larger
/// framebuffer. A 27-inch 4K monitor, for example, offers 3360 × 1890 points
/// rendered at 6720 × 3780 pixels and downsampled to the panel. The preset
/// describes the size the user picks; the concrete mode is matched at runtime
/// because the exact list depends on the connected display.
struct DisplayResolutionPreset: Identifiable, Hashable, Sendable {
    let pointWidth: Int
    let pointHeight: Int

    var id: String { "\(pointWidth)x\(pointHeight)" }
    var title: String { "\(pointWidth) × \(pointHeight)" }

    static let standard: [DisplayResolutionPreset] = [
        DisplayResolutionPreset(pointWidth: 3840, pointHeight: 2160),
        DisplayResolutionPreset(pointWidth: 3360, pointHeight: 1890),
        DisplayResolutionPreset(pointWidth: 3008, pointHeight: 1692),
        DisplayResolutionPreset(pointWidth: 2560, pointHeight: 1440),
        DisplayResolutionPreset(pointWidth: 2304, pointHeight: 1296)
    ]
}

/// Hardware-free description of a `CGDisplayMode`.
struct DisplayModeDescriptor: Hashable, Sendable {
    let pointWidth: Int
    let pointHeight: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let refreshRate: Double

    /// A Retina mode renders two or more pixels per point.
    var isHiDPI: Bool { pixelWidth >= pointWidth * 2 }
    var pixelCount: Int { pixelWidth * pixelHeight }
}

/// A selectable resolution: the preset the user asked for, backed by a real
/// mode reported by the display.
struct DisplayResolutionOption: Identifiable, Hashable, Sendable {
    let preset: DisplayResolutionPreset
    let mode: DisplayModeDescriptor

    var id: String { preset.id }
    var isHiDPI: Bool { mode.isHiDPI }
}

/// Matches requested presets against the modes a display actually reports.
///
/// Deliberately pure so the selection rules are testable without a display:
/// a preset is offered only when a mode with exactly that point size exists,
/// and HiDPI plus the highest refresh rate win when several modes qualify.
enum DisplayModeMatcher {
    static func options(
        from modes: [DisplayModeDescriptor],
        presets: [DisplayResolutionPreset] = DisplayResolutionPreset.standard
    ) -> [DisplayResolutionOption] {
        presets.compactMap { preset in
            bestMode(
                in: modes.filter {
                    $0.pointWidth == preset.pointWidth && $0.pointHeight == preset.pointHeight
                }
            ).map { DisplayResolutionOption(preset: preset, mode: $0) }
        }
    }

    /// Fallback for displays that report none of the presets, so the screen is
    /// never empty. Keeps one mode per point size.
    static func allPointSizes(from modes: [DisplayModeDescriptor]) -> [DisplayResolutionOption] {
        let grouped = Dictionary(grouping: modes) { "\($0.pointWidth)x\($0.pointHeight)" }

        return grouped.values
            .compactMap(bestMode(in:))
            .sorted { lhs, rhs in
                if lhs.pointWidth != rhs.pointWidth { return lhs.pointWidth > rhs.pointWidth }
                return lhs.pointHeight > rhs.pointHeight
            }
            .map { mode in
                DisplayResolutionOption(
                    preset: DisplayResolutionPreset(
                        pointWidth: mode.pointWidth,
                        pointHeight: mode.pointHeight
                    ),
                    mode: mode
                )
            }
    }

    /// Ensures the mode that is currently active is selectable and visible.
    ///
    /// A 4K panel often boots at 1920 × 1080 points, which is not one of the
    /// requested 4K presets. Without this, no row would carry a checkmark.
    static func insertingCurrent(
        _ current: DisplayModeDescriptor?,
        into options: [DisplayResolutionOption]
    ) -> [DisplayResolutionOption] {
        guard let current else { return options }

        let alreadyListed = options.contains { option in
            option.mode.pointWidth == current.pointWidth
                && option.mode.pointHeight == current.pointHeight
                && option.mode.pixelWidth == current.pixelWidth
                && option.mode.pixelHeight == current.pixelHeight
        }
        guard !alreadyListed else { return options }

        let option = DisplayResolutionOption(
            preset: DisplayResolutionPreset(
                pointWidth: current.pointWidth,
                pointHeight: current.pointHeight
            ),
            mode: current
        )
        return [option] + options
    }

    private static func bestMode(in modes: [DisplayModeDescriptor]) -> DisplayModeDescriptor? {
        modes.max(by: ranksBelow)
    }

    /// Orders candidates from worst to best for `max(by:)`.
    private static func ranksBelow(_ lhs: DisplayModeDescriptor, _ rhs: DisplayModeDescriptor) -> Bool {
        if lhs.isHiDPI != rhs.isHiDPI { return rhs.isHiDPI }
        if lhs.refreshRate != rhs.refreshRate { return rhs.refreshRate > lhs.refreshRate }
        return rhs.pixelCount > lhs.pixelCount
    }
}
