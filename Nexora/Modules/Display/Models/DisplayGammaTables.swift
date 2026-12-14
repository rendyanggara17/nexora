import CoreGraphics

/// One RGB gamma table set for a display.
///
/// Every filter multiplies the table the display already reports instead of
/// replacing it, so a calibrated ColorSync profile survives. A 1024-entry table
/// is about 12 KB per display and stays the entire memory cost of the whole
/// filter stack, no matter how many effects are enabled.
struct DisplayGammaTables: Equatable {
    let red: [CGGammaValue]
    let green: [CGGammaValue]
    let blue: [CGGammaValue]

    /// Entries are only usable when all three channels agree on a length.
    var count: Int {
        guard red.count == green.count, green.count == blue.count else { return 0 }
        return red.count
    }

    var isValid: Bool { count > 1 }

    var isNeutral: Bool { green == red && blue == red }

    static func linear(capacity: Int) -> DisplayGammaTables {
        let count = max(2, capacity)
        let step = 1 / CGGammaValue(count - 1)
        let ramp = (0..<count).map { CGGammaValue($0) * step }
        return DisplayGammaTables(red: ramp, green: ramp, blue: ramp)
    }

    /// Returns the same table with the green and blue channels pulled down by
    /// the warmth amount. Zero warmth returns an identical table.
    func scaled(forWarmth warmth: Double) -> DisplayGammaTables {
        applying(DisplayFilter(warmth: warmth))
    }

    /// Applies the warm tint and reduced white point in one pass.
    ///
    /// Both effects are scales on the same baseline table, so they compose into
    /// one write per display instead of one window or one buffer each.
    func applying(_ filter: DisplayFilter) -> DisplayGammaTables {
        let warmth = DisplayWarmth.clamp(filter.warmth)
        let whitePoint = DisplayWarmth.clamp(filter.whitePoint)

        guard warmth > 0 || whitePoint > 0 else { return self }

        let whiteScale = DisplayFilter.whitePointScale(for: whitePoint)
        let greenScale = DisplayWarmth.greenScale(for: warmth)
        let blueScale = DisplayWarmth.blueScale(for: warmth)

        func transform(_ channel: [CGGammaValue], scale: CGGammaValue) -> [CGGammaValue] {
            let combined = CGGammaValue(Double(whiteScale) * Double(scale))
            return channel.map { DisplayWarmth.clampUnit($0 * combined) }
        }

        return DisplayGammaTables(
            red: transform(red, scale: 1),
            green: transform(green, scale: greenScale),
            blue: transform(blue, scale: blueScale)
        )
    }
}

/// Every gamma-table effect the Display module owns.
///
/// Deliberately a plain value so the math is testable without a display:
///
/// - `warmth` shifts white toward amber (green and blue down, red untouched).
/// - `whitePoint` is the iOS-style Reduce White Point: all channels scale down
///   together, so highlights get less bright without changing hue. It is also
///   the module's dim control: gamma has no other way to lower brightness, and a
///   separate "dim" slider produced the same pixels.
struct DisplayFilter: Equatable, Sendable {
    var warmth: Double = 0
    var whitePoint: Double = 0

    static let maximumWhitePointReduction: Double = 0.8

    var isActive: Bool {
        DisplayWarmth.clamp(warmth) > 0 || DisplayWarmth.clamp(whitePoint) > 0
    }

    /// Fraction of white that survives at this strength.
    static func whitePointScale(for value: Double) -> CGGammaValue {
        CGGammaValue(1 - maximumWhitePointReduction * DisplayWarmth.clamp(value))
    }
}

/// Channel math shared by the gamma effects.
///
/// Keeping the red channel untouched and moving green slightly and blue more is
/// the classic gamma-based night filter: it shifts white toward amber without
/// hiding detail.
enum DisplayWarmth {
    static let maximumGreenReduction: Double = 0.18
    static let maximumBlueReduction: Double = 0.45

    static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }

    static func clampUnit(_ value: CGGammaValue) -> CGGammaValue {
        min(max(value, 0), 1)
    }

    static func greenScale(for warmth: Double) -> CGGammaValue {
        CGGammaValue(1 - maximumGreenReduction * clamp(warmth))
    }

    static func blueScale(for warmth: Double) -> CGGammaValue {
        CGGammaValue(1 - maximumBlueReduction * clamp(warmth))
    }

    static func percentLabel(for warmth: Double) -> String {
        "\(Int((clamp(warmth) * 100).rounded()))%"
    }
}
