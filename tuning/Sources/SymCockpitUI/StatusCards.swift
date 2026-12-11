import SwiftUI
import SymairaTheme
import SymCockpitCore

// MARK: - Shared card chrome

/// The panel background shared by every card in the status popover.
struct CardStyle: ViewModifier {
    var borderColor: Color = SymairaTokens.line
    @Environment(\.tunePanelChrome) private var chrome
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .padding(chrome == .embedded ? SymairaSpacing.xLarge : SymairaSpacing.medium)
            .background(SymairaTokens.surface)
            .clipShape(RoundedRectangle(cornerRadius: SymairaRadius.card))
            .overlay(
                RoundedRectangle(cornerRadius: SymairaRadius.card)
                    .stroke(contrast == .increased ? SymairaTokens.ink3 : borderColor,
                            lineWidth: contrast == .increased ? 2 : 1)
            )
            .cockpitProtected(hill: true)
    }
}

extension View {
    func cardStyle(borderColor: Color = SymairaTokens.line) -> some View {
        modifier(CardStyle(borderColor: borderColor))
    }
}

// MARK: - Header / footer

struct StatusHeaderView: View {
    /// Defaults match the standalone Tune app; the cockpit host overrides
    /// both via ``StatusBarController/panelTitle`` and its version provider
    /// so the popover reads "SYMAIRA COCKPIT" + the cockpit's own version
    /// instead of Tune's — the two were previously out of sync, which is
    /// exactly what made the app read as several tools stapled together.
    var title: String = "SYMAIRA COCKPIT"
    var version: String = TuneVersion.current

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .symairaText(.heading)
                    .foregroundStyle(SymairaTokens.selected)
                Text("v\(version)")
                    .symairaText(.monoSmall)
                    .foregroundStyle(SymairaTokens.ink3)
            }
            Spacer()
            Circle()
                .fill(SymairaTokens.positive.opacity(0.8))
                .frame(width: 6, height: 6)
        }
        .padding(.horizontal, SymairaSpacing.xSmall)
    }
}

/// The three numbers people open this panel for, on one line under the title.
///
/// Reads `model.metrics` in its own body so a metrics tick invalidates this
/// strip and nothing else (see ``MainStatusView``).
@MainActor
struct LiveSummaryStrip: View {
    let model: TuneViewModel
    var isExpanded = false

    var body: some View {
        HStack(spacing: SymairaSpacing.small) {
            chip("cpu", label: "CPU", symbol: "cpu.fill", text: cpuText)
            chip("ram", label: L("Memory"), symbol: "memorychip.fill", text: memoryText)
            chip("thermal", label: L("Thermal"), symbol: "thermometer.medium", text: thermalText, tint: thermalColor)
        }
        .padding(.horizontal, isExpanded ? 0 : SymairaSpacing.xSmall)
    }

    private func chip(
        _ id: String,
        label: String,
        symbol: String,
        text: String,
        tint: Color = SymairaTokens.selected
    ) -> some View {
        HStack(spacing: isExpanded ? SymairaSpacing.small : SymairaSpacing.xSmall) {
            SymairaIconView(symbol: symbol, size: isExpanded ? 24 : 12)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: SymairaSpacing.xSmall) {
                if isExpanded {
                    Text(label)
                        .symairaText(.caption, respectsForeground: false)
                        .foregroundStyle(SymairaTokens.ink2)
                }
                Text(text)
                    .symairaText(isExpanded ? .heading : .monoSmall, respectsForeground: false)
                    .monospacedDigit()
                    .foregroundStyle(SymairaTokens.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .padding(.horizontal, isExpanded ? SymairaSpacing.large : SymairaSpacing.small)
        .padding(.vertical, isExpanded ? SymairaSpacing.medium : 3)
        .frame(maxWidth: isExpanded ? .infinity : nil, alignment: .leading)
        .background(SymairaTokens.surface)
        .clipShape(RoundedRectangle(cornerRadius: SymairaRadius.control))
        .overlay(
            RoundedRectangle(cornerRadius: SymairaRadius.control)
                .stroke(SymairaTokens.line, lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(text)
        .accessibilityIdentifier(id)
        .cockpitProtected(hill: true)
    }

    // Both chips go through the shared core formatter rather than formatting
    // here: `totalUtilization` is a fraction, not a percentage, and a second
    // copy of that knowledge in the view is exactly how this strip first
    // shipped a CPU reading of "0%" next to a metrics card saying 26%.
    private var cpuText: String {
        guard let report = model.metrics else { return "—" }
        return MetricFormatting.fallbackValue(.cpu, report: report) ?? "—"
    }

    private var memoryText: String {
        guard let report = model.metrics else { return "—" }
        return MetricFormatting.fallbackValue(.memory, report: report, style: model.metricStyle(for: .memory)) ?? "—"
    }

    /// Sensors are only polled while the panel is open, so the very first frame
    /// after opening has none yet — say so instead of claiming "nominal".
    private var thermalText: String {
        model.sensors?.thermalPressureTitle ?? "…"
    }

    private var thermalColor: Color {
        guard model.sensors != nil else { return SymairaTokens.ink3 }
        switch thermalText.lowercased() {
        case "nominal": return SymairaTokens.positive
        case "fair": return SymairaTokens.warning
        default: return SymairaTokens.critical
        }
    }
}

struct StatusFooterView: View {
    let openPreferences: () -> Void

    var body: some View {
        HStack {
            Button(action: openPreferences) {
                Text(L("Preferences…"))
                    .symairaText(.caption)
                    .foregroundStyle(SymairaTokens.ink2)
                    .padding(.horizontal, SymairaSpacing.medium)
                    .padding(.vertical, SymairaSpacing.small)
                    .background(SymairaTokens.surface)
                    .clipShape(RoundedRectangle(cornerRadius: SymairaRadius.control))
                    .overlay(
                        RoundedRectangle(cornerRadius: SymairaRadius.control)
                            .stroke(SymairaTokens.line, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                NSApp.terminate(nil)
            } label: {
                Text(L("Quit"))
            }
            .symairaButtonStyle(.secondary)
        }
        .padding(.top, SymairaSpacing.xSmall)
    }
}

// MARK: - System status

/// Battery and thermal readout.
///
/// `Equatable` on the two reports: while neither changes — which is most
/// refreshes — SwiftUI skips this subtree entirely.
struct SystemStatusCard: View, Equatable {
    let battery: BatteryReport?
    let sensors: SensorReport?
    @Environment(\.tunePanelChrome) private var chrome

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.battery == rhs.battery && lhs.sensors == rhs.sensors
    }

    var body: some View {
        VStack(spacing: SymairaSpacing.small - 2) {
            HStack {
                Text(L("SYSTEM STATUS"))
                    .symairaText(.sectionLabel)
                    .foregroundStyle(SymairaTokens.ink3)
                Spacer()
            }

            // The window renders this card full-width: battery and thermal
            // side by side, so the row's right half is not dead space. The
            // popover keeps the compact stacked form.
            if chrome == .embedded {
                HStack(alignment: .top, spacing: SymairaSpacing.xLarge) {
                    batteryBlock
                        .frame(maxWidth: .infinity, alignment: .leading)
                    thermalBlock
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                batteryBlock
                thermalBlock
            }
        }
        .cardStyle()
    }

    private var batteryBlock: some View {
        HStack(spacing: 8) {
            SymairaIconView(symbol: batteryIcon, size: 18)
                .foregroundStyle(SymairaTokens.selected)
            VStack(alignment: .leading, spacing: 1) {
                Text(batteryState)
                    .symairaText(chrome == .embedded ? .body : .caption, respectsForeground: false)
                    .foregroundStyle(SymairaTokens.ink)
                Text(batteryDetails)
                    .symairaText(.caption)
                    .foregroundStyle(SymairaTokens.ink2)
            }
            Spacer()
        }
        .padding(.vertical, SymairaSpacing.xSmall)
    }

    private var thermalBlock: some View {
        HStack(spacing: 8) {
            SymairaIconView(.temperature, size: 18)
                .foregroundStyle(SymairaTokens.selected)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(L("Thermal:"))
                        .symairaText(chrome == .embedded ? .body : .caption, respectsForeground: false)
                        .foregroundStyle(SymairaTokens.ink)
                    Text(sensors?.thermalPressureTitle ?? L("Loading…"))
                        .symairaText(chrome == .embedded ? .body : .caption, respectsForeground: false)
                        .foregroundStyle(thermalColor)
                }
                if let details = sensorDetails {
                    Text(details)
                        .symairaText(.caption)
                        .foregroundStyle(SymairaTokens.ink2)
                }
            }
            Spacer()
        }
        .padding(.vertical, SymairaSpacing.xSmall)
    }

    // MARK: Derived text

    private var batteryIcon: String {
        guard let battery, battery.present else { return "battery.0" }
        if battery.charging == true { return "battery.100.bolt" }
        guard let percent = battery.currentCapacityPercent else { return "battery.50" }
        if percent > 80 { return "battery.100" }
        if percent > 50 { return "battery.75" }
        if percent > 25 { return "battery.50" }
        return "battery.25"
    }

    private var batteryState: String {
        guard let battery else { return L("Loading battery…") }
        guard battery.present else { return L("No Battery Detected") }
        let capacity = battery.currentCapacityPercent.map { "\($0)%" } ?? L("Unknown")
        let state: String
        if battery.charging == true {
            state = L("Charging")
        } else if battery.externalConnected == true {
            state = L("On AC")
        } else {
            state = L("On Battery")
        }
        return "\(capacity) (\(state))"
    }

    private var batteryDetails: String {
        guard let battery else { return L("Waiting for a reading") }
        guard battery.present else { return L("Desktop Mac") }
        let health = battery.healthPercent.map { L("%d %% Health", $0) } ?? ""
        let cycles = battery.cycleCount.map { L("%d Cycles", $0) } ?? ""
        let separator = !health.isEmpty && !cycles.isEmpty ? " · " : ""
        return "\(health)\(separator)\(cycles)"
    }

    private var thermalColor: Color {
        guard let sensors else { return SymairaTokens.ink3 }
        switch sensors.thermalPressure.lowercased() {
        case "nominal": return SymairaTokens.positive
        case "fair": return SymairaTokens.warning
        default: return SymairaTokens.critical
        }
    }

    private var sensorDetails: String? {
        guard let sensors, !sensors.temperatures.isEmpty || !sensors.fans.isEmpty else {
            // Two different situations, previously reported with one (wrong)
            // sandbox message: the SMC never answered at all, or it answered
            // but reports no sensors this Mac exposes to us.
            guard let sensors else { return nil }
            return sensors.smcSupported
                ? L("No detailed sensors reported")
                : L("SMC unavailable on this macOS build")
        }
        var parts: [String] = []
        if let cpu = sensors.temperatures.first(where: { $0.label.contains("CPU") }) {
            parts.append(String(format: "CPU: %.1f°C", cpu.celsius))
        }
        if let fan = sensors.fans.first {
            parts.append(L("Fan: %d RPM", fan.rpm))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - Connected displays

/// The attached-display list. Changes only when a monitor is plugged in, so
/// `Equatable` keeps it out of every other refresh.
struct DisplaysCard: View, Equatable {
    let displays: [DisplayInfo]

    var body: some View {
        VStack(spacing: SymairaSpacing.xSmall + 1) {
            HStack {
                Text(L("CONNECTED DISPLAYS"))
                    .symairaText(.sectionLabel)
                    .foregroundStyle(SymairaTokens.ink3)
                Spacer()
            }

            if displays.isEmpty {
                Text(L("No active displays found"))
                    .symairaText(.caption)
                    .foregroundStyle(SymairaTokens.ink2)
            } else {
                ForEach(displays, id: \.displayID) { display in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(display.name)
                                .symairaText(.caption)
                                .foregroundStyle(SymairaTokens.ink)
                            Text(display.isBuiltin == true ? L("Built-in Display") : L("External Display"))
                                .symairaText(.caption)
                                .foregroundStyle(SymairaTokens.ink2)
                        }
                        Spacer()
                        if display.edrCapable {
                            Text("EDR \(String(format: "%.1f", display.maxEDRHeadroom))x")
                                .symairaText(.monoSmall)
                                .padding(.horizontal, SymairaSpacing.small)
                                .padding(.vertical, SymairaSpacing.xSmall)
                                .background(SymairaTokens.raised)
                                .foregroundStyle(SymairaTokens.ink)
                                .clipShape(RoundedRectangle(cornerRadius: SymairaRadius.control))
                        }
                    }
                    .padding(.vertical, SymairaSpacing.xSmall)
                }
            }
        }
        .cardStyle()
    }
}
