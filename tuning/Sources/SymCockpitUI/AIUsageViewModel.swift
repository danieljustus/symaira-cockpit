import Foundation
import Observation
import Combine
import SymCockpitCore

struct AIUsageRow: Identifiable, Equatable {
    let providerID: String
    /// Brain's non-secret login label when rows are per account (#453).
    let accountLabel: String?
    let displayName: String
    let snapshot: AIUsageSnapshot?
    /// Already redacted at the service boundary.
    let error: String?
    let lastSuccessAt: Date?
    let history: [MetricSample]
    var recordedHistory: AIUsageRecordedHistory?
    /// Local logins symbrain found when it has several to tell apart (#453).
    var accounts: [AIUsageAccount] = []
    /// Occurrence among duplicate reports with the same Brain identity. This is
    /// only a local SwiftUI identity, not a stable variant id from Brain (#1600).
    let duplicateIndex: Int
    /// Provider plus account label: the stable Brain-derived row key used for
    /// layout, pins, metrics, cache and history.
    var rowID: String { AIUsageRowKey.id(providerID: providerID, accountLabel: accountLabel) }
    /// Disambiguated presentation identity so duplicate reports stay visible
    /// in a ForEach instead of being dropped silently.
    /// NUL cannot occur in a Brain login label, so a suffix never collides
    /// with a real row key such as `claude@a#1`.
    var id: String { duplicateIndex == 0 ? rowID : "\(rowID)\u{0}\(duplicateIndex)" }
    /// Distinguishable label for pins and notifications.
    var pinName: String { accountLabel.map { "\(displayName) \($0)" } ?? displayName }
    var isUnavailable: Bool { snapshot == nil }
    var isStale: Bool { snapshot != nil && error != nil }

    init(providerID: String, accountLabel: String?, displayName: String, snapshot: AIUsageSnapshot?,
         error: String?, lastSuccessAt: Date?, history: [MetricSample],
         recordedHistory: AIUsageRecordedHistory? = nil, accounts: [AIUsageAccount] = [],
         duplicateIndex: Int = 0) {
        self.providerID = providerID
        self.accountLabel = accountLabel
        self.displayName = displayName
        self.snapshot = snapshot
        self.error = error
        self.lastSuccessAt = lastSuccessAt
        self.history = history
        self.recordedHistory = recordedHistory
        self.accounts = accounts
        self.duplicateIndex = duplicateIndex
    }
}

struct AIUsagePin: Equatable {
    let label: String
    let value: String
    let fraction: Double?
    let stale: Bool
    var text: String { "\(label) \(value)\(stale ? L(" (stale)") : "")" }
}

@MainActor
@Observable
final class AIUsageViewModel {
    private(set) var rows: [AIUsageRow] = []
    private(set) var statusItemText = ""
    private(set) var statusPins: [AIUsagePin] = []
    /// Privacy Mode is on and the screen is being captured: no usage values are shown (#451).
    private(set) var isConcealing = false
    /// Injected so tests can fake a capture; the live probe asks the window server.
    var isScreenCaptured: @MainActor () -> Bool = { ScreenCaptureProbe.isScreenCaptured() }
    private var captureTask: Task<Void, Never>?
    /// Urgent limits that did not fit the priority strip (#450).
    private(set) var statusOverflow = 0
    private var quotaAlerts = AIUsageQuotaAlerts()
    private var askedNotificationPermission = false
    /// Injected so tests see the alerts; the live one posts a macOS notification.
    var postAlert: @MainActor (_ title: String, _ body: String) -> Void = { AIUsageNotifier.post(title: $0, body: $1) }
    var requestNotificationPermission: @MainActor () -> Void = { AIUsageNotifier.requestPermission() }
    /// Failure backoff and provider-requested waits per provider (#452).
    private var backoff = AIUsageBackoff()
    /// Injected for tests; offline, nothing is fetched and the last usage stays.
    var isOnline: @MainActor () -> Bool = { NetworkStatus.shared.isOnline }
    var now: @MainActor () -> Date = { Date() }
    let providers: [any AIUsageProvider]
    let preferences: AIUsagePreferences
    let localAPI = AIUsageAPIHost()
    var onStatusItemTextChanged: (() -> Void)?

    private let fetch: @Sendable (Set<String>, Bool) async -> [AIUsageService.ProviderResult]
    private let fetchEstimatedHistory: (@Sendable (Set<String>, Bool, Bool, Bool, Bool, Bool, Bool, Bool) async -> [AIUsageService.ProviderResult])?
    private let fetchClaudeHistory: (@Sendable (Set<String>, Bool, Bool, Bool, Bool, Bool) async -> [AIUsageService.ProviderResult])?
    private let fetchHistory: (@Sendable (Set<String>, Bool, Bool, Bool) async -> [AIUsageService.ProviderResult])?
    private let cached: @Sendable (Set<String>) -> [AIUsageService.ProviderResult]
    private let purge: @Sendable (Set<String>) -> Void
    private var preferenceObserver: AnyCancellable?
    private var historyBuffers: [String: MetricsRingBuffer] = [:]
    private var refreshTask: Task<Void, Never>?
    private(set) var isRefreshing = false
    private var queuedProviders: Set<String> = []
    private var isStopped = false
    /// With the agent every usage read waits behind the others (a slow provider
    /// can take 30 s), so the app fetches only while a surface needs it: the
    /// panel is open or the usage is part of the menu-bar text. Off by default
    /// so a model built without an agent behaves as before.
    var requiresVisibility = false
    var isVisible = false {
        didSet { if isVisible, !oldValue, requiresVisibility { Task { await refresh(providerIDs: nil, automatic: true) } } }
    }

    /// The usage comes from the agent's `ai-usage`. `providers` is only the
    /// catalog's metadata (names, configuration hints): no credential is read here.
    /// The consent-based recorded history (Grok, opencode, Claude, Codex) travels
    /// with the request (#454); not available through the agent yet: the on-disk
    /// snapshot cache.
    convenience init(
        session: AgentSession, preferences: AIUsagePreferences,
        providers: [any AIUsageProvider] = SymBrainUsageProvider.catalog()
    ) {
        self.init(providers: providers, preferences: preferences,
            fetchEstimatedHistory: { selected, _, grok, opencode, claude, claudeOnly, codex, codexOnly in
                let history = Set([grok ? "grok" : nil, opencode ? "opencode" : nil,
                                   claude ? "claude" : nil, codex ? "codex" : nil].compactMap { $0 })
                let historyOnly = Set([claude && claudeOnly ? "claude" : nil, codex && codexOnly ? "codex" : nil].compactMap { $0 })
                return await Self.usage(from: session, selected: selected, history: history, historyOnly: historyOnly)
            },
            fetch: { selected, _ in await Self.usage(from: session, selected: selected) })
    }

    /// Asks the agent for the selected providers only (`providers`), so symbrain never
    /// discovers or queries a provider the user did not enable (#394). Nothing selected:
    /// no request at all. Rows outside the selection are still dropped as a second guard.
    /// `history` / `historyOnly` carry the user's recorded-history consent; only
    /// selected providers are sent, and only consented rows keep a history.
    nonisolated static func usage(from session: AgentSession, selected: Set<String>,
                                  history: Set<String> = [], historyOnly: Set<String> = []) async -> [AIUsageService.ProviderResult] {
        guard !selected.isEmpty else { return [] }
        let ids = { (set: Set<String>) in AgentJSON.array(set.intersection(selected).sorted().map { .string($0) }) }
        var params: [String: AgentJSON] = ["providers": ids(selected)]
        // The app shows every local login of an enabled provider as its own row (#453).
        params["accounts"] = .string("all")
        let consented = history.intersection(selected)
        if !consented.isEmpty {
            params["history"] = ids(consented)
            let only = historyOnly.intersection(consented)
            if !only.isEmpty { params["history_only"] = ids(only) }
        }
        switch await session.perform("ai-usage", params: params) {
        case .done(let json):
            guard let all = try? AgentDecoding.decode([AIUsageService.ProviderResult].self, from: json) else {
                return selected.sorted().map { .init(providerID: $0, snapshot: nil, error: L("AI usage could not be read from the Cockpit agent.")) }
            }
            return all.filter { selected.contains($0.providerID) }.map { result in
                guard result.history != nil, !consented.contains(result.providerID) else { return result }
                return .init(providerID: result.providerID, snapshot: result.snapshot, error: result.error,
                             accounts: result.accounts, accountLabel: result.accountLabel,
                             errorCode: result.errorCode, errorArgs: result.errorArgs)
            }
        case .failed(let message, _):
            return selected.sorted().map { .init(providerID: $0, snapshot: nil, error: SecretRedactor.redact(message)) }
        case .needsConfirmation:
            return selected.sorted().map { .init(providerID: $0, snapshot: nil, error: L("AI usage needs a confirmation.")) }
        }
    }

    init(providers: [any AIUsageProvider], preferences: AIUsagePreferences,
         cached: @escaping @Sendable (Set<String>) -> [AIUsageService.ProviderResult] = { _ in [] },
         purge: @escaping @Sendable (Set<String>) -> Void = { _ in },
         fetchEstimatedHistory: (@Sendable (Set<String>, Bool, Bool, Bool, Bool, Bool, Bool, Bool) async -> [AIUsageService.ProviderResult])? = nil,
         fetchClaudeHistory: (@Sendable (Set<String>, Bool, Bool, Bool, Bool, Bool) async -> [AIUsageService.ProviderResult])? = nil,
         fetchHistory: (@Sendable (Set<String>, Bool, Bool, Bool) async -> [AIUsageService.ProviderResult])? = nil,
         fetch: @escaping @Sendable (Set<String>, Bool) async -> [AIUsageService.ProviderResult]) {
        self.providers = providers
        self.preferences = preferences
        self.cached = cached
        self.purge = purge
        self.fetch = fetch
        self.fetchHistory = fetchHistory
        self.fetchClaudeHistory = fetchClaudeHistory
        self.fetchEstimatedHistory = fetchEstimatedHistory
        preferences.onProvidersDisabled = { [weak self] ids in self?.purge(ids) }
        preferences.onUsageSelectionChanged = { [weak self] changed in
            guard let self else { return }
            self.rows.removeAll { !self.preferences.isEnabled($0.providerID) }
            for index in self.rows.indices where !self.preferences.consentedHistoryProviders.contains(self.rows[index].providerID) {
                self.rows[index].recordedHistory = nil
            }
            self.updateStatusItem()
            // Only the providers this change touched are fetched again (#449).
            let stale = changed.intersection(self.preferences.enabledProviders)
            if !stale.isEmpty { self.refreshNow(providerIDs: stale) }
        }
        preferenceObserver = preferences.objectWillChange.sink { [weak self] _ in
            // Published emits before mutation. Read the new preferences on the next main-actor turn.
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.updateCaptureWatch()
                if self.preferences.quotaAlertsEnabled, !self.askedNotificationPermission {
                    self.askedNotificationPermission = true
                    self.requestNotificationPermission()
                }
                self.updateStatusItem()
            }
        }
    }

    var orderedRows: [AIUsageRow] {
        let order = preferences.effectiveDisplayOrder(for: providers)
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        let indexed = rows.enumerated()
        return indexed.sorted { left, right in
            let l = rank[left.element.providerID] ?? Int.max
            let r = rank[right.element.providerID] ?? Int.max
            return l == r ? left.offset < right.offset : l < r
        }.map(\.element)
    }

    var visibleRows: [AIUsageRow] {
        orderedRows.filter { row in
            preferences.isEnabled(row.providerID)
                && preferences.isVisible(rowID: row.rowID, providerID: row.providerID,
                    isConfigured: providers.first { $0.id == row.providerID }?.isConfigured ?? false)
        }
    }

    var localRecordedSpend: AIUsageLocalRecordedSpend {
        let histories = Dictionary(rows.compactMap { row -> (String, AIUsageRecordedHistory)? in
            guard let history = row.recordedHistory else { return nil }
            return (row.providerID, history)
        }, uniquingKeysWith: { first, _ in first })
        return AIUsageLocalRecordedSpend(providerIDs: preferences.consentedHistoryProviders,
            histories: histories, period: preferences.localSpendPeriod, mode: preferences.localSpendMode)
    }

    func metrics(for row: AIUsageRow) -> [AIUsageMetric] {
        let metrics = row.snapshot.map { AIUsageMetric.metrics(snapshot: $0, rowID: row.rowID) } ?? []
        let order = AIUsageLayout.ordered(preferences.layout.metricOrder[row.rowID] ?? [], available: metrics.map(\.id))
        let ordered = order.compactMap { id in metrics.first { $0.id == id } }
        return ordered.filter { !preferences.layout.onDemand.contains($0.id) }
            + ordered.filter { preferences.layout.onDemand.contains($0.id) }
    }

    func moveProvider(_ id: String, before target: String) {
        let order = preferences.effectiveDisplayOrder(for: providers)
        preferences.displayOrder = AIUsageLayout.moving(id, before: target, in: order)
    }

    func moveMetric(_ id: String, before target: String, row: AIUsageRow) {
        let order = metrics(for: row).map(\.id)
        preferences.layout.metricOrder[row.rowID] = AIUsageLayout.moving(id, before: target, in: order)
        if preferences.layout.onDemand.contains(target) { preferences.layout.onDemand.insert(id) } else {
            preferences.layout.onDemand.remove(id)
        }
    }

    func start() {
        guard refreshTask == nil else { return }
        isStopped = false
        updateCaptureWatch()
        apply(cached(preferences.enabledProviders).map {
            .init(providerID: $0.providerID, snapshot: $0.snapshot, error: $0.error ?? L("Cached usage; awaiting refresh"),
                  accounts: $0.accounts, accountLabel: $0.accountLabel)
        }, recordSamples: false)
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if !self.requiresVisibility || self.isVisible || self.preferences.menuBarEnabled {
                    await self.refresh(providerIDs: nil, automatic: true)
                }
                let interval = max(1, self.preferences.refreshInterval)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    /// Watches for a screen capture only while Privacy Mode is on and the model runs.
    /// A short poll; one window-server call per tick.
    func updateCaptureWatch() {
        guard preferences.concealWhileCaptured, !isStopped else {
            captureTask?.cancel()
            captureTask = nil
            checkCapture()
            return
        }
        checkCapture()
        guard captureTask == nil else { return }
        captureTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                self?.checkCapture()
            }
        }
    }

    func checkCapture() {
        let concealing = preferences.concealWhileCaptured && !isStopped && isScreenCaptured()
        guard concealing != isConcealing else { return }
        isConcealing = concealing
        updateStatusItem()
    }

    func stop() {
        isStopped = true
        captureTask?.cancel()
        captureTask = nil
        queuedProviders.removeAll()
        refreshTask?.cancel()
        refreshTask = nil
        localAPI.stop()
    }

    func refreshNow(providerID: String? = nil) { Task { await refresh(providerID: providerID) } }

    func refreshNow(providerIDs: Set<String>) { Task { await refresh(providerIDs: providerIDs) } }

    /// Maps a provider ID or an account row key (`provider@account`) to the
    /// provider ID Brain can be queried for (#453).
    private func providerID(for key: String) -> String {
        if preferences.enabledProviders.contains(key) { return key }
        if let row = rows.first(where: { $0.rowID == key || $0.id == key }) { return row.providerID }
        return AIUsageRowKey.providerID(of: key)
    }

    /// Runs the providers queued while another refresh ran, in one request.
    private func startQueuedRefresh() {
        guard !isStopped, !queuedProviders.isEmpty else {
            queuedProviders.removeAll()
            return
        }
        let next = queuedProviders
        queuedProviders.removeAll()
        refreshNow(providerIDs: next)
    }

    func refresh(providerID: String? = nil, force: Bool = true) async {
        await refresh(providerIDs: providerID.map { [$0] }, force: force)
    }

    /// `nil`: every enabled provider. A set: only those of them that are enabled.
    /// `automatic` (the timer, opening the panel) also skips providers in failure
    /// backoff; a provider-requested wait is skipped by every refresh.
    func refresh(providerIDs: Set<String>?, force: Bool = true, automatic: Bool = false) async {
        guard !isStopped else { return }
        let enabled = preferences.enabledProviders
        let revision = preferences.enabledRevision
        let requested = providerIDs.map { Set($0.map { self.providerID(for: $0) }) }
        guard !enabled.isEmpty else {
            rows = []
            updateStatusItem()
            return
        }
        guard !isRefreshing else {
            // A per-provider request (for example "Refresh X") must not vanish
            // while another refresh runs: queue it for when that one finishes.
            // Whole-set requests stay coalesced into the running one.
            if let requested { queuedProviders.formUnion(requested.intersection(enabled)) }
            return
        }
        isRefreshing = true
        defer {
            isRefreshing = false
            startQueuedRefresh()
        }
        let start = now()
        let selected = (requested.map { enabled.intersection($0) } ?? enabled)
            .filter { !backoff.isWaiting($0, now: start, manual: !automatic) }
        guard !selected.isEmpty, isOnline() else { return }
        let results: [AIUsageService.ProviderResult]
        if let fetchEstimatedHistory {
            let consent = preferences.consentedHistoryProviders.intersection(selected)
            results = await fetchEstimatedHistory(selected, force, consent.contains("grok"), consent.contains("opencode"),
                consent.contains("claude"), consent.contains("claude") && preferences.claudeHistoryOnly,
                consent.contains("codex"), consent.contains("codex") && preferences.codexHistoryOnly)
        } else if let fetchClaudeHistory {
            let consent = preferences.consentedHistoryProviders.intersection(selected)
            results = await fetchClaudeHistory(selected, force, consent.contains("grok"), consent.contains("opencode"),
                                              consent.contains("claude"), consent.contains("claude") && preferences.claudeHistoryOnly)
        } else if let fetchHistory {
            results = await fetchHistory(selected, force, preferences.consentedHistoryProviders.contains("grok") && selected.contains("grok"),
                                         preferences.consentedHistoryProviders.contains("opencode") && selected.contains("opencode"))
        } else {
            results = await fetch(selected, force)
        }
        guard !isStopped, !Task.isCancelled else { return }
        // A failure while the Mac went offline is the network, not the provider: keep
        // the last usage and count nothing.
        guard isOnline() else { return }
        for id in selected {
            let providerResults = results.filter { $0.providerID == id }
            let error: String? = providerResults.first.map { $0.error } ?? "no result"
            backoff.record(provider: id, error: error,
                           now: start, interval: preferences.refreshInterval)
        }
        guard revision == preferences.enabledRevision else {
            // The selection changed mid-flight: drop these results and fetch again only
            // the providers they were for that are still enabled; the change itself
            // already queued the providers it touched.
            rows.removeAll { !preferences.enabledProviders.contains($0.providerID) }
            updateStatusItem()
            queuedProviders.formUnion(selected.intersection(preferences.enabledProviders))
            return
        }
        let untouched = rows.filter { !selected.contains($0.providerID) && enabled.contains($0.providerID) }.map {
            AIUsageService.ProviderResult(providerID: $0.providerID, snapshot: $0.snapshot, error: $0.error, history: $0.recordedHistory,
                                          accounts: $0.accounts, accountLabel: $0.accountLabel)
        }
        apply(untouched + results.filter { selected.contains($0.providerID) })
    }

    func apply(_ results: [AIUsageService.ProviderResult], recordSamples: Bool = true) {
        let previous = Dictionary(rows.map { ($0.rowID, $0) }, uniquingKeysWith: { first, _ in first })
        var occurrences: [String: Int] = [:]
        var recorded: Set<String> = []
        rows = results.map { result in
            let id = result.rowID
            let occurrence = occurrences[id, default: 0]
            occurrences[id] = occurrence + 1
            let snapshot = result.snapshot
            if recordSamples, let snapshot, result.error == nil,
               previous[id]?.snapshot?.fetchedAt != snapshot.fetchedAt, recorded.insert(id).inserted {
                recordHistory(id: id, snapshot: snapshot)
            }
            let displayName = providers.first { $0.id == result.providerID }?.displayName ?? result.providerID
            return AIUsageRow(providerID: result.providerID,
                accountLabel: result.accountLabel.flatMap { $0.isEmpty ? nil : $0 },
                displayName: displayName,
                snapshot: snapshot,
                error: AIUsageFormatting.unavailableReason(providerID: result.providerID, error: result.error,
                    entryPaths: preferences.entryPaths, code: result.errorCode, args: result.errorArgs),
                lastSuccessAt: snapshot?.fetchedAt ?? previous[id]?.lastSuccessAt,
                history: historyBuffers[id]?.samples ?? [],
                recordedHistory: preferences.consentedHistoryProviders.contains(result.providerID) ? result.history : nil,
                accounts: result.accounts ?? [],
                duplicateIndex: occurrence)
        }
        preferences.migrateLegacyLayout(rows: rows.map { ($0.rowID, $0.providerID) })
        if recordSamples { evaluateQuotaAlerts() }
        updateStatusItem()
    }

    /// The bounded, visible limits of the enabled providers, in display order.
    private func priorityCandidates() -> [(item: AIUsagePriorityItem, row: AIUsageRow, metric: AIUsageMetric)] {
        visibleRows.flatMap { row in
            let pins = Set(preferences.layout.pins[row.rowID] ?? [])
            return metrics(for: row).filter { !$0.isBalance && !preferences.layout.hidden.contains($0.id) }
                .compactMap { metric in
                    metric.fraction(remaining: false).map { used in
                        (AIUsagePriorityItem(providerID: row.rowID, metricID: metric.id, usedFraction: used,
                                             resetsAt: metric.meter.resetsAt, pinned: pins.contains(metric.id)), row, metric)
                    }
                }
        }
    }

    /// Fresh results only: the tracker always learns the new state, alerts are posted
    /// only with the setting on. Under Privacy Mode an alert names no values.
    private func evaluateQuotaAlerts() {
        let candidates = priorityCandidates()
        let alerts = quotaAlerts.evaluate(candidates.map(\.item), thresholds: preferences.thresholds)
        guard preferences.quotaAlertsEnabled else { return }
        for alert in alerts {
            guard let match = candidates.first(where: { $0.item.metricID == alert.item.metricID }) else { continue }
            let title = switch alert.severity {
            case .usedUp: L("AI limit used up")
            case .critical: L("AI limit nearly used up")
            default: L("AI limit running low")
            }
            let value = match.metric.displayValue(remaining: preferences.layout.remaining)
            postAlert(title, isConcealing
                ? match.row.pinName
                : "\(match.row.pinName) \(match.metric.meter.label): \(value)")
        }
    }

    private func pin(_ row: AIUsageRow, _ metric: AIUsageMetric) -> AIUsagePin? {
        guard let value = metric.value(remaining: preferences.layout.remaining) else { return nil }
        return AIUsagePin(label: "\(row.pinName) \(metric.meter.label)", value: value,
                          fraction: metric.fraction(remaining: preferences.layout.remaining), stale: row.isStale)
    }

    private func recordHistory(id: String, snapshot: AIUsageSnapshot) {
        let buffer = historyBuffers[id] ?? MetricsRingBuffer(capacity: 120)
        historyBuffers[id] = buffer
        guard let meter = snapshot.meters.first,
              let fraction = AIUsageFormatting.progressFraction(for: meter) else {
            buffer.recordGap(reason: "no meter", timestamp: snapshot.fetchedAt)
            return
        }
        buffer.recordValue(fraction * 100, timestamp: snapshot.fetchedAt)
    }

    func updateStatusItem() {
        let apiRows = providers.filter { preferences.isEnabled($0.id) }.flatMap { provider -> [AIUsageService.ProviderResult] in
            let providerRows = rows.filter { $0.providerID == provider.id }
            if providerRows.isEmpty {
                return [AIUsageService.ProviderResult(providerID: provider.id, snapshot: nil, error: nil)]
            }
            return providerRows.map {
                AIUsageService.ProviderResult(providerID: provider.id, snapshot: $0.snapshot, error: $0.error,
                                              accounts: $0.accounts, accountLabel: $0.accountLabel)
            }
        }
        localAPI.update(enabled: preferences.localAPIEnabled && !isStopped, rows: apiRows)
        statusPins = preferences.menuBarEnabled ? visibleRows.flatMap { row -> [AIUsagePin] in
            let metrics = metrics(for: row).filter { !preferences.layout.hidden.contains($0.id) }
            let selected = Set((preferences.layout.pins[row.rowID] ?? []).prefix(2))
            return metrics.filter { selected.contains($0.id) }.compactMap { metric in
                guard let value = metric.value(remaining: preferences.layout.remaining) else { return nil }
                let fraction = metric.fraction(remaining: preferences.layout.remaining)
                guard !preferences.layout.bars || fraction != nil else { return nil }
                return AIUsagePin(label: "\(row.pinName) \(metric.meter.label)", value: value,
                    fraction: fraction, stale: row.isStale)
            }
        } : []
        // Legacy opt-in: with no explicit pins for a visible row, pin the first readable metric only.
        let hasExplicitPins = visibleRows.contains { !(preferences.layout.pins[$0.rowID] ?? []).isEmpty }
        if statusPins.isEmpty, preferences.menuBarEnabled, preferences.displayPinnedProvider,
           !hasExplicitPins,
           let row = visibleRows.first,
           let metric = metrics(for: row).first(where: { !preferences.layout.hidden.contains($0.id) }),
           let value = metric.value(remaining: preferences.layout.remaining),
           !preferences.layout.bars || metric.fraction(remaining: preferences.layout.remaining) != nil {
            statusPins = [AIUsagePin(label: "\(row.pinName) \(metric.meter.label)", value: value,
                fraction: metric.fraction(remaining: preferences.layout.remaining), stale: row.isStale)]
        }
        if preferences.layout.bars { statusPins = Array(statusPins.prefix(4)) }
        statusOverflow = 0
        if preferences.menuBarEnabled, preferences.priorityMenuBar {
            let candidates = priorityCandidates()
            let strip = AIUsagePriority.strip(candidates.map(\.item), thresholds: preferences.thresholds,
                                              now: Date(), count: preferences.priorityCount)
            statusPins = strip.shown.compactMap { item in
                candidates.first { $0.item.metricID == item.metricID }.flatMap { pin($0.row, $0.metric) }
            }
            statusOverflow = strip.overflow
        }
        if isConcealing {
            statusPins = []
            statusOverflow = 0
        }
        statusItemText = (statusPins.map(\.text) + (statusOverflow > 0 ? ["+\(statusOverflow)"] : []))
            .joined(separator: " · ")
        onStatusItemTextChanged?()
    }
}
