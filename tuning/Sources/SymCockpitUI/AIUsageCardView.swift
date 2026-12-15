import AppKit
import SwiftUI
import SymCockpitCore
import SymairaTheme

/// Shared by the window and popover; customization edits the same persisted preferences.
@MainActor
struct AIUsageCardView: View {
    let model: AIUsageViewModel
    @ObservedObject private var preferences: AIUsagePreferences
    @State private var customizing = false
    @State private var selectedProvider: String?
    @State private var pinNotice = false
    @State private var confirmingReset = false
    @State private var resetProvider: String?
    @State private var shareNotice: String?
    @Environment(\.colorScheme) private var colorScheme

    init(model: AIUsageViewModel) {
        self.model = model
        self.preferences = model.preferences
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(L("AI Usage"), symairaIcon: .ai, iconSize: 16).font(SymairaTypography.subheading)
                Spacer()
                Button(customizing ? L("Done") : L("Customize…")) { customizing.toggle() }
                Button {
            model.refreshNow()
        } label: {
            Label {
                Text(L("Refresh enabled AI providers"))
            } icon: {
                Image(symairaIcon: .refresh, size: 16)
            }
            .labelStyle(.iconOnly)
        }
        .symairaButtonStyle(.toolbar)
        .buttonBorderShape(.circle)
        .accessibilityLabel(L("Refresh enabled AI providers"))
        .help(L("Refresh enabled AI providers"))
                    .keyboardShortcut("r", modifiers: .command)
                Menu {
                    Button(L("Undo customization")) { preferences.undoManager.undo() }
                        .disabled(!preferences.undoManager.canUndo)
                        .keyboardShortcut("z", modifiers: .command)
                    Button(L("Reset all customization…")) {
                        resetProvider = nil
                        confirmingReset = true
                    }
                } label: { Image(symairaIcon: .more, size: 16) }
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(L("AI usage actions"))
            }
            if customizing {
                customization
            } else {
                if model.isConcealing {
                    Text(L("Usage hidden while the screen is shared or recorded."))
                        .font(SymairaTypography.caption).foregroundStyle(.secondary)
                }
                Group {
                    AIUsageLocalRecordedSpendView(model: model, preferences: preferences)
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(model.visibleRows) { row in providerCard(row, now: context.date) }
                        }
                    }
                }
                .redacted(reason: model.isConcealing ? .placeholder : [])
                if model.visibleRows.isEmpty {
                    Text(L("Choose providers in Customize to show usage.")).foregroundStyle(.secondary)
                }
            }
            if pinNotice { Text(L("Up to 2 stars per provider. Unstar a metric first.")).font(SymairaTypography.caption) }
            if let shareNotice { Text(shareNotice).font(SymairaTypography.caption) }
        }
        .confirmationDialog(L("Reset AI usage customization?"), isPresented: $confirmingReset) {
            Button(L("Reset"), role: .destructive) { preferences.resetCustomization(providerID: resetProvider) }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Resets layout and stars. Enabled providers, credentials and cached usage are kept. This cannot be undone."))
        }
    }

    private func customize(_ id: String) {
        selectedProvider = id
        customizing = true
    }

    private func star(_ metric: AIUsageMetric, row: AIUsageRow) {
        pinNotice = !preferences.layout.togglePin(metric.id, provider: row.rowID)
    }

    private func share(_ row: AIUsageRow) {
        let metrics = visibleMetrics(row, onDemand: false)
            + (preferences.layout.expanded.contains(row.rowID) ? visibleMetrics(row, onDemand: true) : [])
        let card = AIUsageShareCard(row: row, metrics: metrics, layout: preferences.layout, now: Date(),
                                    concealed: model.isConcealing)
        guard let png = card.png(appearance: colorScheme) else {
            shareNotice = L("Could not render usage image.")
            return
        }
        NSPasteboard.general.clearContents()
        shareNotice = NSPasteboard.general.setData(png, forType: .png)
            ? L("Usage image copied. It contains the visible usage values.")
            : L("Could not copy usage image.")
    }

    private func providerCard(_ row: AIUsageRow, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(row.displayName).font(SymairaTypography.subheading)
                if let label = row.accountLabel {
                    Text(label).font(SymairaTypography.caption).foregroundStyle(.secondary)
                }
                if let source = row.snapshot?.source { Text(L("via %@", source)).font(SymairaTypography.caption).foregroundStyle(.secondary) }
                Spacer()
                if row.error != nil {
                    Text(row.isStale ? L("Stale cached usage") : (row.recordedHistory != nil ? L("Quota source unavailable") : L("Source unavailable")))
                        .font(SymairaTypography.caption).foregroundStyle(SymairaTokens.warning)
                }
            }
            .contentShape(Rectangle())
            .draggable("provider:\(row.rowID)")
            .dropDestination(for: String.self) { items, _ in return dropProvider(items, target: row.rowID) }
            .contextMenu {
                if let label = row.accountLabel {
                    Button(L("Hide login %@", label)) { preferences.setVisibility(row.rowID, visible: false) }
                } else {
                    Button(L("Hide provider")) { preferences.setVisibility(row.rowID, visible: false) }
                }
                Button(L("Share screenshot")) { share(row) }
                Button(L("Refresh %@", row.pinName)) { model.refreshNow(providerID: row.rowID) }
                Button(L("Customize…")) { customize(row.rowID) }
                Button(L("Reset provider customization…")) {
                    resetProvider = row.rowID
                    confirmingReset = true
                }
                providerMoves(row.rowID)
            }
            ForEach(AIUsageFormatting.detailLines(snapshot: row.snapshot, accounts: row.accounts, now: now), id: \.self) { line in
                Text(line).font(SymairaTypography.caption).foregroundStyle(.secondary)
            }
            if let error = row.error {
                Text(error).font(SymairaTypography.caption).foregroundStyle(.secondary)
                if let date = row.lastSuccessAt {
                    Text(L("Last success: %@", date.formatted(date: .abbreviated, time: .shortened)))
                        .font(SymairaTypography.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(visibleMetrics(row, onDemand: false)) { metric in
                metricRow(metric, row: row, now: now)
            }
            if preferences.layout.expanded.contains(row.rowID) {
                if !visibleMetrics(row, onDemand: true).isEmpty { Divider() }
                ForEach(visibleMetrics(row, onDemand: true)) { metric in
                    metricRow(metric, row: row, now: now)
                }
                HStack {
                    ForEach(AIUsageProviderLink.links(for: row.rowID)) { link in
                        Link(link.title, destination: link.url).font(SymairaTypography.caption)
                    }
                }
            }
            if !visibleMetrics(row, onDemand: true).isEmpty || !AIUsageProviderLink.links(for: row.rowID).isEmpty {
                Button(preferences.layout.expanded.contains(row.rowID) ? L("Show less") : L("Show on-demand metrics")) {
                    toggle(row.rowID, in: &preferences.layout.expanded)
                }.font(SymairaTypography.caption)
            }
            if let snapshot = row.snapshot {
                if let empty = AIUsageFormatting.emptySnapshotText(for: snapshot) { Text(empty).font(SymairaTypography.caption) }
            }
            if preferences.consentedHistoryProviders.contains(row.providerID) {
                if model.isRefreshing {
                    Text(L("Refreshing local recorded history…")).symairaText(.caption)
                }
                if let history = row.recordedHistory {
                    AIUsageRecordedHistoryView(history: history, providerName: row.displayName)
                } else {
                    Text(L("Local recorded history not returned. Refresh to retry; your Brain version may not support it."))
                        .symairaText(.caption)
                }
            }
            if !row.history.isEmpty {
                SparklineView(samples: row.history, lineColor: SymairaTokens.selected, showAnnotations: false)
                    .frame(height: 22)
            }
        }
        .padding(10)
        .background(SymairaTokens.surface, in: RoundedRectangle(cornerRadius: 8))
    }

    private func visibleMetrics(_ row: AIUsageRow, onDemand: Bool) -> [AIUsageMetric] {
        model.metrics(for: row).filter {
            !preferences.layout.hidden.contains($0.id) && preferences.layout.onDemand.contains($0.id) == onDemand
        }
    }

    private func metricRow(_ metric: AIUsageMetric, row: AIUsageRow, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(metric.meter.label)
                if preferences.layout.pins[row.rowID]?.contains(metric.id) == true {
                    SymairaIconView(.favorite, size: 14)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(L("Pinned to menu bar"))
                        .help(L("Pinned to menu bar"))
                }
                Spacer()
                Button {
                    preferences.layout.remaining.toggle()
                } label: {
                    Text(valueText(metric))
                }.buttonStyle(.plain)
                    .help(L("Switch used / remaining for all metrics"))
            }
            if let fraction = metric.fraction(remaining: preferences.layout.remaining) {
                ProgressView(value: fraction).progressViewStyle(CockpitProgressStyle())
                    .accessibilityLabel(metric.meter.label).accessibilityValue(valueText(metric))
            }
            if let reset = metric.reset(absolute: preferences.layout.absoluteReset, now: now) {
                Button(reset) { preferences.layout.absoluteReset.toggle() }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(L("Switch countdown / exact reset time for all metrics"))
            }
        }
        .font(SymairaTypography.caption.monospacedDigit())
        .contentShape(Rectangle())
        .draggable(metric.id)
        .dropDestination(for: String.self) { items, _ in return dropMetric(items, target: metric.id, row: row) }
        .contextMenu {
            Button(preferences.layout.pins[row.rowID]?.contains(metric.id) == true ? L("Unstar") : L("Star for menu bar")) {
                star(metric, row: row)
            }
            Button(L("Hide metric")) { preferences.layout.hidden.insert(metric.id) }
            Button(preferences.layout.onDemand.contains(metric.id) ? L("Always visible") : L("Show on demand")) {
                toggle(metric.id, in: &preferences.layout.onDemand)
            }
            Button(L("Refresh %@", row.pinName)) { model.refreshNow(providerID: row.rowID) }
            Button(L("Customize…")) { customize(row.rowID) }
            metricMoves(metric.id, row: row)
        }
    }

    private func valueText(_ metric: AIUsageMetric) -> String {
        metric.displayValue(remaining: preferences.layout.remaining)
    }

    private var customization: some View {
        VStack(alignment: .leading, spacing: 10) {
            AIUsageDisplayControls(preferences: preferences)
            Text(model.localAPI.status).font(SymairaTypography.caption).foregroundStyle(.secondary)
            Toggle(L("Allow drag reordering"), isOn: $preferences.displayAllowReorder)
            ForEach(preferences.effectiveDisplayOrder(for: model.providers), id: \.self) { id in
                if let provider = model.providers.first(where: { $0.id == id }) {
                    let accountRows = model.rows.filter { $0.providerID == id && $0.accountLabel != nil }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Toggle(provider.displayName, isOn: providerBinding(id))
                            providerMoves(id)
                        }
                        .draggable("provider:\(id)")
                        .dropDestination(for: String.self) { items, _ in return dropProvider(items, target: id) }
                        HStack {
                            Toggle(L("Show"), isOn: visibilityBinding(id))
                            Spacer()
                            if accountRows.isEmpty {
                                Button(selectedProvider == id ? L("Close metrics") : L("Metrics…")) {
                                    selectedProvider = selectedProvider == id ? nil : id
                                }
                            }
                        }
                        if accountRows.isEmpty, selectedProvider == id {
                            if let row = model.rows.first(where: { $0.id == id }), !model.metrics(for: row).isEmpty {
                                metricSection(row, onDemand: false)
                                metricSection(row, onDemand: true)
                            } else {
                                Text(L("Enable the provider and refresh to discover its metrics. Saved customization is retained."))
                                    .font(SymairaTypography.caption).foregroundStyle(.secondary)
                            }
                        }
                        ForEach(accountRows) { row in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Toggle(L("Show login %@", row.accountLabel ?? ""), isOn: accountVisibilityBinding(row))
                                    Spacer()
                                    Button(L("Reset")) { preferences.setVisibility(row.rowID, visible: nil) }
                                        .disabled(preferences.displayVisibility[row.rowID] == nil)
                                        .help(L("Reset login visibility"))
                                    Button(selectedProvider == row.rowID ? L("Close metrics") : L("Metrics…")) {
                                        selectedProvider = selectedProvider == row.rowID ? nil : row.rowID
                                    }
                                }
                                if selectedProvider == row.rowID {
                                    metricSection(row, onDemand: false)
                                    metricSection(row, onDemand: true)
                                }
                            }
                            .padding(.leading, 16)
                        }
                    }
                    Divider()
                }
            }
        }
    }

    private func metricSection(_ row: AIUsageRow, onDemand: Bool) -> some View {
        let metrics = model.metrics(for: row).filter { preferences.layout.onDemand.contains($0.id) == onDemand }
        return VStack(alignment: .leading, spacing: 6) {
            Text(onDemand ? L("On Demand") : L("Always Visible")).font(SymairaTypography.callout)
            ForEach(metrics) { metric in customizationRow(metric, row: row) }
            if metrics.isEmpty { Text(L("Drag metrics here")).font(SymairaTypography.caption).foregroundStyle(.secondary) }
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        .dropDestination(for: String.self) { items, _ in
            guard preferences.displayAllowReorder, let id = items.first,
                  model.metrics(for: row).contains(where: { $0.id == id }) else { return false }
            if onDemand { preferences.layout.onDemand.insert(id) } else { preferences.layout.onDemand.remove(id) }
            preferences.layout.metricOrder[row.rowID] = model.metrics(for: row).map(\.id).filter { $0 != id } + [id]
            return true
        }
    }

    private func customizationRow(_ metric: AIUsageMetric, row: AIUsageRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(metric.meter.label)
                Spacer()
                Button(preferences.layout.pins[row.rowID]?.contains(metric.id) == true ? L("Unstar") : L("Star")) {
                    star(metric, row: row)
                }.help(L("Pin up to two metrics per provider"))
                metricMoves(metric.id, row: row)
            }
            HStack {
                Toggle(L("Enabled"), isOn: metricBinding(metric.id, hidden: true))
                Toggle(L("On demand"), isOn: metricBinding(metric.id, hidden: false))
            }
        }
        .font(SymairaTypography.caption).padding(.leading, 8)
        .draggable(metric.id)
        .dropDestination(for: String.self) { items, _ in return dropMetric(items, target: metric.id, row: row) }
    }

    private func providerMoves(_ id: String) -> some View {
        let order = preferences.effectiveDisplayOrder(for: model.providers)
        return moveButtons(id, order: order) { source, target in model.moveProvider(source, before: target) }
    }

    private func metricMoves(_ id: String, row: AIUsageRow) -> some View {
        moveButtons(id, order: model.metrics(for: row).map(\.id)) { source, target in
            model.moveMetric(source, before: target, row: row)
        }
    }

    private func moveButtons(_ id: String, order: [String], move: @escaping (String, String) -> Void) -> some View {
        let index = order.firstIndex(of: id) ?? 0
        return Group {
            Button {
            if index > 0 { move(id, order[index - 1]) }
        } label: {
            Label {
                Text(L("Move up"))
            } icon: {
                Image(symairaIcon: .collapse, size: 16)
            }
            .labelStyle(.iconOnly)
        }
        .symairaButtonStyle(.toolbar)
        .buttonBorderShape(.circle)
        .accessibilityLabel(L("Move up"))
        .help(L("Move up"))
            .disabled(index == 0)
            Button {
            if index + 1 < order.count { move(order[index + 1], id) }
        } label: {
            Label {
                Text(L("Move down"))
            } icon: {
                Image(symairaIcon: .expand, size: 16)
            }
            .labelStyle(.iconOnly)
        }
        .symairaButtonStyle(.toolbar)
        .buttonBorderShape(.circle)
        .accessibilityLabel(L("Move down"))
        .help(L("Move down"))
            .disabled(index + 1 >= order.count)
        }
    }

    private func dropProvider(_ items: [String], target: String) -> Bool {
        guard preferences.displayAllowReorder, let item = items.first,
              item.hasPrefix("provider:"), model.providers.contains(where: { "provider:\($0.id)" == item }) else { return false }
        model.moveProvider(String(item.dropFirst("provider:".count)), before: target)
        return true
    }

    private func dropMetric(_ items: [String], target: String, row: AIUsageRow) -> Bool {
        guard preferences.displayAllowReorder, let id = items.first,
              model.metrics(for: row).contains(where: { $0.id == id }) else { return false }
        model.moveMetric(id, before: target, row: row)
        return true
    }

    private func providerBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { preferences.isEnabled(id) }, set: { preferences.setEnabled(id, $0) })
    }

    private func visibilityBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { preferences.displayVisibility[id] != false }, set: { preferences.setVisibility(id, visible: $0) })
    }

    private func accountVisibilityBinding(_ row: AIUsageRow) -> Binding<Bool> {
        Binding(get: {
            preferences.displayVisibility[row.rowID] ?? preferences.displayVisibility[row.providerID] ?? true
        }, set: { preferences.setVisibility(row.rowID, visible: $0) })
    }

    private func metricBinding(_ id: String, hidden: Bool) -> Binding<Bool> {
        Binding(get: { hidden ? !preferences.layout.hidden.contains(id) : preferences.layout.onDemand.contains(id) },
                set: { enabled in
                    if hidden {
                        if enabled { preferences.layout.hidden.remove(id) } else { preferences.layout.hidden.insert(id) }
                    } else {
                        if enabled { preferences.layout.onDemand.insert(id) } else { preferences.layout.onDemand.remove(id) }
                    }
                })
    }

    private func toggle(_ id: String, in set: inout Set<String>) {
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
    }
}

/// These are the production bindings, also exercised by interaction tests.
struct AIUsageDisplayControls: View {
    @ObservedObject var preferences: AIUsagePreferences
    var body: some View {
        AIUsageHistoryConsent(preferences: preferences)
        Toggle(L("Show AI usage in menu bar"), isOn: $preferences.menuBarEnabled)
        Toggle(L("Remaining values (off: used)"), isOn: $preferences.layout.remaining)
        Toggle(L("Exact reset time (off: countdown)"), isOn: $preferences.layout.absoluteReset)
        Toggle(L("Menu-bar mini-bars (off: text)"), isOn: $preferences.layout.bars)
        Toggle(L("Local usage API (port 6737)"), isOn: $preferences.localAPIEnabled)
        Toggle(L("Hide usage while the screen is shared or recorded"), isOn: $preferences.concealWhileCaptured)
        Toggle(L("Menu bar: most urgent limits first"), isOn: $preferences.priorityMenuBar)
        Picker(L("Urgent limits in menu bar"), selection: $preferences.priorityCount) {
            ForEach([1, 2, 3, 4], id: \.self) { Text("\($0)").tag($0) }
        }
        Picker(L("Warning at"), selection: $preferences.warningPercent) {
            ForEach([50, 70, 80, 90], id: \.self) { Text(L("%d%% used", $0)).tag($0) }
        }
        Picker(L("Critical at"), selection: $preferences.criticalPercent) {
            ForEach([90, 95, 99], id: \.self) { Text(L("%d%% used", $0)).tag($0) }
        }
        Toggle(L("Notify when a limit runs low"), isOn: $preferences.quotaAlertsEnabled)
        Text(L("Off by default. Other local processes can read enabled providers' usage, never credentials. Browser-origin requests are blocked."))
            .font(SymairaTypography.caption).foregroundStyle(.secondary)
    }
}
