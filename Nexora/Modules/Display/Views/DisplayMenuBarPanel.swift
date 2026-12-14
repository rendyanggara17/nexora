import AppKit
import SwiftUI

/// Quick controls that live in the macOS menu bar.
///
/// Keeping this panel thin matters: it reads the same `DisplayService` as the
/// sidebar, so it never owns a second copy of the display state, and every
/// effect still costs one gamma table per display.
struct DisplayMenuBarPanel: View {
    private let environment: AppEnvironment?
    private let serviceOverride: DisplayService?

    @Environment(\.openWindow) private var openWindow

    init(environment: AppEnvironment) {
        self.environment = environment
        self.serviceOverride = nil
    }

    /// Used by tests to render the panel without booting the whole app.
    init(service: DisplayService) {
        self.environment = nil
        self.serviceOverride = service
    }

    private var service: DisplayService? {
        serviceOverride ?? environment?.displayService
    }

    var body: some View {
        Group {
            if let service {
                content(service)
            } else {
                unavailable
            }
        }
        .frame(width: 320)
        .task {
            await environment?.start()
        }
    }

    private var unavailable: some View {
        VStack(spacing: 8) {
            Image(systemName: "display")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("Display module unavailable")
                .font(.callout.weight(.medium))
            Text("Open Nexora and check the module status in Overview.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(18)
    }

    private func content(_ service: DisplayService) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(service)
            Divider()
            resolutionSection(service)
            Divider()
            filterSection(service)
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 320)
    }

    // MARK: - Header

    private func header(_ service: DisplayService) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(displayName(service))
                    .font(.headline)

                if let mode = service.currentMode {
                    Text("\(mode.pointWidth) × \(mode.pointHeight) pt · \(mode.pixelWidth) × \(mode.pixelHeight) px")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if service.displays.count > 1 {
                Menu {
                    ForEach(service.displays) { display in
                        Button {
                            service.selectDisplay(display.id)
                        } label: {
                            if display.id == service.selectedDisplayID {
                                Label(display.name, systemImage: "checkmark")
                            } else {
                                Text(display.name)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "rectangle.on.rectangle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Choose display")
            }
        }
    }

    private func displayName(_ service: DisplayService) -> String {
        service.displays.first(where: { $0.id == service.selectedDisplayID })?.name
            ?? "Display"
    }

    // MARK: - Resolution

    private func resolutionSection(_ service: DisplayService) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Resolution")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if service.options.isEmpty {
                Text("No usable resolutions reported.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                // A plain ScrollView gives a `MenuBarExtra` no intrinsic height, so
                // the list gets an explicit row-based height instead.
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(service.options) { option in
                            resolutionRow(option, service: service)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: rowListHeight(for: service.options.count))
            }
        }
    }

    /// Rows are ~22 pt tall; the list grows with its content and caps at 210 pt.
    private func rowListHeight(for count: Int) -> CGFloat {
        min(CGFloat(count) * 22 + 6, 210)
    }

    private func resolutionRow(
        _ option: DisplayResolutionOption,
        service: DisplayService
    ) -> some View {
        let isCurrent = service.isCurrent(option)

        return Button {
            service.applyResolution(option)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isCurrent ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
                    .imageScale(.small)

                Text(option.preset.title)
                    .font(.callout)

                if option.isHiDPI {
                    Text("HiDPI")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(service.isApplyingResolution)
    }

    // MARK: - Filters

    private func filterSection(_ service: DisplayService) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(
                get: { service.isWarmthEnabled },
                set: { service.setWarmthEnabled($0) }
            )) {
                Text("Warm night filter")
                    .font(.callout.weight(.medium))
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            if service.isWarmthEnabled {
                compactSlider(
                    title: "Warmth",
                    value: service.warmth,
                    binding: Binding(
                        get: { service.warmth },
                        set: { service.setWarmth($0) }
                    )
                )
            }

            compactSlider(
                title: "Reduce white point",
                value: service.whitePoint,
                binding: Binding(
                    get: { service.whitePoint },
                    set: { service.setWhitePoint($0) }
                )
            )

            HStack {
                Text("One 12 KB gamma table per display.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Spacer()

                Button("Reset") {
                    service.resetFilters()
                }
                .controlSize(.mini)
                .disabled(!service.hasActiveFilters)
            }
        }
    }

    private func compactSlider(
        title: LocalizedStringKey,
        value: Double,
        binding: Binding<Double>
    ) -> some View {
        HStack(spacing: 8) {
            Slider(value: binding, in: 0...1, step: 0.01) {
                Text(title)
            }
            .controlSize(.mini)

            Text(DisplayWarmth.percentLabel(for: value))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
        }
        .help(Text(title))
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                NSApp.activate(ignoringOtherApps: true)

                if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
                    window.makeKeyAndOrderFront(nil)
                } else {
                    openWindow(id: NexoraWindow.main)
                }
            } label: {
                Label("Open Nexora", systemImage: "macwindow")
            }
            .controlSize(.small)

            Spacer()

            Button("Quit") {
                NSApp.terminate(nil)
            }
            .controlSize(.small)
        }
    }
}
