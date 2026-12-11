import SwiftUI
import SymCockpitCore
import SymairaTheme

/// The same read-only volume list in the cockpit and menu-bar popover.
struct StorageVolumesCard: View {
    let volumes: [StorageVolumeReport]?
    var hiddenVolumeIDs: Set<String> = []
    /// Nil in passive previews: no preference object or write path is acquired.
    var visibility: ((StorageVolumeReport) -> Binding<Bool>)?

    var visibleVolumes: [StorageVolumeReport]? {
        volumes?.filter { !hiddenVolumeIDs.contains($0.selectionID) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SymairaSpacing.medium) {
            HStack {
                Text(L("STORAGE VOLUMES"))
                    .symairaText(.sectionLabel)
                    .foregroundStyle(SymairaTokens.ink3)
                Spacer()
                if let visibleVolumes {
                    Text("\(visibleVolumes.count)")
                        .symairaText(.monoSmall)
                        .foregroundStyle(SymairaTokens.ink2)
                }
                selectionMenu
            }

            if let visibleVolumes {
                if visibleVolumes.isEmpty {
                    statusText(volumes?.isEmpty == true
                        ? L("No mounted storage volumes found")
                        : L("No volumes selected. Use Choose… to show volumes."))
                }
                ForEach(visibleVolumes) { volume in
                    volumeRow(volume)
                }
                if !visibleVolumes.isEmpty {
                    statusText(L("Available space can include purgeable data. APFS volumes may share capacity."))
                }
            } else {
                statusText(L("Loading storage volumes…"))
            }
        }
        .cardStyle()
        .accessibilityIdentifier("storage-volumes")
    }

    @ViewBuilder
    private var selectionMenu: some View {
        if let volumes, !volumes.isEmpty, let visibility {
            Menu {
                ForEach(volumes) { volume in
                    Toggle("\(volume.name) (\(volume.mountPath))", isOn: visibility(volume))
                        .accessibilityLabel(L("Show %@ at %@ in the panel", volume.name, volume.mountPath))
                        .accessibilityIdentifier("show-storage-volume:\(volume.id)")
                }
            } label: {
                Text(L("Choose…"))
                    .symairaText(.caption)
                    .foregroundStyle(SymairaTokens.selected)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel(L("Choose storage volumes"))
            .accessibilityIdentifier("storage-volume-selection")
            .help(L("Choose which storage volumes appear in both panels. Selection is saved automatically."))
        }
    }

    private func volumeRow(_ volume: StorageVolumeReport) -> some View {
        VStack(alignment: .leading, spacing: SymairaSpacing.xSmall) {
            HStack(spacing: SymairaSpacing.small) {
                SymairaIconView(volume.isInternal == true ? .storage : .device, size: 16)
                    .foregroundStyle(SymairaTokens.selected)
                    .accessibilityHidden(true)
                Text(volume.name)
                    .symairaText(.body, respectsForeground: false)
                    .foregroundStyle(SymairaTokens.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(volume.name)
                Spacer(minLength: SymairaSpacing.xSmall)
            }
            statusText(volume.kind + (volume.isReadOnly == true ? " · " + L("Read-only") : ""))
            Text(volume.mountPath)
                .symairaText(.monoSmall)
                .foregroundStyle(SymairaTokens.ink2)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(volume.mountPath)
            if let fraction = volume.usedFraction {
                ProgressView(value: fraction)
                    .progressViewStyle(CockpitProgressStyle())
                    .accessibilityLabel(L("Storage used on %@", volume.name))
                    .accessibilityValue(String(format: "%.0f%%", fraction * 100))
                if fraction >= 0.9 {
                    Label(L("Storage almost full"), symairaIcon: .warning, iconSize: 14)
                        .symairaText(.caption, respectsForeground: false)
                        .foregroundStyle(SymairaTokens.warning)
                }
            }
            Text(volume.capacitySummary)
                .symairaText(.caption, respectsForeground: false)
                .foregroundStyle(SymairaTokens.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("storage-volume:\(volume.id)")
    }

    private func statusText(_ text: String) -> some View {
        Text(text)
            .symairaText(.caption, respectsForeground: false)
            .foregroundStyle(SymairaTokens.ink2)
            .fixedSize(horizontal: false, vertical: true)
    }
}
