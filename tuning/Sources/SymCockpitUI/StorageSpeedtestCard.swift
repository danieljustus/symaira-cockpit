import SwiftUI
import SymCockpitCore
import SymairaTheme

@MainActor
struct StorageSpeedtestCard: View {
    @Bindable var model: SpeedtestModel
    let gate: AgentWorkGate
    let volumes: [StorageVolumeReport]

    private var targets: [(value: String?, label: String)] {
        [(nil, L("Home folder"))] + volumes.compactMap { volume in
            guard volume.mountPath.hasPrefix("/Volumes/"), volume.isReadOnly != true else { return nil }
            return (volume.mountPath, "\(volume.name) (\(volume.mountPath))")
        }
    }

    private var targetAvailable: Bool { targets.contains { $0.value == model.target } }
    private var canRun: Bool { !gate.isBusy && targetAvailable && SpeedtestModel.sizes.contains(model.sizeMiB) }

    var body: some View {
        PageCard(
            title: L("Speed Test"), icon: .chart,
            detail: L("Test your home folder or a writable drive mounted under /Volumes."),
            identifier: "storage-speedtest"
        ) {
            HStack(spacing: SymairaSpacing.small) {
                Picker(L("Test volume"), selection: Binding(get: { model.target }, set: { model.chooseTarget($0) })) {
                    ForEach(targets, id: \.value) { target in
                        Text(target.label).tag(target.value)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityLabel(L("Test volume"))
                TextField(L("Size (MiB)"), value: $model.sizeMiB, format: .number)
                    .frame(idealWidth: 72, maxWidth: 88)
                    .help(L("Test file size, 1–1024 MiB"))
                MutedNote("MiB")
                Button(L("Run Speed Test")) { Task { await model.run() } }
                    .symairaButtonStyle(.secondary)
                    .disabled(!canRun)
            }
            .disabled(gate.isBusy)
            if !SpeedtestModel.sizes.contains(model.sizeMiB) {
                SymairaNotice(message: L("Enter a file size from 1 to 1024 MiB."), tone: .warning)
            }
            if !targetAvailable {
                SymairaNotice(message: L("The selected volume is unavailable. Choose a mounted writable volume."), tone: .warning)
            }
            SectionStateView(
                state: model.state, loading: L("Writing and reading the test file…"),
                retry: canRun ? { Task { await model.run() } } : nil,
                idle: { MutedNote(L("The agent creates a temporary file on the selected volume, measures sequential write and read, then removes it.")) },
                loaded: { report in results(report) }
            )
        }
    }

    private func results(_ report: SpeedResult) -> some View {
        VStack(alignment: .leading, spacing: SymairaSpacing.small) {
            HStack(alignment: .top, spacing: SymairaSpacing.xLarge) {
                phase(L("Write"), report.write)
                phase(L("Read"), report.read)
            }
            MutedNote("\(report.target) · \(report.sizeMib) MiB")
            if report.cacheMode == "uncached" && !report.cacheModeApplied {
                SymairaNotice(message: L("macOS did not apply cache bypass. These speeds may include cached data."), tone: .warning)
            } else {
                MutedNote(report.cacheMode == "uncached" ? L("Cache bypass applied.") : L("Cache mode: %@.", report.cacheMode))
            }
            if report.cleanup.removed {
                MutedNote(L("Temporary test file removed."))
            } else {
                SymairaNotice(
                    title: L("Temporary Files Remain"),
                    message: report.cleanup.error ?? L("The agent could not remove its test files."),
                    tone: .warning
                )
            }
        }
    }

    private func phase(_ name: String, _ phase: SpeedResult.Phase) -> some View {
        CockpitStatValue(
            value: "\(phase.mibPerS.formatted(.number.precision(.fractionLength(1)))) MiB/s",
            label: name,
            detail: "\(phase.mbPerS.formatted(.number.precision(.fractionLength(1)))) MB/s · \(phase.durationSeconds.formatted(.number)) s"
        )
    }
}
