import Foundation
import Combine
import SymCockpitCore

/// AI-usage preferences for the menu-bar app.
///
/// UserDefaults-backed; every provider toggle defaults to **off** so no
/// network call happens until the user explicitly enables a provider.
@MainActor
final class AIUsagePreferences: ObservableObject {
    /// Providers the user enabled (default: none).
    @Published var enabledProviders: Set<String> {
        didSet {
            if oldValue != enabledProviders {
                undoManager.registerUndo(withTarget: self) { $0.enabledProviders = oldValue }
            }
            enabledRevision += 1
            defaults.set(Array(enabledProviders), forKey: Keys.enabledProviders)
            let disabled = oldValue.subtracting(enabledProviders)
            if !disabled.isEmpty { onProvidersDisabled?(disabled) }
            onUsageSelectionChanged?(enabledProviders.subtracting(oldValue))
        }
    }
    private(set) var enabledRevision = 0
    /// Called after the enabled set or a history consent changed, with the providers
    /// whose data must be fetched again: the newly enabled ones, or the one whose
    /// consent changed. Disabling needs no fetch, so it passes an empty set (#449).
    var onUsageSelectionChanged: ((Set<String>) -> Void)?
    /// Called with the providers that just left the enabled set, so their cached
    /// meters are purged and cannot be served by other surfaces afterwards.
    var onProvidersDisabled: ((Set<String>) -> Void)?
    /// Called with the account row keys that were just disabled (#453), so only
    /// their cached entries are purged and nothing is fetched for them.
    var onAccountsDisabled: ((Set<String>) -> Void)?

    /// Account rows the user disabled individually (`provider@account` keys,
    /// #453). Providers themselves stay enabled, so other logins keep working.
    @Published var disabledAccounts: Set<String> {
        didSet {
            if oldValue != disabledAccounts {
                undoManager.registerUndo(withTarget: self) { $0.disabledAccounts = oldValue }
            }
            defaults.set(Array(disabledAccounts).sorted(), forKey: Keys.disabledAccounts)
            let disabled = disabledAccounts.subtracting(oldValue)
            if !disabled.isEmpty { onAccountsDisabled?(disabled) }
            let enabled = oldValue.subtracting(disabledAccounts)
            if !enabled.isEmpty {
                let providers = Set(enabled.map { AIUsageRowKey.providerID(of: $0) })
                onUsageSelectionChanged?(providers)
            }
        }
    }

    @Published var claudeHistoryEnabled: Bool {
        didSet {
            guard oldValue != claudeHistoryEnabled else { return }
            enabledRevision += 1
            defaults.set(claudeHistoryEnabled, forKey: Keys.claudeHistoryEnabled)
            onUsageSelectionChanged?(["claude"])
        }
    }
    @Published var claudeHistoryOnly: Bool {
        didSet {
            guard oldValue != claudeHistoryOnly else { return }
            enabledRevision += 1
            defaults.set(claudeHistoryOnly, forKey: Keys.claudeHistoryOnly)
            onUsageSelectionChanged?(["claude"])
        }
    }

    @Published var codexHistoryEnabled: Bool {
        didSet {
            guard oldValue != codexHistoryEnabled else { return }
            enabledRevision += 1
            defaults.set(codexHistoryEnabled, forKey: Keys.codexHistoryEnabled)
            onUsageSelectionChanged?(["codex"])
        }
    }
    @Published var codexHistoryOnly: Bool {
        didSet {
            guard oldValue != codexHistoryOnly else { return }
            enabledRevision += 1
            defaults.set(codexHistoryOnly, forKey: Keys.codexHistoryOnly)
            onUsageSelectionChanged?(["codex"])
        }
    }

    @Published var grokHistoryEnabled: Bool {
        didSet {
            guard oldValue != grokHistoryEnabled else { return }
            enabledRevision += 1
            defaults.set(grokHistoryEnabled, forKey: Keys.grokHistoryEnabled)
            onUsageSelectionChanged?(["grok"])
        }
    }

    @Published var opencodeHistoryEnabled: Bool {
        didSet {
            guard oldValue != opencodeHistoryEnabled else { return }
            enabledRevision += 1
            defaults.set(opencodeHistoryEnabled, forKey: Keys.opencodeHistoryEnabled)
            onUsageSelectionChanged?(["opencode"])
        }
    }

    @Published var localSpendPeriod: AIUsageLocalRecordedSpend.Period {
        didSet { defaults.set(localSpendPeriod.rawValue, forKey: Keys.localSpendPeriod) }
    }
    @Published var localSpendMode: AIUsageLocalRecordedSpend.Mode {
        didSet { defaults.set(localSpendMode.rawValue, forKey: Keys.localSpendMode) }
    }

    var consentedHistoryProviders: Set<String> {
        Set([grokHistoryEnabled ? "grok" : nil, opencodeHistoryEnabled ? "opencode" : nil,
             claudeHistoryEnabled ? "claude" : nil, codexHistoryEnabled ? "codex" : nil].compactMap { $0 })
            .intersection(enabledProviders)
    }

    /// Refresh interval in seconds (default 5 minutes).
    @Published var refreshInterval: TimeInterval {
        didSet { defaults.set(refreshInterval, forKey: Keys.refreshInterval) }
    }

    /// Whether the menu bar shows a compact AI usage readout.
    @Published var menuBarEnabled: Bool {
        didSet { defaults.set(menuBarEnabled, forKey: Keys.menuBarEnabled) }
    }

    @Published var localAPIEnabled: Bool {
        didSet { defaults.set(localAPIEnabled, forKey: Keys.localAPIEnabled) }
    }

    /// Priority strip (#450): the menu bar shows the most urgent limits instead of the starred ones.
    @Published var priorityMenuBar: Bool {
        didSet { defaults.set(priorityMenuBar, forKey: Keys.priorityMenuBar) }
    }
    /// How many limits the priority strip shows before "+N".
    @Published var priorityCount: Int {
        didSet { defaults.set(priorityCount, forKey: Keys.priorityCount) }
    }
    /// Used percentages at which a limit counts as warning and critical.
    @Published var warningPercent: Int {
        didSet { defaults.set(warningPercent, forKey: Keys.warningPercent) }
    }
    @Published var criticalPercent: Int {
        didSet { defaults.set(criticalPercent, forKey: Keys.criticalPercent) }
    }
    /// Notify when an enabled provider's limit crosses warning, critical or used up.
    @Published var quotaAlertsEnabled: Bool {
        didSet { defaults.set(quotaAlertsEnabled, forKey: Keys.quotaAlertsEnabled) }
    }
    var thresholds: AIUsageThresholds {
        AIUsageThresholds(warning: Double(warningPercent) / 100, critical: Double(criticalPercent) / 100)
    }

    /// Privacy Mode (#451): hide usage values while the screen is shared or recorded.
    @Published var concealWhileCaptured: Bool {
        didSet { defaults.set(concealWhileCaptured, forKey: Keys.concealWhileCaptured) }
    }

    // MARK: - Display options (issue #361)

    /// When true, the menu bar shows the currently active provider's usage
    /// prominently (pinned) rather than a compact summary.
    @Published var displayPinnedProvider: Bool {
        didSet { defaults.set(displayPinnedProvider, forKey: Keys.displayPinnedProvider) }
    }

    /// When true, the user can drag providers to reorder them in the UI.
    @Published var displayAllowReorder: Bool {
        didSet { defaults.set(displayAllowReorder, forKey: Keys.displayAllowReorder) }
    }

    /// When true, providers with no configured credentials are hidden from
    /// the preferences list and menu bar readout.
    @Published var displayHideUnconfigured: Bool {
        didSet { defaults.set(displayHideUnconfigured, forKey: Keys.displayHideUnconfigured) }
    }

    /// Provider display order (user-reordered). Empty falls back to catalog order.
    @Published var displayOrder: [String] {
        didSet {
            if oldValue != displayOrder { undoManager.registerUndo(withTarget: self) { $0.displayOrder = oldValue } }
            defaults.set(displayOrder, forKey: Keys.displayOrder)
        }
    }

    /// Visibility overrides per provider ID (`.hidden` or `.shown`).
    @Published var displayVisibility: [String: Bool] {
        didSet {
            if oldValue != displayVisibility { undoManager.registerUndo(withTarget: self) { $0.displayVisibility = oldValue } }
            defaults.set(displayVisibility, forKey: Keys.displayVisibility)
        }
    }

    /// Custom SymVault entry path per provider ID (issue #376). Opaque paths
    /// only — never a secret. Grok/Devin/OpenCode discover local auth without an
    /// explicit entry; other key providers use `symtune/<provider>`.
    @Published private(set) var vaultEntryPaths: [String: String] {
        didSet { defaults.set(vaultEntryPaths, forKey: Keys.vaultEntryPaths) }
    }

    @Published var layout: AIUsageLayout {
        didSet {
            if oldValue != layout && !isMigratingLegacyLayout {
                undoManager.registerUndo(withTarget: self) { $0.layout = oldValue }
            }
            if let data = try? JSONEncoder().encode(layout) {
                defaults.set(data, forKey: Self.layoutKey)
            }
        }
    }
    private static let layoutKey = "com.symaira.symtune.aiUsage.layout.v1"
    private var isMigratingLegacyLayout = false
    let undoManager = UndoManager()

    /// Carries a layout saved before per-login rows onto labelled account rows
    /// once they are known (#453). Not an undoable user edit.
    func migrateLegacyLayout(rows: [(rowID: String, providerID: String)]) {
        var next = layout
        guard next.migrateLegacyLayout(accounts: rows) else { return }
        isMigratingLegacyLayout = true
        layout = next
        isMigratingLegacyLayout = false
    }

    /// Reset appearance only. Provider consent and credentials are untouched.
    /// A provider ID resets that provider and all of its account rows; an
    /// account row key (`provider@account`) resets only that row (#453).
    func resetCustomization(providerID: String? = nil) {
        if let providerID {
            let accountRow = providerID.contains("@")
            let matches: (String) -> Bool = { key in
                key == providerID || (!accountRow && AIUsageRowKey.providerID(of: key) == providerID && key != providerID)
            }
            let keys = Set(layout.pins.keys)
                .union(layout.metricOrder.keys)
                .union(layout.expanded)
                .union(displayVisibility.keys)
                .union([providerID])
                .filter(matches)
            let prefixes = keys.map { rowKey -> String in
                "\(rowKey.utf8.count):\(rowKey)"
            }
            func owned(_ metricID: String) -> Bool {
                prefixes.contains { metricID.hasPrefix($0) }
                    || keys.contains { key in metricID == "balance:\(key)" }
            }
            var next = layout
            for key in keys {
                next.pins.removeValue(forKey: key)
                next.metricOrder.removeValue(forKey: key)
                next.expanded.remove(key)
                displayVisibility.removeValue(forKey: key)
            }
            next.hidden = next.hidden.filter { !owned($0) }
            next.onDemand = next.onDemand.filter { !owned($0) }
            layout = next
        } else {
            layout = AIUsageLayout()
            displayOrder = []
            displayVisibility = [:]
        }
        undoManager.removeAllActions()
    }

    private let defaults: UserDefaults

    private enum Keys {
        static let enabledProviders = AIUsageEnabledProviders.defaultsKey
        static let refreshInterval = "com.symaira.symtune.aiUsage.refreshInterval"
        static let menuBarEnabled = "com.symaira.symtune.aiUsage.menuBarEnabled"
        static let codexHistoryEnabled = "com.symaira.symtune.aiUsage.codexHistoryEnabled"
        static let codexHistoryOnly = "com.symaira.symtune.aiUsage.codexHistoryOnly"
        static let claudeHistoryEnabled = "com.symaira.symtune.aiUsage.claudeHistoryEnabled"
        static let claudeHistoryOnly = "com.symaira.symtune.aiUsage.claudeHistoryOnly"
        static let grokHistoryEnabled = "com.symaira.symtune.aiUsage.grokHistoryEnabled"
        static let opencodeHistoryEnabled = "com.symaira.symtune.aiUsage.opencodeHistoryEnabled"
        static let localSpendPeriod = "com.symaira.symtune.aiUsage.localSpendPeriod"
        static let localSpendMode = "com.symaira.symtune.aiUsage.localSpendMode"
        static let localAPIEnabled = "com.symaira.symtune.aiUsage.localAPIEnabled"
        static let concealWhileCaptured = "com.symaira.symtune.aiUsage.concealWhileCaptured"
        static let priorityMenuBar = "com.symaira.symtune.aiUsage.priorityMenuBar"
        static let priorityCount = "com.symaira.symtune.aiUsage.priorityCount"
        static let warningPercent = "com.symaira.symtune.aiUsage.warningPercent"
        static let criticalPercent = "com.symaira.symtune.aiUsage.criticalPercent"
        static let quotaAlertsEnabled = "com.symaira.symtune.aiUsage.quotaAlertsEnabled"
        static let displayPinnedProvider = "com.symaira.symtune.aiUsage.displayPinnedProvider"
        static let displayAllowReorder = "com.symaira.symtune.aiUsage.displayAllowReorder"
        static let displayHideUnconfigured = "com.symaira.symtune.aiUsage.displayHideUnconfigured"
        static let displayOrder = "com.symaira.symtune.aiUsage.displayOrder"
        static let displayVisibility = "com.symaira.symtune.aiUsage.displayVisibility"
        static let disabledAccounts = "com.symaira.symtune.aiUsage.disabledAccounts"
        static let vaultEntryPaths = SymVaultEntryPaths.defaultsKey
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.layout = defaults.data(forKey: Self.layoutKey)
            .flatMap { try? JSONDecoder().decode(AIUsageLayout.self, from: $0) } ?? AIUsageLayout()
        self.enabledProviders = Set(defaults.stringArray(forKey: Keys.enabledProviders) ?? [])
        let stored = defaults.double(forKey: Keys.refreshInterval)
        self.refreshInterval = stored > 0 ? stored : 300
        self.menuBarEnabled = defaults.bool(forKey: Keys.menuBarEnabled)
        self.localAPIEnabled = defaults.bool(forKey: Keys.localAPIEnabled)
        self.concealWhileCaptured = defaults.bool(forKey: Keys.concealWhileCaptured)
        self.priorityMenuBar = defaults.bool(forKey: Keys.priorityMenuBar)
        self.priorityCount = (defaults.object(forKey: Keys.priorityCount) as? Int) ?? 2
        self.warningPercent = (defaults.object(forKey: Keys.warningPercent) as? Int) ?? 80
        self.criticalPercent = (defaults.object(forKey: Keys.criticalPercent) as? Int) ?? 95
        self.quotaAlertsEnabled = defaults.bool(forKey: Keys.quotaAlertsEnabled)
        self.codexHistoryEnabled = defaults.bool(forKey: Keys.codexHistoryEnabled)
        self.codexHistoryOnly = defaults.bool(forKey: Keys.codexHistoryOnly)
        self.claudeHistoryEnabled = defaults.bool(forKey: Keys.claudeHistoryEnabled)
        self.claudeHistoryOnly = defaults.bool(forKey: Keys.claudeHistoryOnly)
        self.grokHistoryEnabled = defaults.bool(forKey: Keys.grokHistoryEnabled)
        self.opencodeHistoryEnabled = defaults.bool(forKey: Keys.opencodeHistoryEnabled)
        self.localSpendPeriod = AIUsageLocalRecordedSpend.Period(rawValue: defaults.string(forKey: Keys.localSpendPeriod) ?? "") ?? .today
        self.localSpendMode = AIUsageLocalRecordedSpend.Mode(rawValue: defaults.string(forKey: Keys.localSpendMode) ?? "") ?? .cost
        self.displayPinnedProvider = defaults.bool(forKey: Keys.displayPinnedProvider)
        self.displayAllowReorder = defaults.bool(forKey: Keys.displayAllowReorder)
        self.displayHideUnconfigured = defaults.bool(forKey: Keys.displayHideUnconfigured)
        self.displayOrder = defaults.stringArray(forKey: Keys.displayOrder) ?? []
        self.displayVisibility = defaults.dictionary(forKey: Keys.displayVisibility) as? [String: Bool] ?? [:]
        self.disabledAccounts = Set(defaults.stringArray(forKey: Keys.disabledAccounts) ?? [])
        self.vaultEntryPaths = SymVaultEntryPaths.load(from: defaults).overrides
        undoManager.levelsOfUndo = 50
    }

    /// The user-facing refresh interval options (minutes).
    static let intervalOptions: [TimeInterval] = [60, 120, 300, 600, 1800, 3600]

    /// Whether a provider is enabled.
    func isEnabled(_ providerID: String) -> Bool {
        enabledProviders.contains(providerID)
    }

    /// Whether one row is enabled: its provider is enabled and, for an account
    /// row, the account itself was not disabled (#453).
    func isRowEnabled(rowID: String, providerID: String) -> Bool {
        isEnabled(providerID) && !disabledAccounts.contains(rowID)
    }

    /// Enables or disables one account row without touching its provider or
    /// sibling accounts. Disabling purges only that row's cache and fetches
    /// nothing; enabling asks for that provider again.
    func setAccountEnabled(rowID: String, _ enabled: Bool) {
        if enabled {
            disabledAccounts.remove(rowID)
        } else {
            disabledAccounts.insert(rowID)
        }
    }

    /// Toggles a provider on or off. Disabling never clears the Keychain
    /// credentials — re-enabling stays frictionless — but it purges the
    /// provider's cached usage snapshot (`onProvidersDisabled`).
    func setEnabled(_ providerID: String, _ enabled: Bool) {
        if enabled {
            enabledProviders.insert(providerID)
        } else {
            enabledProviders.remove(providerID)
        }
    }

    // MARK: - Display helpers (issue #361)

    /// Returns the effective display order, merging the user's reordering
    /// with any providers not yet placed.
    func effectiveDisplayOrder(for catalog: [any AIUsageProvider]) -> [String] {
        AIUsageLayout.ordered(displayOrder, available: catalog.map(\.id))
    }

    /// Whether the provider should be visible in lists (respecting visibility
    /// overrides and the hide-unconfigured preference).
    func isVisible(_ providerID: String, isConfigured: Bool) -> Bool {
        isVisible(rowID: providerID, providerID: providerID, isConfigured: isConfigured)
    }

    /// Row-level visibility (#453): an account row can be hidden on its own; a
    /// provider-level override still hides all of its rows.
    func isVisible(rowID: String, providerID: String, isConfigured: Bool) -> Bool {
        if let override = displayVisibility[rowID] {
            return override
        }
        if rowID != providerID, let providerOverride = displayVisibility[providerID] {
            return providerOverride
        }
        return AIUsageVisibility.isVisible(
            hideUnconfigured: displayHideUnconfigured,
            isEnabled: isRowEnabled(rowID: rowID, providerID: providerID),
            isConfigured: isConfigured
        )
    }

    // MARK: - SymVault entry paths (issue #376)

    /// The user's chosen entry paths, as the Core value the usage client uses.
    var entryPaths: SymVaultEntryPaths { SymVaultEntryPaths(vaultEntryPaths) }

    /// Points a provider at an existing SymVault entry. An empty value clears
    /// the choice (back to the default); an unusable one is rejected and
    /// leaves the current choice untouched. Returns whether it was accepted.
    @discardableResult
    func setVaultEntryPath(_ raw: String, for providerID: String) -> Bool {
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            vaultEntryPaths.removeValue(forKey: providerID)
            return true
        }
        guard let path = SymVaultEntryPaths.normalize(raw) else { return false }
        vaultEntryPaths[providerID] = path
        return true
    }

    /// Select the owned entry only after a successful explicit save.
    func saveCredential(_ value: String, for providerID: String, store: SymVaultCredentialStore) throws {
        try store.save(value, for: providerID)
        if SymVaultEntryPaths.usesLocalDiscovery(for: providerID) {
            setVaultEntryPath(SymVaultCredentialStore.defaultEntryPath(for: providerID), for: providerID)
        }
    }

    func deleteCredential(for providerID: String, store: SymVaultCredentialStore) -> Bool {
        guard store.delete(for: providerID) else { return false }
        if SymVaultEntryPaths.usesLocalDiscovery(for: providerID) {
            setVaultEntryPath("", for: providerID)
        }
        return true
    }

    /// Toggles per-provider visibility override (nil = use default).
    func setVisibility(_ providerID: String, visible: Bool?) {
        if let visible {
            displayVisibility[providerID] = visible
        } else {
            displayVisibility.removeValue(forKey: providerID)
        }
    }
}
