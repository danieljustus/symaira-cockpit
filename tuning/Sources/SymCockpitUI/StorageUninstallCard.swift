import SwiftUI
import SymCockpitCore
import SymairaTheme

@MainActor
struct StorageUninstallCard: View {
    let model: UninstallModel
    let gate: AgentWorkGate

    var body: some View {
        PageCard(title: L("Uninstall an App"), icon: .remove, identifier: "storage-uninstall") {
            Button(L("Choose App…")) {
                if let path = FilePanels.chooseApp() {
                    Task { await model.plan(appPath: path) }
                }
            }
            .symairaButtonStyle(.secondary)
            .disabled(gate.isBusy || model.confirmation != nil)
            if let confirmation = model.confirmation {
                PlanConfirmationView(
                    model: confirmation, summary: L("Moves the approved app and related items to the Trash."),
                    confirmTitle: L("Move to Trash"), onClose: { model.closeConfirmation() }
                )
            } else {
                SectionStateView(
                    state: model.state, loading: L("Checking the app and its leftovers…"),
                    retry: retry, idle: { MutedNote(L("Choose an app to see its related files and exclusions.")) },
                    loaded: { plan in details(plan) }
                )
            }
        }
    }

    private var retry: (() -> Void)? {
        guard let path = model.appPath, !gate.isBusy else { return nil }
        return { Task { await model.plan(appPath: path) } }
    }

    private func details(_ plan: UninstallPlan) -> some View {
        VStack(alignment: .leading, spacing: SymairaSpacing.small) {
            Text(plan.appName)
                .symairaText(.subheading)
            MutedNote("\(plan.bundleID) · \(plan.appPath)")
            if plan.items.isEmpty {
                MutedNote(L("The agent found no items it can move to the Trash."))
            } else {
                DisclosureGroup(L("%d items · %@", plan.items.count, StorageFormat.size(plan.totalBytes))) {
                    ForEach(plan.items) { item in
                        VStack(alignment: .leading, spacing: SymairaSpacing.xSmall) {
                            Text(StorageFormat.shortPath(item.path))
                                .symairaText(.body)
                                .textSelection(.enabled)
                            MutedNote("\(AgentText.uninstallCategory(id: item.category)) · \(StorageFormat.size(item.bytes))")
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .symairaText(.body)
                Button(L("Review Uninstall Plan…")) { model.review() }
                    .symairaButtonStyle(.secondary)
                    .disabled(gate.isBusy)
            }
            if !plan.excluded.isEmpty {
                DisclosureGroup(L("%d excluded items", plan.excluded.count)) {
                    ForEach(plan.excluded) { item in
                        VStack(alignment: .leading, spacing: SymairaSpacing.xSmall) {
                            Text(StorageFormat.shortPath(item.path))
                                .symairaText(.body)
                                .textSelection(.enabled)
                            MutedNote(AgentText.uninstallReason(item.reason))
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .symairaText(.body)
            }
        }
    }
}
