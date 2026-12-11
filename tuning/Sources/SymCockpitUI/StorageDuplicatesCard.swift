import SwiftUI
import SymCockpitCore
import SymairaTheme

@MainActor
struct StorageDuplicatesCard: View {
    @Bindable var model: DuplicatesModel
    let gate: AgentWorkGate

    var body: some View {
        PageCard(title: L("Duplicate Files"), icon: .copy, identifier: "storage-duplicates") {
            controls
            if let confirmation = model.confirmation {
                PlanConfirmationView(
                    model: confirmation, summary: L("Moves the selected copies to the Trash and keeps a verified copy in each group."),
                    confirmTitle: L("Move to Trash"), onClose: { model.closeConfirmation() }
                )
            } else if model.planning {
                ProgressView(L("Checking the selected files and recording the removal plan…"))
            } else {
                SectionStateView(
                    state: model.state, loading: L("Searching for identical files…"),
                    retry: gate.isBusy ? nil : { Task { await model.search() } },
                    idle: { MutedNote(L("Choose a folder to search for identical files.")) },
                    loaded: { scan in results(scan) }
                )
            }
        }
    }

    private var controls: some View {
        HStack(spacing: SymairaSpacing.small) {
            Button(L("Choose Folder…")) {
                if let path = FilePanels.chooseFolder(message: L("Choose the folder to search for duplicates."), prompt: L("Search")) {
                    Task { await model.search(path) }
                }
            }
            .symairaButtonStyle(.secondary)
            Picker(L("Minimum file size"), selection: $model.minimumSize) {
                ForEach(DuplicatesModel.minimumSizes, id: \.bytes) { option in
                    Text(option.label).tag(option.bytes)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .accessibilityLabel(L("Minimum file size"))
            if model.folder != nil {
                Button(L("Search Again")) { Task { await model.search() } }
                    .symairaButtonStyle(.secondary)
            }
        }
        .disabled(gate.isBusy || model.confirmation != nil)
    }

    private func results(_ scan: DuplicateScan) -> some View {
        VStack(alignment: .leading, spacing: SymairaSpacing.small) {
            MutedNote(L("%@ · %@ files · Minimum %@", scan.root, StorageFormat.count(scan.filesSeen), StorageFormat.size(scan.minSize)))
            if scan.unreadable > 0 || scan.hardlinksSkipped > 0 {
                SymairaNotice(
                    message: L("%d unreadable files · %d hard links skipped", scan.unreadable, scan.hardlinksSkipped),
                    tone: .warning
                )
            }
            if scan.groups.isEmpty {
                MutedNote(L("No identical files found. Try another folder or a smaller minimum size."))
            } else {
                MutedNote(L("%d groups · Up to %@ reclaimable. Keep at least one copy per group.", scan.groupCount, StorageFormat.size(scan.reclaimableBytes)))
                selection
                LazyVStack(alignment: .leading, spacing: SymairaSpacing.small) {
                    ForEach(scan.groups) { group in groupRow(group) }
                }
            }
        }
    }

    private var selection: some View {
        VStack(alignment: .leading, spacing: SymairaSpacing.small) {
            HStack(spacing: SymairaSpacing.small) {
                Button(L("Mark All but One")) { model.markAllButFirst() }
                    .symairaButtonStyle(.secondary)
                Button(L("Clear Selection")) { model.clearSelection() }
                    .symairaButtonStyle(.secondary)
                    .disabled(model.selectedCount == 0)
            }
            HStack(spacing: SymairaSpacing.small) {
                Button(L("Review Removal Plan…")) { Task { await model.requestRemoval() } }
                    .symairaButtonStyle(.secondary)
                    .disabled(model.selectedCount == 0)
                MutedNote(L("%d selected · %@", model.selectedCount, StorageFormat.size(model.selectedBytes)))
            }
            if let failure = model.failure {
                SymairaNotice(message: failure, tone: .warning)
            }
        }
        .disabled(gate.isBusy)
    }

    private func groupRow(_ group: DuplicateGroup) -> some View {
        DisclosureGroup(L("%d copies · %@ each", group.files.count, StorageFormat.size(group.size))) {
            VStack(alignment: .leading, spacing: SymairaSpacing.xSmall) {
                ForEach(group.files, id: \.self) { path in
                    let canMark = model.canMark(path, in: group)
                    Toggle(isOn: Binding(get: { model.isSelected(path) }, set: { _ in model.toggle(path, in: group) })) {
                        Text(StorageFormat.shortPath(path) + (canMark ? "" : " · " + L("Keeping this copy")))
                            .symairaText(.body)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                    .toggleStyle(.checkbox)
                    .disabled(!canMark || gate.isBusy)
                    .help(path)
                    .accessibilityLabel(canMark ? L("Mark %@ for removal", path) : L("Keeping %@", path))
                }
            }
        }
        .symairaText(.body)
    }
}
