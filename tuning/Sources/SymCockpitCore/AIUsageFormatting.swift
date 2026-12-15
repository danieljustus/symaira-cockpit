import Foundation

// MARK: - AI usage formatting

/// Human-readable formatting for AI usage meters and countdowns.
///
/// Pure functions so the popover card and the status item stay thin and the
/// wording is unit-tested once, here.
public enum AIUsageFormatting {
    /// Compact reset countdown: `2d 4h`, `3h 05m`, `12m`, `45s`, or
    /// `—` when no reset time is known.
    public static func countdownText(until resetDate: Date?, now: Date = Date()) -> String {
        guard let resetDate else { return "—" }
        let remaining = max(0, resetDate.timeIntervalSince(now))
        let totalSeconds = Int(remaining.rounded())
        let days = totalSeconds / 86_400
        let hours = (totalSeconds % 86_400) / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let seconds = totalSeconds % 60
        if days > 0 {
            return "\(days)d \(hours)h"
        }
        if hours > 0 {
            return String(format: "%dh %02dm", hours, minutes)
        }
        if minutes > 0 {
            return "\(minutes)m"
        }
        return "\(seconds)s"
    }

    /// The remaining amount of a meter, e.g. `1834 of 2048 requests`,
    /// `$42.50 of $100.00`, or `12% left`. Falls back to the used amount
    /// when no limit is known.
    public static func remainingText(for meter: AIUsageMeter) -> String {
        guard let limit = meter.limit else {
            if let used = meter.used {
                return L("%@ used", amountText(used, unit: meter.unit))
            }
            return "—"
        }
        let remaining = (meter.used.map { limit - $0 }) ?? limit
        switch meter.unit {
        case .percent:
            return L("%@%% left", percentText(remaining))
        case .currency(let code):
            return L("%@ of %@ left", currencyText(remaining, code: code), currencyText(limit, code: code))
        case .tokens:
            return L("%@ of %@ tokens left", plainText(remaining), plainText(limit))
        case .requests:
            return L("%@ of %@ requests left", plainText(remaining), plainText(limit))
        case .credits:
            return L("%@ of %@ credits left", plainText(remaining), plainText(limit))
        }
    }

    /// Progress fraction (0…1) for a meter, or `nil` when it cannot be
    /// expressed (no used value).
    public static func progressFraction(for meter: AIUsageMeter) -> Double? {
        guard let used = meter.used else { return nil }
        switch meter.unit {
        case .percent:
            // Percent meters are already 0…100 (used fraction of a 100 cap).
            return min(1, max(0, NSDecimalNumber(decimal: used).doubleValue / 100))
        default:
            guard let limit = meter.limit, limit > 0 else { return nil }
            let usedDouble = NSDecimalNumber(decimal: used).doubleValue
            let limitDouble = NSDecimalNumber(decimal: limit).doubleValue
            return min(1, max(0, usedDouble / limitDouble))
        }
    }

    /// Compact status-item text for a provider's primary meter: the used
    /// percent (e.g. `42%`), or `—` when nothing is readable.
    ///
    /// A provider that reports no meters at all but does report a balance —
    /// a credit account rather than a quota — falls back to that balance, so
    /// the readout is blank only when there is genuinely nothing to say.
    public static func statusItemText(for snapshot: AIUsageSnapshot?) -> String {
        guard let snapshot else { return "—" }
        guard let meter = snapshot.meters.first else {
            guard let balance = snapshot.balance else { return "—" }
            return currencyText(balance, code: snapshot.currency ?? "USD")
        }
        switch meter.unit {
        case .percent:
            return "\(percentText(meter.used ?? 0))%"
        case .currency(let code):
            return currencyText(meter.used ?? 0, code: code)
        case .tokens, .requests, .credits:
            return plainText(meter.used ?? 0)
        }
    }

    /// A provider's balance line, e.g. `Balance: $12.40` — or `nil` when it
    /// reports none.
    public static func balanceText(for snapshot: AIUsageSnapshot) -> String? {
        guard let balance = snapshot.balance else { return nil }
        return L("Balance: %@", currencyText(balance, code: snapshot.currency ?? "USD"))
    }

    /// Why a successful fetch produced nothing to show. A provider can answer
    /// with no quota at all (an unlimited plan, or one whose account type
    /// exposes no meter), and that has to read as an answer rather than as an
    /// empty box that looks like a broken card.
    public static func emptySnapshotText(for snapshot: AIUsageSnapshot) -> String? {
        guard snapshot.meters.isEmpty, snapshot.balance == nil else { return nil }
        return L("No quota reported for this account.")
    }

    /// Why a provider has no data, in words the card can show. A key provider
    /// that symbrain lists as unconfigured almost always means the SymVault
    /// entry its reference points at does not exist, so that row names the
    /// entry. Any other error is already redacted and passes through; `nil`
    /// means there is nothing to explain.
    public static func unavailableReason(
        providerID: String,
        error: String?,
        entryPaths: SymVaultEntryPaths,
        code: String? = nil,
        args: [AgentJSON]? = nil
    ) -> String? {
        guard let error, !error.isEmpty else { return nil }
        if error == AIUsageService.notConfiguredMessage,
           entryPaths.reference(for: providerID) != nil {
            return L("No SymVault entry at %@", entryPaths.path(for: providerID))
        }
        if code != nil {
            return AgentText.resolved(
                AgentText.Coding(code: code, args: args ?? []),
                fallback: error
            )
        }
        return AgentText.localizedEnglish(error) ?? error
    }

    // MARK: - Internals

    static func percentText(_ value: Decimal) -> String {
        let double = NSDecimalNumber(decimal: value).doubleValue
        return String(format: "%.0f", double.rounded())
    }

    /// Amounts arrive in the currency's major unit — symbrain passes each
    /// provider's own figure through unscaled, and every provider that
    /// reports money reports it in whole currency (OpenRouter's `usage` and
    /// `limit` are dollars, not cents). Rendering assumed cents here, which
    /// divided every spend figure by 100.
    private static func currencyText(_ value: Decimal, code: String) -> String {
        let double = NSDecimalNumber(decimal: value).doubleValue
        if let symbol = currencySymbols[code.uppercased()] {
            return String(format: "%@%.2f", symbol, double)
        }
        return String(format: "%.2f %@", double, code)
    }

    private static let currencySymbols = ["USD": "$", "EUR": "€", "GBP": "£"]

    private static func plainText(_ value: Decimal) -> String {
        let double = NSDecimalNumber(decimal: value).doubleValue
        if double == double.rounded() {
            return String(format: "%.0f", double)
        }
        return String(format: "%.2f", double)
    }

    private static func amountText(_ value: Decimal, unit: AIUsageUnit) -> String {
        switch unit {
        case .currency(let code):
            return currencyText(value, code: code)
        default:
            return plainText(value)
        }
    }
}

/// Whether a provider's row is shown when "hide unconfigured providers" is on.
///
/// Pure so the rule is tested once. The preference only declutters providers
/// the user never asked for: an enabled provider that is unconfigured or
/// failing must stay visible, because that is exactly the case where the user
/// needs the reason (for example a SymVault entry that does not exist).
public enum AIUsageVisibility {
    public static func isVisible(
        hideUnconfigured: Bool,
        isEnabled: Bool,
        isConfigured: Bool
    ) -> Bool {
        guard hideUnconfigured, !isConfigured else { return true }
        return isEnabled
    }
}

extension AIUsageFormatting {
    /// Caption lines for the extras symbrain reports (#453, #454): plan, organization
    /// billing, reset grants and which local login the row reads when there are several.
    public static func detailLines(snapshot: AIUsageSnapshot?, accounts: [AIUsageAccount], now: Date) -> [String] {
        var lines: [String] = []
        if let plan = snapshot?.plan, !plan.isEmpty { lines.append(L("Plan: %@", plan)) }
        if let billing = snapshot?.orgBilling {
            if billing.state == "available", let org = billing.organization {
                lines.append(L("Billed to organization %@", org))
            } else {
                lines.append(L("Organization billing: %@", billing.detail))
            }
        }
        if let status = snapshot?.resetGrants {
            let open = status.grants.filter { $0.resetsLeft > 0 }
            if !status.eligible {
                lines.append(L("Usage resets: not eligible"))
            } else if open.isEmpty {
                lines.append(L("Usage resets: none left"))
            }
            for grant in open {
                var text = grant.resetsLeft == 1
                    ? L("1 usage reset left")
                    : L("%d usage resets left", grant.resetsLeft)
                if !grant.clears.isEmpty { text += " (\(grant.clears.joined(separator: ", ")))" }
                if let end = grant.endsAt, end > now { text += L(", expires in %@", countdownText(until: end, now: now)) }
                lines.append(text)
            }
        }
        if accounts.count > 1 || accounts.contains(where: { $0.state == "unattributed" }) {
            if let used = accounts.first(where: { $0.state == "used" }) {
                lines.append(L("Reads login %@ (%d local logins found)", used.label, accounts.count))
            } else {
                let candidates = accounts.filter { $0.state == "candidate" }.count
                lines.append(candidates == 1
                    ? L("Login not attributed: 1 possible owner")
                    : L("Login not attributed: %d possible owners", candidates))
            }
        }
        return lines
    }
}
