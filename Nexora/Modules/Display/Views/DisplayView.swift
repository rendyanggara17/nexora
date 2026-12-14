import AppKit
import SwiftUI

struct DisplayView: View {
    let environment: AppEnvironment

    private var service: DisplayService? {
        environment.displayService
    }

    var body: some View {
        Group {
            if let service {
                content(service)
            } else {
                ContentUnavailableView {
                    Label("Display module unavailable", systemImage: "display")
                } description: {
                    Text("The Display module did not initialize. Check the module status in Overview.")
                }
            }
        }
        .navigationTitle("Display")
    }

    private func content(_ service: DisplayService) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                displayHeader(service)
                resolutionCard(service)
                brightnessCard(service)
                warmthCard(service)
                footnote
            }
            .padding(24)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            service.refresh()
        }
        .alert("Display", isPresented: errorBinding(service)) {
            Button("OK", role: .cancel) {
                service.dismissError()
            }
        } message: {
            Text(service.lastErrorMessage ?? "")
        }
    }

    private func errorBinding(_ service: DisplayService) -> Binding<Bool> {
        Binding(
            get: { service.lastErrorMessage != nil },
            set: { if !$0 { service.dismissError() } }
        )
    }

    // MARK: - Header

    private func displayHeader(_ service: DisplayService) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "display")
                    .font(.title2)
                    .foregroundStyle(.secondary)

                if service.displays.count > 1 {
                    Picker("Display", selection: displayBinding(service)) {
                        ForEach(service.displays) { display in
                            Text(display.name).tag(display.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 260)
                } else if let display = service.displays.first {
                    Text(display.name)
                        .font(.title3.weight(.semibold))
                } else {
                    Text("No active display")
                        .font(.title3.weight(.semibold))
                }

                Spacer()
            }

            if let mode = service.currentMode {
                Text("Now \(mode.pointWidth) × \(mode.pointHeight) points at \(mode.pixelWidth) × \(mode.pixelHeight) pixels.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func displayBinding(_ service: DisplayService) -> Binding<CGDirectDisplayID> {
        Binding(
            get: { service.selectedDisplayID },
            set: { service.selectDisplay($0) }
        )
    }

    // MARK: - Resolution

    private func resolutionCard(_ service: DisplayService) -> some View {
        card("Resolution", systemImage: "rectangle.on.rectangle") {
            if service.options.isEmpty {
                Text("This display did not report any usable resolutions.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(service.options.enumerated()), id: \.element.id) { index, option in
                        if index > 0 {
                            Divider()
                        }
                        resolutionRow(option, service: service)
                    }
                }
                .background(.quinary, in: RoundedRectangle(cornerRadius: 8))

                HStack {
                    if service.isUsingFallbackOptions {
                        Text("This display reports none of the 4K presets, so its own sizes are listed.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button("Restore Original") {
                        service.restoreInitialResolution()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private func resolutionRow(
        _ option: DisplayResolutionOption,
        service: DisplayService
    ) -> some View {
        let isCurrent = service.isCurrent(option)

        return Button {
            service.applyResolution(option)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isCurrent ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)

                VStack(alignment: .leading, spacing: 2) {
                    Text(option.preset.title)
                        .font(.body.weight(.medium))

                    Text(detail(for: option))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if option.isHiDPI {
                    Text("HiDPI")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(service.isApplyingResolution)
    }

    private func detail(for option: DisplayResolutionOption) -> String {
        let pixels = "\(option.mode.pixelWidth) × \(option.mode.pixelHeight) px"
        let prefix = option.isHiDPI ? "Retina" : "Native pixels"
        return "\(prefix) · \(pixels)"
    }

    // MARK: - Brightness

    private func brightnessCard(_ service: DisplayService) -> some View {
        card("Brightness", systemImage: "sun.min") {
            filterRow(
                title: "Reduce white point",
                subtitle: "Lowers the brightest white like iOS, without changing hue. Also dims the screen for a dark room.",
                value: service.whitePoint,
                binding: Binding(
                    get: { service.whitePoint },
                    set: { service.setWhitePoint($0) }
                )
            )

            DisplayPresetChips(
                values: DisplayPresets.levels,
                current: service.whitePoint
            ) { preset in
                service.setWhitePoint(preset)
            }

            HStack {
                Button("Reset Filters") {
                    service.resetFilters()
                }
                .controlSize(.small)
                .disabled(!service.hasActiveFilters)

                Spacer()
            }

            Text(memoryNote)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func filterRow(
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        value: Double,
        binding: Binding<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Text(DisplayWarmth.percentLabel(for: value))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }

            Slider(value: binding, in: 0...1, step: 0.01) {
                Text(title)
            }
            .labelsHidden()
        }
    }

    private var memoryNote: String {
        "Warmth and white point share one 12 KB gamma table per display."
    }

    // MARK: - Warm filter

    private func warmthCard(_ service: DisplayService) -> some View {
        card("Night filter", systemImage: "moon.fill") {
            Toggle(isOn: warmthBinding(service)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Warm the display")
                    Text("A gamma-level amber tint that does not block clicks.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if service.isWarmthEnabled {
                HStack(spacing: 14) {
                    swatch(for: service.warmth)

                    Slider(
                        value: warmthValueBinding(service),
                        in: 0...1,
                        step: 0.01
                    ) {
                        Text("Warmth")
                    } minimumValueLabel: {
                        Image(systemName: "sun.max")
                    } maximumValueLabel: {
                        Image(systemName: "moon")
                    }
                    .labelsHidden()

                    Text(DisplayWarmth.percentLabel(for: service.warmth))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }

                DisplayPresetChips(
                    values: DisplayPresets.levels,
                    current: service.warmth
                ) { preset in
                    service.setWarmth(preset)
                }
            }
        }
    }

    private func warmthBinding(_ service: DisplayService) -> Binding<Bool> {
        Binding(
            get: { service.isWarmthEnabled },
            set: { service.setWarmthEnabled($0) }
        )
    }

    private func warmthValueBinding(_ service: DisplayService) -> Binding<Double> {
        Binding(
            get: { service.warmth },
            set: { service.setWarmth($0) }
        )
    }

    private func swatch(for warmth: Double) -> some View {
        let green = Double(DisplayWarmth.greenScale(for: warmth))
        let blue = Double(DisplayWarmth.blueScale(for: warmth))

        return RoundedRectangle(cornerRadius: 6)
            .fill(Color(red: 1, green: green, blue: blue))
            .frame(width: 34, height: 22)
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(.separator)
            }
            .accessibilityHidden(true)
    }

    private var footnote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Every filter is one gamma table per display, so warmth and reduce white point together still cost about 12 KB and never intercept clicks.")
            Text("Screen recordings and screenshots keep the original colors, HDR/EDR video is unaffected, and the filters are restored after wake, a resolution change, or quitting Nexora.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    // MARK: - Helpers

    private func card<Content: View>(
        _ title: LocalizedStringKey,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: systemImage)
                .font(.headline)

            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.separator.opacity(0.7))
        }
    }
}
