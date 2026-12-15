import Foundation

/// One provider row returned to the existing CLI/MCP compatibility surface.
public struct AIUsageService: @unchecked Sendable {
    public struct ProviderResult: Sendable, Equatable, Codable {
        public let providerID: String
        public let snapshot: AIUsageSnapshot?
        /// A generic, secret-free error. The subprocess output is never exposed.
        public let error: String?
        public let history: AIUsageRecordedHistory?
        /// The local logins symbrain found, when there is more than one to tell apart (#453).
        public var accounts: [AIUsageAccount]?
        /// Non-secret login label when Brain reports one row per local login (#453).
        public let accountLabel: String?
        /// Additive machine fields next to `error` (#474), when the error was recognized.
        public let errorCode: String?
        public let errorArgs: [AgentJSON]?

        /// Stable key for rows, layout, pins, hidden metrics and cache files.
        public var rowID: String { AIUsageRowKey.id(providerID: providerID, accountLabel: accountLabel) }

        /// The error in the user's language when the agent sent a known code.
        public var localizedError: String? {
            guard let error else { return nil }
            return AgentText.resolved(
                AgentText.Coding(code: errorCode, args: errorArgs ?? []),
                fallback: AgentText.localizedEnglish(error) ?? error
            )
        }

        public init(providerID: String, snapshot: AIUsageSnapshot?, error: String?, history: AIUsageRecordedHistory? = nil,
                    accounts: [AIUsageAccount]? = nil, accountLabel: String? = nil,
                    errorCode: String? = nil, errorArgs: [AgentJSON]? = nil) {
            self.providerID = providerID
            self.snapshot = snapshot
            self.error = error
            self.history = history
            self.accounts = accounts
            self.accountLabel = accountLabel
            self.errorCode = errorCode
            self.errorArgs = errorArgs
        }

        private enum CodingKeys: String, CodingKey {
            case providerID, snapshot, error, history, accounts, accountLabel, errorCode, errorArgs
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            providerID = try container.decode(String.self, forKey: .providerID)
            snapshot = try container.decodeIfPresent(AIUsageSnapshot.self, forKey: .snapshot)
            error = try container.decodeIfPresent(String.self, forKey: .error)
            // An invalid optional history must not discard usable quota data.
            history = try? container.decodeIfPresent(AIUsageRecordedHistory.self, forKey: .history)
            accounts = try container.decodeIfPresent([AIUsageAccount].self, forKey: .accounts)
            accountLabel = try container.decodeIfPresent(String.self, forKey: .accountLabel)
            errorCode = try container.decodeIfPresent(String.self, forKey: .errorCode)
            errorArgs = try container.decodeIfPresent([AgentJSON].self, forKey: .errorArgs)
        }
    }

    /// The error reported for a provider symbrain lists as unconfigured.
    public static let notConfiguredMessage = "not configured"

    public let providers: [any AIUsageProvider]
    private let client: any SymBrainUsageClientProtocol
    private let cache: AIUsageSnapshotCache?

    /// Inject a cache explicitly; tests and embedded callers remain disk-free.
    public init(
        providers: [any AIUsageProvider] = SymBrainUsageProvider.catalog(),
        client: any SymBrainUsageClientProtocol = SymBrainUsageClient(),
        cache: AIUsageSnapshotCache? = nil
    ) {
        self.providers = providers
        self.client = client
        self.cache = cache
    }

    public var providerCatalog: [(id: String, displayName: String)] {
        providers.map { ($0.id, $0.displayName) }
    }

    /// An explicit empty selection performs no subprocess or credential work.
    /// Failed refreshes carry the last snapshot AND an error, never a fake zero.
    public func usageAll(providerIDs: Set<String>? = nil, force: Bool = true, grokHistoryEnabled: Bool = false,
                         opencodeHistoryEnabled: Bool = false, claudeHistoryEnabled: Bool = false,
                         claudeHistoryOnly: Bool = false, codexHistoryEnabled: Bool = false,
                         codexHistoryOnly: Bool = false) async -> [ProviderResult] {
        let selected = providers.filter { providerIDs?.contains($0.id) ?? true }
        guard !selected.isEmpty else { return [] }
        let cached = cachedResults(providerIDs: providerIDs)
        let historyIDs = Set([grokHistoryEnabled ? "grok" : nil, opencodeHistoryEnabled ? "opencode" : nil,
                              claudeHistoryEnabled ? "claude" : nil, codexHistoryEnabled ? "codex" : nil].compactMap { $0 })
            .intersection(providerIDs ?? [])
        if !force, historyIDs.isEmpty, cached.count >= selected.count,
           cached.allSatisfy({ $0.error == nil && ($0.snapshot.map { AIUsageSnapshotCache.isFresh($0) } ?? false) }) {
            return cached
        }
        do {
            let report: SymBrainUsageReport
            if let providerIDs {
                report = try client.fetchReport(providerIDs: providerIDs, grokHistoryEnabled: grokHistoryEnabled,
                                                opencodeHistoryEnabled: opencodeHistoryEnabled,
                                                claudeHistoryEnabled: historyIDs.contains("claude"),
                                                claudeHistoryOnly: historyIDs.contains("claude") && claudeHistoryOnly,
                                                codexHistoryEnabled: historyIDs.contains("codex"),
                                                codexHistoryOnly: historyIDs.contains("codex") && codexHistoryOnly)
            } else {
                report = try client.fetchReport()
            }
            return reportResults(report).filter { providerIDs?.contains($0.providerID) ?? true }.map { raw in
                let result = ProviderResult(providerID: raw.providerID, snapshot: raw.snapshot, error: raw.error,
                    history: historyIDs.contains(raw.providerID) ? raw.history : nil,
                    accounts: raw.accounts, accountLabel: raw.accountLabel)
                let rowID = result.rowID
                if let snapshot = result.snapshot {
                    try? cache?.save(snapshot, rowID: rowID)
                    // A provider-wide file from an older single-row read would
                    // otherwise duplicate the per-login rows at next launch.
                    let reportHasAccounts = reportRows(for: raw.providerID, in: report).count > 1
                        || reportRows(for: raw.providerID, in: report).contains { $0.accountLabel?.isEmpty == false }
                    if reportHasAccounts, rowID != raw.providerID { cache?.remove(rowID: raw.providerID) }
                    return result
                }
                // Removing credentials must not keep showing the prior account.
                if result.error == Self.notConfiguredMessage {
                    cache?.remove(rowID: rowID)
                    return result
                }
                cache?.markRefreshFailed(rowID: rowID)
                return ProviderResult(providerID: result.providerID,
                                      snapshot: cache?.load(rowID: rowID), error: result.error, history: result.history,
                                      accounts: result.accounts, accountLabel: result.accountLabel)
            }
        } catch {
            let message = (error as? SymBrainUsageError)?.errorDescription ?? "AI usage unavailable."
            return selected.map { provider in
                cache?.markRefreshFailed(rowID: provider.id)
                return ProviderResult(providerID: provider.id, snapshot: cache?.load(rowID: provider.id), error: message)
            }
        }
    }

    /// Immediate launch presentation, followed by an asynchronous refresh.
    /// Account rows keep their own login label and never collide with the
    /// legacy provider-wide file (#453).
    public func cachedResults(providerIDs: Set<String>? = nil) -> [ProviderResult] {
        let rows = cache?.cachedRows(providerIDs: providerIDs) ?? []
        return providers.flatMap { provider -> [ProviderResult] in
            guard providerIDs?.contains(provider.id) ?? true else { return [] }
            let cached = rows.filter { $0.snapshot.providerID == provider.id }
            // Once Brain provides per-login rows, the old provider-wide file is stale.
            let accounts = cached.filter { $0.rowID != provider.id }
            let chosen = accounts.isEmpty ? cached : accounts
            return chosen.map { row in
                let label = row.rowID == provider.id ? nil : String(row.rowID.dropFirst(provider.id.count + 1))
                return ProviderResult(providerID: provider.id, snapshot: row.snapshot,
                    error: row.refreshFailed ? "Last refresh failed" : nil, accountLabel: label)
            }
        }
    }

    /// Compatibility helper for callers that previously asked for one provider.
    public func usage(for providerID: String) async throws -> AIUsageSnapshot {
        guard providers.contains(where: { $0.id == providerID }) else {
            throw AIUsageError.unknownProvider(providerID)
        }
        let result = await usageAll(providerIDs: [providerID]).first
        guard let snapshot = result?.snapshot, result?.error == nil else { throw AIUsageError.unavailable }
        return snapshot
    }

    /// Credential changes invalidate account-bound snapshots on every surface.
    public func resetCache() {
        for provider in providers { cache?.remove(providerID: provider.id) }
    }

    /// Drops the cached snapshots of the given row keys or providers (for
    /// example when the user disables one or a provider), so a disabled entry
    /// cannot be served.
    public func purgeCache(providerIDs: Set<String>) {
        for id in providerIDs {
            if id.contains("@") { cache?.remove(rowID: id) } else { cache?.remove(providerID: id) }
        }
    }

    /// Doctor now reports the same auth source/status used by the usage screen.
    public func credentialSources() -> [CredentialSourceReport] {
        providers.map {
            CredentialSourceReport(
                provider: $0.id,
                source: $0.credentialSource,
                opReference: nil,
                envKey: nil,
                keychainAccount: nil
            )
        }
    }

    private func reportRows(for providerID: String, in report: SymBrainUsageReport) -> [SymBrainProviderUsage] {
        report.providers.filter { $0.id == providerID }
    }

    private func reportResults(_ report: SymBrainUsageReport) -> [ProviderResult] {
        var results: [ProviderResult] = []
        results.reserveCapacity(providers.count)

        for provider in providers {
            let rows = report.providers.filter { $0.id == provider.id }
            guard !rows.isEmpty else {
                // A provider added in a newer Cockpit than the installed Brain is absent from its report.
                results.append(ProviderResult(providerID: provider.id, snapshot: nil,
                    error: "AI usage unavailable. symbrain did not report this provider; it may need an update."))
                continue
            }

            for row in rows {
                if let catalog = provider as? SymBrainUsageProvider {
                    catalog.update(from: row)
                }
                let label = row.accountLabel.flatMap { $0.isEmpty ? nil : $0 }
                if !row.configured {
                    results.append(ProviderResult(
                        providerID: row.id,
                        snapshot: nil,
                        error: Self.notConfiguredMessage,
                        history: row.history,
                        accountLabel: label
                    ))
                    continue
                }
                if !row.error.isEmpty {
                    results.append(ProviderResult(
                        providerID: row.id,
                        snapshot: nil,
                        error: SecretRedactor.redact(row.error),
                        history: row.history,
                        accountLabel: label
                    ))
                    continue
                }
                guard let rawSnapshot = row.snapshot, rawSnapshot.providerID == row.id else {
                    results.append(ProviderResult(
                        providerID: row.id,
                        snapshot: nil,
                        error: "AI usage unavailable.",
                        history: row.history,
                        accountLabel: label
                    ))
                    continue
                }
                do {
                    results.append(ProviderResult(
                        providerID: row.id,
                        snapshot: try rawSnapshot.aiUsageSnapshot(),
                        error: nil,
                        history: row.history,
                        accountLabel: label
                    ))
                } catch {
                    results.append(ProviderResult(
                        providerID: row.id,
                        snapshot: nil,
                        error: "AI usage unavailable.",
                        history: row.history,
                        accountLabel: label
                    ))
                }
            }
        }
        return results
    }
}
