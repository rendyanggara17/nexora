import SwiftUI

/// Shared quick levels for the gamma filters.
///
/// 10% through 100% in 10% steps, so the smallest useful setting is reachable
/// without dragging a slider.
enum DisplayPresets {
    static let levels: [Double] = (1...10).map { Double($0) / 10 }
}

/// A wrapping row of percentage chips.
///
/// Adaptive columns let the same view work in the 760-point sidebar and the
/// 320-point menu bar panel without a second layout.
struct DisplayPresetChips: View {
    let values: [Double]
    let current: Double
    var minimumWidth: CGFloat = 42
    let onSelect: (Double) -> Void

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: minimumWidth), spacing: 6)],
            alignment: .leading,
            spacing: 6
        ) {
            ForEach(values, id: \.self) { value in
                chip(for: value)
            }
        }
    }

    private func chip(for value: Double) -> some View {
        let isSelected = abs(value - current) < 0.005

        return Button {
            onSelect(value)
        } label: {
            Text(DisplayWarmth.percentLabel(for: value))
                .font(.caption.monospacedDigit())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(
                    isSelected ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.12),
                    in: Capsule()
                )
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Set \(DisplayWarmth.percentLabel(for: value))"))
    }
}
