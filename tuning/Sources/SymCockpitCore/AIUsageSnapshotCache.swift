import Foundation

/// Shared CLI/GUI cache of normalized usage only. Never persists auth metadata,
/// raw provider responses, errors, or credentials. Each provider is an atomic
/// file so independent CLI and GUI refreshes cannot overwrite other providers.
public struct AIUsageSnapshotCache: Sendable {
    public static let freshness: TimeInterval = 300
    private let directory: URL
    private static let maximumBytes = 262_144

    private struct Entry: Codable {
        let version: Int
        let snapshot: AIUsageSnapshot
        let refreshFailed: Bool?
        /// Row identity the entry belongs to (#453); absent in legacy files.
        let rowID: String?
    }

    public init(directory: URL) {
        self.directory = directory
    }

    public static var persistent: Self {
        Self(directory: ConfigPaths().cacheDir.appendingPathComponent("ai-usage", isDirectory: true))
    }

    /// Reads one row: a provider alone keeps the legacy `<provider>.json` file,
    /// while `provider@account` gets its own encoded file so two logins never
    /// overwrite each other (#453).
    public func load(rowID: String, now: Date = Date()) -> AIUsageSnapshot? {
        loadEntry(rowID: rowID, now: now)?.snapshot
    }

    public func load(providerID: String, now: Date = Date()) -> AIUsageSnapshot? {
        load(rowID: providerID, now: now)
    }

    public func lastRefreshFailed(rowID: String) -> Bool {
        loadEntry(rowID: rowID, now: Date())?.refreshFailed == true
    }

    public func lastRefreshFailed(providerID: String) -> Bool {
        lastRefreshFailed(rowID: providerID)
    }

    public func markRefreshFailed(rowID: String) {
        guard let snapshot = load(rowID: rowID) else { return }
        try? save(snapshot, rowID: rowID, refreshFailed: true)
    }

    public func markRefreshFailed(providerID: String) {
        markRefreshFailed(rowID: providerID)
    }

    private func loadEntry(rowID: String, now: Date) -> Entry? {
        guard let file = fileURL(rowID),
              let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue <= Self.maximumBytes,
              let data = try? Data(contentsOf: file),
              data.count <= Self.maximumBytes,
              let entry = try? JSONDecoder().decode(Entry.self, from: data),
              entry.version == 1, entry.snapshot.providerID == AIUsageRowKey.providerID(of: rowID),
              entry.rowID == nil ? rowID == entry.snapshot.providerID : entry.rowID == rowID,
              entry.snapshot.fetchedAt <= now.addingTimeInterval(60),
              Self.isValid(entry.snapshot)
        else { return nil }
        return entry
    }

    public func save(_ snapshot: AIUsageSnapshot, refreshFailed: Bool = false) throws {
        try save(snapshot, rowID: snapshot.providerID, refreshFailed: refreshFailed)
    }

    public func save(_ snapshot: AIUsageSnapshot, rowID: String, refreshFailed: Bool = false) throws {
        let providerID = AIUsageRowKey.providerID(of: rowID)
        guard Self.isValidProviderID(providerID), providerID == snapshot.providerID,
              let file = fileURL(rowID), Self.isValid(snapshot) else {
            throw AIUsageError.unavailable
        }
        let data = try JSONEncoder().encode(
            Entry(version: 1, snapshot: sanitized(snapshot), refreshFailed: refreshFailed, rowID: rowID)
        )
        guard data.count <= Self.maximumBytes else { throw AIUsageError.unavailable }
        if let attributes = try? FileManager.default.attributesOfItem(atPath: directory.path),
           attributes[.type] as? FileAttributeType != .typeDirectory {
            throw AIUsageError.unavailable
        }
        try StateFilePermissions.ensureDirectory(directory)
        // A cache must not redirect writes outside its private directory.
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw AIUsageError.unavailable }
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    public func remove(rowID: String) {
        guard let file = fileURL(rowID) else { return }
        try? FileManager.default.removeItem(at: file)
    }

    /// Removes the provider-wide legacy file and every account row it owns
    /// (#453), for example when the user disables the provider.
    public func remove(providerID: String) {
        for rowID in storedRowIDs() where rowID == providerID || AIUsageRowKey.providerID(of: rowID) == providerID {
            remove(rowID: rowID)
        }
    }

    /// All readable cached rows, for launch presentation and provider-wide
    /// invalidation. Sorted by row key; never reads outside the cache directory.
    public func cachedRows(providerIDs: Set<String>? = nil, now: Date = Date()) -> [(rowID: String, snapshot: AIUsageSnapshot, refreshFailed: Bool)] {
        storedRowIDs().sorted().compactMap { rowID in
            guard let entry = loadEntry(rowID: rowID, now: now),
                  providerIDs?.contains(entry.snapshot.providerID) ?? true else { return nil }
            return (rowID, entry.snapshot, entry.refreshFailed == true)
        }
    }

    private func storedRowIDs() -> [String] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        return names.compactMap { name -> String? in
            guard name.hasSuffix(".json"), name.utf8.count <= 205 else { return nil }
            let stem = String(name.dropLast(5))
            let rowID: String
            if stem.hasPrefix("row-") {
                var base64 = stem.dropFirst(4)
                    .replacingOccurrences(of: "-", with: "+")
                    .replacingOccurrences(of: "_", with: "/")
                while base64.utf8.count % 4 != 0 { base64 += "=" }
                guard let data = Data(base64Encoded: base64),
                      let decoded = String(data: data, encoding: .utf8) else { return nil }
                rowID = decoded
            } else {
                rowID = stem
            }
            // Only accept names that map back to the same file in this directory.
            guard fileURL(rowID)?.lastPathComponent == name else { return nil }
            return rowID
        }
    }

    public static func isFresh(_ snapshot: AIUsageSnapshot, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(snapshot.fetchedAt)
        return age >= 0 && age < freshness
    }

    private static func isValidProviderID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 128
            && id.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }
    }

    private func fileURL(_ rowID: String) -> URL? {
        guard !rowID.isEmpty, rowID.utf8.count <= 512 else { return nil }
        let encoded = rowID.utf8.allSatisfy {
            (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }
        let name: String
        if encoded {
            name = rowID
        } else {
            // Account rows carry `@` and label characters; base64url keeps the
            // name path-safe and unique without changing legacy provider files.
            let base64 = Data(rowID.utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            name = "row-" + base64
        }
        guard name.utf8.count <= 200 else { return nil }
        return directory.appendingPathComponent(name + ".json")
    }

    private static func isValid(_ snapshot: AIUsageSnapshot) -> Bool {
        func finite(_ value: Decimal?) -> Bool {
            value.map { NSDecimalNumber(decimal: $0).doubleValue.isFinite } ?? true
        }
        return snapshot.fetchedAt.timeIntervalSince1970.isFinite
            && finite(snapshot.balance) && snapshot.meters.count <= 256
            && snapshot.meters.allSatisfy {
                finite($0.used) && finite($0.limit)
                    && ($0.resetsAt?.timeIntervalSince1970.isFinite ?? true)
            }
    }

    private func sanitized(_ snapshot: AIUsageSnapshot) -> AIUsageSnapshot {
        var result = AIUsageSnapshot(
            providerID: snapshot.providerID,
            meters: snapshot.meters.map { meter in
                let unit: AIUsageUnit
                if case .currency(let code) = meter.unit {
                    unit = .currency(SecretRedactor.redact(code))
                } else {
                    unit = meter.unit
                }
                return AIUsageMeter(label: SecretRedactor.redact(meter.label), used: meter.used,
                                    limit: meter.limit, unit: unit, resetsAt: meter.resetsAt)
            },
            balance: snapshot.balance,
            currency: snapshot.currency.map(SecretRedactor.redact),
            fetchedAt: snapshot.fetchedAt,
            source: SecretRedactor.redact(snapshot.source)
        )
        result.plan = snapshot.plan.map(SecretRedactor.redact)
        result.orgBilling = snapshot.orgBilling.map {
            AIUsageOrgBilling(state: SecretRedactor.redact($0.state), detail: SecretRedactor.redact($0.detail),
                              organization: $0.organization.map(SecretRedactor.redact))
        }
        result.resetGrants = snapshot.resetGrants.map {
            AIUsageResetGrants(eligible: $0.eligible,
                grants: $0.grants.map { grant in
                    AIUsageResetGrants.Grant(id: SecretRedactor.redact(grant.id), resetsLeft: grant.resetsLeft,
                        endsAt: grant.endsAt, clears: grant.clears.map(SecretRedactor.redact))
                },
                nextGrantId: $0.nextGrantId.map(SecretRedactor.redact))
        }
        return result
    }
}
