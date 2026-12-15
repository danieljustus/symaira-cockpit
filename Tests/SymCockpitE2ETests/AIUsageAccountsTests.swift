import XCTest
import SymCockpitCore
@testable import SymCockpitUI

/// #453: every local login of a provider is its own row with its own layout,
/// pins and cache key. Only the provider remains a request switch; hiding a
/// login is a display choice.
final class AIUsageAccountsTests: XCTestCase {
    @MainActor
    private func preferences() -> (AIUsagePreferences, UserDefaults, String) {
        let name = NSTemporaryDirectory() + "AIUsageAccountsTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return (AIUsagePreferences(defaults: defaults), defaults, name)
    }

    @MainActor
    private func snapshot(used: Decimal) -> AIUsageSnapshot {
        AIUsageSnapshot(providerID: "claude", meters: [
            AIUsageMeter(label: "Session", used: used, limit: 100, unit: .percent)
        ], source: "fixture")
    }

    @MainActor
    func testLocalLoginsAreSeparateRowsWithOwnMetricsAndPins() async {
        let (preferences, _, _) = preferences()
        preferences.enabledProviders = ["claude"]
        preferences.menuBarEnabled = true
        let model = AIUsageViewModel(
            providers: [AccountFixtureProvider(id: "claude", name: "Claude")],
            preferences: preferences, fetch: { _, _ in [] })
        model.apply([
            .init(providerID: "claude", snapshot: snapshot(used: 10), error: nil, accountLabel: "claude-a"),
            .init(providerID: "claude", snapshot: snapshot(used: 90), error: nil, accountLabel: "claude-b"),
        ])
        XCTAssertEqual(model.rows.map(\.id), ["claude@claude-a", "claude@claude-b"])
        XCTAssertEqual(model.rows.map(\.providerID), ["claude", "claude"])
        XCTAssertEqual(model.visibleRows.map(\.id), ["claude@claude-a", "claude@claude-b"])
        XCTAssertEqual(model.rows.map(\.pinName), ["Claude claude-a", "Claude claude-b"])
        let first = model.metrics(for: model.rows[0])
        let second = model.metrics(for: model.rows[1])
        XCTAssertNotEqual(first[0].id, second[0].id)
        preferences.layout.togglePin(first[0].id, provider: model.rows[0].id)
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(model.statusPins.map(\.label), ["Claude claude-a Session"])
        XCTAssertEqual(model.statusPins.first?.value, "90%")
        preferences.layout.togglePin(second[0].id, provider: model.rows[1].id)
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(model.statusPins.map(\.label), ["Claude claude-a Session", "Claude claude-b Session"])
        preferences.layout.hidden.insert(first[0].id)
        XCTAssertEqual(model.metrics(for: model.rows[0]).filter { !preferences.layout.hidden.contains($0.id) }.count, 0)
        XCTAssertEqual(model.metrics(for: model.rows[1]).filter { !preferences.layout.hidden.contains($0.id) }.count, 1)
    }

    @MainActor
    func testRetiredPerLoginSwitchIsIgnoredAndOnlyProviderEnableControlsRequests() async throws {
        let suite = NSTemporaryDirectory() + "AIUsageAccountsTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let retiredKey = "com.symaira.symtune.aiUsage.disabledAccounts"
        defaults.set(["claude@claude-a"], forKey: retiredKey)
        defaults.set(["claude"], forKey: "com.symaira.symtune.aiUsage.enabledProviders")

        let preferences = AIUsagePreferences(defaults: defaults)
        XCTAssertNil(defaults.object(forKey: retiredKey), "the retired per-login switch is dropped")
        XCTAssertTrue(preferences.isEnabled("claude"))
        let purged = AccountPurgeRecorder()
        let fetches = AccountFetchRecorder()
        let model = AIUsageViewModel(
            providers: [AccountFixtureProvider(id: "claude", name: "Claude")],
            preferences: preferences,
            purge: { purged.record($0) },
            fetch: { selected, _ in await fetches.record(selected) })

        await model.refresh()
        let firstCalls = await fetches.calls
        XCTAssertEqual(firstCalls, [["claude"]])
        XCTAssertEqual(model.rows.map(\.id), ["claude@claude-a", "claude@claude-b"])
        XCTAssertEqual(model.visibleRows.map(\.id), ["claude@claude-a", "claude@claude-b"],
                       "a stored per-login disable value no longer hides the login")

        preferences.setVisibility("claude@claude-a", visible: false)
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(model.visibleRows.map(\.id), ["claude@claude-b"])
        XCTAssertEqual(model.rows.map(\.id), ["claude@claude-a", "claude@claude-b"],
                       "hiding a login is display-only and keeps its row")
        XCTAssertTrue(purged.calls.isEmpty, "hiding a login must not purge its cache")
        let callsAfterHide = await fetches.calls
        XCTAssertEqual(callsAfterHide, [["claude"]], "hiding a login changes no request selection")

        preferences.setVisibility("claude@claude-a", visible: nil)
        XCTAssertEqual(model.visibleRows.map(\.id), ["claude@claude-a", "claude@claude-b"])
        preferences.setEnabled("claude", false)
        XCTAssertEqual(purged.calls, [["claude"]], "only disabling the provider purges and stops requests")
        XCTAssertTrue(model.visibleRows.isEmpty)
    }

    @MainActor
    func testPersistedPreAccountLayoutMigratesToSingleLabelledLogin() async throws {
        let suite = NSTemporaryDirectory() + "AIUsageLegacyLayoutTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let snapshot = AIUsageSnapshot(providerID: "claude", meters: [
            AIUsageMeter(label: "Session", used: 10, limit: 100, unit: .percent),
            AIUsageMeter(label: "Weekly", used: 40, limit: 100, unit: .percent),
            AIUsageMeter(label: "Monthly", used: 60, limit: 100, unit: .percent),
            AIUsageMeter(label: "Details", used: 70, limit: 100, unit: .percent),
        ], balance: 12.5, currency: "USD", source: "fixture")
        let legacy = AIUsageMetric.metrics(snapshot: snapshot)
        let session = legacy[0], weekly = legacy[1], monthly = legacy[2], details = legacy[3], balance = legacy[4]
        var layout = AIUsageLayout()
        layout.pins = ["claude": [session.id, balance.id]]
        layout.metricOrder = ["claude": [weekly.id, session.id, monthly.id, details.id, balance.id]]
        layout.hidden = [monthly.id]
        layout.onDemand = [details.id]
        layout.expanded = ["claude"]
        defaults.set(try JSONEncoder().encode(layout), forKey: "com.symaira.symtune.aiUsage.layout.v1")
        defaults.set(["claude"], forKey: "com.symaira.symtune.aiUsage.enabledProviders")
        defaults.set(true, forKey: "com.symaira.symtune.aiUsage.menuBarEnabled")

        let preferences = AIUsagePreferences(defaults: defaults)
        let model = AIUsageViewModel(providers: [AccountFixtureProvider(id: "claude", name: "Claude")],
                                     preferences: preferences, fetch: { _, _ in [] })
        model.apply([.init(providerID: "claude", snapshot: snapshot, error: nil, accountLabel: "claude-a")])
        let row = try XCTUnwrap(model.rows.first)
        let rowID = "claude@claude-a"
        XCTAssertEqual(row.id, rowID)
        let current = AIUsageMetric.metrics(snapshot: snapshot, rowID: rowID)
        XCTAssertNil(preferences.layout.pins["claude"])
        XCTAssertEqual(preferences.layout.pins[rowID], [current[0].id, current[4].id])
        XCTAssertNil(preferences.layout.metricOrder["claude"])
        XCTAssertEqual(preferences.layout.metricOrder[rowID], [current[1].id, current[0].id, current[2].id, current[3].id, current[4].id])
        XCTAssertEqual(preferences.layout.hidden, [current[2].id])
        XCTAssertEqual(preferences.layout.onDemand, [current[3].id])
        XCTAssertEqual(preferences.layout.expanded, [rowID])
        XCTAssertEqual(model.metrics(for: row).map(\.meter.label), ["Weekly", "Session", "Monthly", "Balance", "Details"])
        XCTAssertEqual(model.statusPins.map(\.label), ["Claude claude-a Session", "Claude claude-a Balance"])
        XCTAssertFalse(preferences.undoManager.canUndo, "the one-time migration is not a user edit")
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(model.statusPins.map(\.label), ["Claude claude-a Session", "Claude claude-a Balance"])
    }

    @MainActor
    func testPersistedProviderVisibilityStillAppliesToLabelledLogin() throws {
        let suite = NSTemporaryDirectory() + "AIUsageLegacyVisibilityTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["claude"], forKey: "com.symaira.symtune.aiUsage.enabledProviders")
        defaults.set(["claude": false], forKey: "com.symaira.symtune.aiUsage.displayVisibility")
        let preferences = AIUsagePreferences(defaults: defaults)
        let model = AIUsageViewModel(providers: [AccountFixtureProvider(id: "claude", name: "Claude")],
                                     preferences: preferences, fetch: { _, _ in [] })
        model.apply([
            .init(providerID: "claude", snapshot: snapshot(used: 10), error: nil, accountLabel: "claude-a"),
            .init(providerID: "claude", snapshot: snapshot(used: 90), error: nil, accountLabel: "claude-b"),
        ])
        XCTAssertTrue(model.visibleRows.isEmpty)
        preferences.setVisibility("claude@claude-a", visible: true)
        XCTAssertEqual(model.visibleRows.map(\.id), ["claude@claude-a"])
    }

    @MainActor
    func testLegacyPinsForAnotherProviderDoNotSuppressFirstReadableMetricFallback() {
        let (preferences, _, _) = preferences()
        preferences.enabledProviders = ["claude"]
        preferences.menuBarEnabled = true
        preferences.displayPinnedProvider = true
        preferences.layout.pins = ["stale": ["4:stale6:Weekly:0"]]
        let model = AIUsageViewModel(providers: [AccountFixtureProvider(id: "claude", name: "Claude")],
                                     preferences: preferences, fetch: { _, _ in [] })
        model.apply([.init(providerID: "claude", snapshot: snapshot(used: 10), error: nil, accountLabel: "claude-a")])
        XCTAssertEqual(model.statusPins.map(\.label), ["Claude claude-a Session"],
                       "a stale pins dict must not block the first readable metric fallback")
    }

    @MainActor
    func testDuplicateRowIdentitiesAreKeptWithUniquePresentationKeys() {
        let (preferences, _, _) = preferences()
        preferences.enabledProviders = ["claude"]
        let model = AIUsageViewModel(providers: [AccountFixtureProvider(id: "claude", name: "Claude")],
                                     preferences: preferences, fetch: { _, _ in [] })
        model.apply([
            .init(providerID: "claude", snapshot: snapshot(used: 10), error: nil, accountLabel: "claude-a"),
            .init(providerID: "claude", snapshot: snapshot(used: 90), error: nil, accountLabel: "claude-a"),
        ])
        XCTAssertEqual(model.rows.count, 2, "a duplicate row is kept, not silently dropped")
        XCTAssertEqual(model.rows.map(\.rowID), ["claude@claude-a", "claude@claude-a"],
                       "the Brain-derived identity stays unchanged until Brain gives stable variant ids")
        XCTAssertEqual(Set(model.rows.map(\.id)).count, 2, "presentation keys disambiguate the two rows")
        XCTAssertEqual(model.visibleRows.map { $0.snapshot?.meters.first?.used }, [10, 90])
    }

    @MainActor
    func testDuplicatePresentationKeyCannotCollideWithALiteralSuffixedLabel() {
        let (preferences, _, _) = preferences()
        preferences.enabledProviders = ["claude"]
        let model = AIUsageViewModel(providers: [AccountFixtureProvider(id: "claude", name: "Claude")],
                                     preferences: preferences, fetch: { _, _ in [] })
        model.apply([
            .init(providerID: "claude", snapshot: snapshot(used: 10), error: nil, accountLabel: "a"),
            .init(providerID: "claude", snapshot: snapshot(used: 20), error: nil, accountLabel: "a"),
            .init(providerID: "claude", snapshot: snapshot(used: 30), error: nil, accountLabel: "a#1"),
        ])
        XCTAssertEqual(Set(model.rows.map(\.id)).count, 3, "a duplicate's key never equals a real row key")
    }

    @MainActor
    func testResetAccountAndProviderCustomizationKeepSiblingRowsSeparate() {
        let (preferences, _, _) = preferences()
        let a = AIUsageMetric.metrics(snapshot: snapshot(used: 10), rowID: "claude@claude-a")[0]
        let b = AIUsageMetric.metrics(snapshot: snapshot(used: 90), rowID: "claude@claude-b")[0]
        preferences.layout.togglePin(a.id, provider: "claude@claude-a")
        preferences.layout.togglePin(b.id, provider: "claude@claude-b")
        preferences.layout.hidden = [a.id, b.id]
        preferences.layout.expanded = ["claude@claude-a", "claude@claude-b"]
        preferences.displayVisibility = ["claude@claude-a": false, "claude@claude-b": false]

        preferences.resetCustomization(providerID: "claude@claude-a")
        XCTAssertNil(preferences.layout.pins["claude@claude-a"])
        XCTAssertEqual(preferences.layout.pins["claude@claude-b"], [b.id])
        XCTAssertEqual(preferences.layout.hidden, [b.id])
        XCTAssertEqual(preferences.layout.expanded, ["claude@claude-b"])
        XCTAssertNil(preferences.displayVisibility["claude@claude-a"])
        XCTAssertEqual(preferences.displayVisibility["claude@claude-b"], false)

        preferences.resetCustomization(providerID: "claude")
        XCTAssertNil(preferences.layout.pins["claude@claude-b"])
        XCTAssertTrue(preferences.layout.hidden.isEmpty)
        XCTAssertTrue(preferences.layout.expanded.isEmpty)
        XCTAssertNil(preferences.displayVisibility["claude@claude-b"])
    }
}

private struct AccountFixtureProvider: AIUsageProvider {
    let id: String
    let name: String
    var displayName: String { name }
    var isConfigured: Bool { true }
    var authState: ExternalAuthState { .init(status: .available, detail: "Fixture", source: "test") }
}

private final class AccountPurgeRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Set<String>] = []
    var calls: [Set<String>] { lock.withLock { recorded } }
    func record(_ keys: Set<String>) { lock.withLock { recorded.append(keys) } }
}

private actor AccountFetchRecorder {
    private(set) var calls: [Set<String>] = []
    func record(_ selected: Set<String>) -> [AIUsageService.ProviderResult] {
        calls.append(selected)
        return selected.sorted().flatMap { id -> [AIUsageService.ProviderResult] in
            ["claude-a", "claude-b"].map { label in
                .init(providerID: id, snapshot: AIUsageSnapshot(providerID: id, meters: [
                    .init(label: "Session", used: 10, limit: 100, unit: .percent)
                ], source: "fixture"), error: nil, accountLabel: label)
            }
        }
    }
    func reset() { calls = [] }
}
