import SwiftUI
import SymCockpitCore
import SymairaTheme

/// Cleanup by catalog: choose the categories, scan, see what would go, then confirm the plan.
@MainActor
struct StorageCleanCard: View {
    let model: CleanModel
    let gate: AgentWorkGate

    var body: some View {
        PageCard(
            title: L("Clean Up"), icon: .remove,
            detail: L("Caches, logs and build products that apps and Xcode rebuild. Scanning changes nothing; you confirm before anything moves."),
            identifier: "storage-clean"
        ) {
            if model.categoryIDs.isEmpty {
                SymairaNotice(message: L("This agent does not offer cleanup categories."), tone: .warning)
            } else {
                categories
            }
            HStack(spacing: SymairaSpacing.small) {
                Button(L("Scan")) { Task { await model.scanSelected() } }
                    .symairaButtonStyle(.secondary)
                    .disabled(gate.isBusy || model.selected.isEmpty || model.confirmation != nil)
                    .help(model.selected.isEmpty ? L("Choose at least one category.") : L("Look for what can be removed"))
                if model.selected.isEmpty && !model.categoryIDs.isEmpty {
                    MutedNote(L("Choose at least one category."))
                }
            }
            if let confirmation = model.confirmation {
                PlanConfirmationView(
                    model: confirmation, summary: summary(model.scan.value),
                    confirmTitle: model.scan.value?.hasPermanentRemoval == true ? L("Delete Permanently") : L("Move to Trash"),
                    onClose: { model.closeConfirmation() }
                )
                .accessibilityIdentifier("clean-plan-confirmation")
            } else {
                SectionStateView(
                    state: model.scan, loading: L("Scanning the chosen categories…"),
                    retry: gate.isBusy ? nil : { Task { await model.scanSelected() } },
                    idle: { MutedNote(L("Nothing scanned yet.")) },
                    loaded: { scan in result(scan) }
                )
            }
        }
    }

    private var categories: some View {
        VStack(alignment: .leading, spacing: SymairaSpacing.xSmall) {
            ForEach(model.categoryIDs, id: \.self) { id in
                let title = model.scan.value?.categories.first { $0.id == id }?.localizedTitle ?? CleanModel.title(of: id)
                Toggle(isOn: Binding(get: { model.isSelected(id) }, set: { model.setSelected(id, $0) })) {
                    Text(title)
                        .symairaText(.body, respectsForeground: false)
                        .foregroundStyle(SymairaTokens.ink)
                }
                .toggleStyle(.checkbox)
                .disabled(gate.isBusy || model.confirmation != nil)
                .accessibilityLabel(L("Include %@", title))
            }
        }
    }

    private func result(_ scan: CleanScan) -> some View {
        VStack(alignment: .leading, spacing: SymairaSpacing.small) {
            ForEach(scan.categories) { category in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: SymairaSpacing.small) {
                        Text(category.localizedTitle)
                            .symairaText(.body, respectsForeground: false)
                            .foregroundStyle(SymairaTokens.ink)
                        if category.permanent {
                            SymairaBadge(L("Permanent"), tone: .warning, icon: .warning)
                        }
                        Spacer(minLength: SymairaSpacing.small)
                        Text(L("%d items · %@", category.items, StorageFormat.size(category.bytes)))
                            .symairaText(.caption, respectsForeground: false)
                            .foregroundStyle(SymairaTokens.ink2)
                            .monospacedDigit()
                    }
                    MutedNote(category.localizedReason)
                }
                .accessibilityElement(children: .combine)
            }
            if scan.itemCount == 0 {
                SymairaNotice(message: L("Nothing to clean in the chosen categories."), tone: .positive)
            } else {
                Text(L("%@ items, %@ in total", StorageFormat.count(scan.itemCount), StorageFormat.size(scan.totalBytes)))
                    .symairaText(.body, respectsForeground: false)
                    .foregroundStyle(SymairaTokens.ink)
                    .monospacedDigit()
                if scan.skipped > 0 {
                    MutedNote(L("%d entries were excluded by the agent.", scan.skipped))
                }
                Button(L("Review Plan…")) { model.review() }
                    .symairaButtonStyle(.secondary)
                    .disabled(gate.isBusy)
            }
        }
    }

    private func summary(_ scan: CleanScan?) -> String? {
        guard let scan else { return nil }
        let what = L("%@ items, %@", StorageFormat.count(scan.itemCount), StorageFormat.size(scan.totalBytes))
        return scan.hasPermanentRemoval
            ? L("Moves %@ to the Trash; categories marked Permanent are removed for good.", what)
            : L("Moves %@ to the Trash. You can put them back from there.", what)
    }
}
