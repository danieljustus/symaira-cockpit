import SwiftUI
import SymCockpitCore
import SymairaTheme

/// Where the space of one folder goes: a tree of sizes, as deep as asked.
@MainActor
struct StorageSpaceCard: View {
    @Bindable var model: SpaceModel
    let gate: AgentWorkGate
    let isPrimary: Bool

    var body: some View {
        PageCard(
            title: L("Space Analysis"), icon: .folder,
            detail: L("Choose a folder to see which items take the space. Sizes are what the disk really allocates."),
            identifier: "storage-space"
        ) {
            controls
            SectionStateView(
                state: model.state, loading: L("Measuring “%@”… This can take a while for a large folder.", StorageFormat.shortPath(model.folder ?? "")),
                retry: gate.isBusy ? nil : { Task { await model.analyze() } },
                idle: { MutedNote(L("No folder chosen yet.")) },
                loaded: { report in tree(report) }
            )
        }
    }

    private var controls: some View {
        HStack(spacing: SymairaSpacing.small) {
            Button(L("Choose Folder…")) {
                if let path = FilePanels.chooseFolder(message: L("Choose the folder to analyse."), prompt: L("Analyse")) {
                    Task { await model.analyze(path) }
                }
            }
            .symairaButtonStyle(isPrimary ? .primary : .secondary)
            .disabled(gate.isBusy)
            Picker(L("Tree depth"), selection: $model.depth) {
                ForEach(SpaceModel.depths, id: \.self) { depth in
                    Text(depth == 1 ? L("1 level") : L("%d levels", depth)).tag(depth)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .accessibilityLabel(L("Tree depth"))
            .disabled(gate.isBusy)
            .onChange(of: model.depth) { _, _ in
                if model.folder != nil { Task { await model.analyze() } }
            }
            if let folder = model.folder {
                Text(StorageFormat.shortPath(folder))
                    .symairaText(.monoSmall)
                    .foregroundStyle(SymairaTokens.ink2)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(folder)
            }
            Spacer(minLength: 0)
        }
    }

    private func tree(_ report: SpaceReport) -> some View {
        let total = max(report.root.allocatedBytes, 1)
        return VStack(alignment: .leading, spacing: SymairaSpacing.xSmall) {
            HStack(spacing: SymairaSpacing.xLarge) {
                CockpitStatValue(value: StorageFormat.size(report.root.allocatedBytes), label: L("In This Folder"))
                CockpitStatValue(
                    value: StorageFormat.count(report.entriesVisited), label: L("Items Looked At"),
                    detail: report.errorCount > 0 ? L("%d could not be read", report.errorCount) : nil
                )
            }
            if report.truncated {
                SymairaNotice(message: L("The folder is too large to read completely; the tree shows what was measured before the agent stopped."), tone: .warning)
            }
            if let children = report.root.children {
                OutlineGroup(children, children: \.children) { node in
                    SpaceRow(node: node, total: total)
                }
            } else {
                MutedNote(report.errorCount > 0 ? L("No readable entries at this depth.") : L("No entries at this depth."))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Size tree of %@", report.path))
    }
}

private struct SpaceRow: View {
    let node: SpaceNode
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: SymairaSpacing.small) {
                SymairaIconView(node.isDirectory ? .folder : .document, size: 14)
                    .foregroundStyle(SymairaTokens.ink3)
                    .accessibilityHidden(true)
                Text(node.name)
                    .symairaText(.caption, respectsForeground: false)
                    .foregroundStyle(SymairaTokens.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: SymairaSpacing.small)
                Text(StorageFormat.size(node.allocatedBytes))
                    .symairaText(.monoSmall, respectsForeground: false)
                    .foregroundStyle(SymairaTokens.ink)
                    .monospacedDigit()
            }
            ProgressView(value: min(Double(node.allocatedBytes) / Double(total), 1))
                .progressViewStyle(CockpitProgressStyle(height: 3))
                .accessibilityLabel(L("Share of the folder"))
                .accessibilityValue(String(format: "%.0f%%", Double(node.allocatedBytes) / Double(total) * 100))
        }
        .help(node.name)
    }
}
