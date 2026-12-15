import Foundation

/// Presentation-only customization; no credentials, fetching or inferred window durations.
public struct AIUsageLayout: Codable, Equatable, Sendable {
    public var remaining = true
    public var absoluteReset = false
    public var bars = false
    public var pins: [String: [String]] = [:]
    public var metricOrder: [String: [String]] = [:]
    public var hidden: Set<String> = []
    public var onDemand: Set<String> = []
    public var expanded: Set<String> = []

    public init() {}

    @discardableResult
    public mutating func togglePin(_ id: String, provider: String) -> Bool {
        var selected = Self.ordered(pins[provider] ?? [], available: pins[provider] ?? [])
        if selected.contains(id) {
            selected.removeAll { $0 == id }
        } else {
            guard selected.count < 2 else { return false }
            selected.append(id)
        }
        pins[provider] = selected
        return true
    }

    public static func ordered(_ saved: [String], available: [String]) -> [String] {
        var seen: Set<String> = []
        let allowed = Set(available)
        return (saved + available).filter { allowed.contains($0) && seen.insert($0).inserted }
    }

    public static func moving(_ id: String, before target: String, in order: [String]) -> [String] {
        guard id != target, order.contains(id), order.contains(target) else { return order }
        var result = order.filter { $0 != id }
        result.insert(id, at: result.firstIndex(of: target)!)
        return result
    }

    /// Translates one pre-account metric ID (`provider` keyed) to the row key
    /// used for a labelled login, keeping its length-prefix and label suffix.
    public static func migratingLegacyMetricID(_ metricID: String, providerID: String, rowID: String) -> String? {
        guard rowID != providerID else { return metricID }
        if metricID == "balance:\(providerID)" { return "balance:\(rowID)" }
        let prefix = "\(providerID.utf8.count):\(providerID)"
        guard metricID.hasPrefix(prefix) else { return nil }
        return "\(rowID.utf8.count):\(rowID)" + metricID.dropFirst(prefix.count)
    }

    /// Whether any layout category already holds a setting under this row's own key.
    private func hasRowCustomization(_ rowID: String) -> Bool {
        pins[rowID] != nil || metricOrder[rowID] != nil || expanded.contains(rowID)
            || hidden.contains { Self.isLegacyMetricID($0, providerID: rowID) }
            || onDemand.contains { Self.isLegacyMetricID($0, providerID: rowID) }
    }

    private static func isLegacyMetricID(_ metricID: String, providerID: String) -> Bool {
        metricID == "balance:\(providerID)" || metricID.hasPrefix("\(providerID.utf8.count):\(providerID)")
    }

    /// Moves provider-keyed layout saved before per-login rows (#453) onto the
    /// labelled account rows Brain reports now. Runs once: the old provider
    /// keys are removed so a later explicit row customization is never
    /// overwritten by the legacy values.
    @discardableResult
    public mutating func migrateLegacyLayout(accounts: [(rowID: String, providerID: String)]) -> Bool {
        let original = self
        let labelled = accounts.filter { $0.rowID != $0.providerID && !$0.rowID.isEmpty }
        let providers = Set(labelled.map(\.providerID))
        for providerID in providers {
            let rows = labelled.filter { $0.providerID == providerID }
            // A provider-wide row still uses the old keys directly; only move
            // them when Brain reports labelled rows instead.
            guard !accounts.contains(where: { $0.providerID == providerID && $0.rowID == providerID }) else { continue }
            // A row the user already customized under its own key keeps every
            // category of that customization; legacy values fill fresh rows only.
            let fresh = rows.filter { !hasRowCustomization($0.rowID) }
            if let legacy = pins[providerID] {
                for row in fresh {
                    pins[row.rowID] = legacy.map {
                        Self.migratingLegacyMetricID($0, providerID: providerID, rowID: row.rowID) ?? $0
                    }
                }
                pins.removeValue(forKey: providerID)
            }
            if let legacy = metricOrder[providerID] {
                for row in fresh {
                    metricOrder[row.rowID] = legacy.map {
                        Self.migratingLegacyMetricID($0, providerID: providerID, rowID: row.rowID) ?? $0
                    }
                }
                metricOrder.removeValue(forKey: providerID)
            }
            if expanded.contains(providerID) {
                for row in fresh { expanded.insert(row.rowID) }
                expanded.remove(providerID)
            }
            let legacyHidden = hidden.filter { Self.isLegacyMetricID($0, providerID: providerID) }
            if !legacyHidden.isEmpty {
                for row in fresh {
                    for id in legacyHidden {
                        if let mapped = Self.migratingLegacyMetricID(id, providerID: providerID, rowID: row.rowID) {
                            hidden.insert(mapped)
                        }
                    }
                }
                hidden.subtract(legacyHidden)
            }
            let legacyOnDemand = onDemand.filter { Self.isLegacyMetricID($0, providerID: providerID) }
            if !legacyOnDemand.isEmpty {
                for row in fresh {
                    for id in legacyOnDemand {
                        if let mapped = Self.migratingLegacyMetricID(id, providerID: providerID, rowID: row.rowID) {
                            onDemand.insert(mapped)
                        }
                    }
                }
                onDemand.subtract(legacyOnDemand)
            }
        }
        return self != original
    }
}

public struct AIUsageMetric: Identifiable, Equatable, Sendable {
    public let id: String
    public let meter: AIUsageMeter
    public let isBalance: Bool

    public init(id: String, meter: AIUsageMeter, isBalance: Bool = false) {
        self.id = id
        self.meter = meter
        self.isBalance = isBalance
    }

    public static func metrics(snapshot: AIUsageSnapshot, rowID: String? = nil) -> [Self] {
        let key = rowID ?? snapshot.providerID
        var result = metrics(provider: key, meters: snapshot.meters)
        if let balance = snapshot.balance {
            result.append(Self(id: "balance:\(key)",
                meter: AIUsageMeter(label: L("Balance"), used: balance, unit: .currency(snapshot.currency ?? "USD")),
                isBalance: true))
        }
        return result
    }

    /// Exact duplicate rows collapse. Repeated labels get an occurrence suffix;
    /// ponytail: indistinguishable repeated labels follow source order until Brain supplies stable IDs.
    public static func metrics(provider: String, meters: [AIUsageMeter]) -> [Self] {
        var unique: [AIUsageMeter] = []
        var occurrences: [String: Int] = [:]
        return meters.compactMap { meter in
            guard !unique.contains(meter) else { return nil }
            unique.append(meter)
            let occurrence = occurrences[meter.label, default: 0]
            occurrences[meter.label] = occurrence + 1
            let id = "\(provider.utf8.count):\(provider)\(meter.label.utf8.count):\(meter.label):\(occurrence)"
            return Self(id: id, meter: meter)
        }
    }

    public func value(remaining: Bool) -> String? {
        guard let used = meter.used else { return nil }
        let value: Decimal
        if remaining {
            let limit = meter.limit ?? (meter.unit == .percent ? 100 : nil)
            value = limit.map { max(0, $0 - used) } ?? used
        } else {
            value = used
        }
        let number = NSDecimalNumber(decimal: value).doubleValue
        switch meter.unit {
        case .currency(let code): return String(format: "%.2f %@", number, code)
        case .percent: return String(format: "%.0f%%", number)
        case .tokens: return L("%@ tokens", NSDecimalNumber(decimal: value).stringValue)
        case .requests: return L("%@ requests", NSDecimalNumber(decimal: value).stringValue)
        case .credits: return L("%@ credits", NSDecimalNumber(decimal: value).stringValue)
        }
    }

    public func displayValue(remaining: Bool) -> String {
        guard let value = value(remaining: remaining) else { return L("No data") }
        if isBalance { return L("%@ available", value) }
        let showsRemaining = remaining && (meter.limit != nil || meter.unit == .percent)
        return showsRemaining ? L("%@ left", value) : L("%@ used", value)
    }

    public func fraction(remaining: Bool) -> Double? {
        guard let used = AIUsageFormatting.progressFraction(for: meter) else { return nil }
        return remaining ? 1 - used : used
    }

    public func reset(absolute: Bool, now: Date) -> String? {
        guard let date = meter.resetsAt else { return nil }
        return absolute
            ? L("Resets %@", date.formatted(date: .abbreviated, time: .shortened))
            : L("Resets in %@", AIUsageFormatting.countdownText(until: date, now: now))
    }
}
