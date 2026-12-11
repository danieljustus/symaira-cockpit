import Charts
import SwiftUI
import SymCockpitCore
import SymairaTheme

struct AIUsageRecordedHistoryView: View {
    let history: AIUsageRecordedHistory
    let providerName: String
    private let periods = [("today", L("Today")), ("yesterday", L("Yesterday")), ("last_30_days", L("30 Days"))]

    var body: some View {
        VStack(alignment: .leading, spacing: SymairaSpacing.small) {
            SymairaFormDivider()
            Text(history.includesEstimates ? L("Local History · Recorded + Estimated · Unattributed") : L("Local Recorded History · Unattributed")).symairaText(.sectionLabel)
            Text(L("Recorded on this machine, not account billing. Calendar: %@.", history.timezone == "local" ? L("Brain host local time") : history.timezone))
                .symairaText(.caption).foregroundStyle(SymairaTokens.ink2)
            if let snapshot = history.priceSnapshot {
                DisclosureGroup(L("Frozen Price Provenance")) {
                    Text(L("Frozen API-rate estimates, not current prices, historical invoices or subscription charges. OpenUsage MIT data; LiteLLM/models.dev retrieved July 2, 2026; supplement updated October 16, 2026."))
                        .symairaText(.caption)
                    Text(snapshot).symairaText(.caption).textSelection(.enabled)
                        .accessibilityLabel(L("Bundled price snapshot: %@", snapshot))
                }.symairaText(.caption)
            }
            SymairaStatusLabel(statusText, tone: history.status == .partial ? .warning : .neutral)
            if history.status == .available || history.status == .partial {
                ForEach(periods, id: \.0) { key, title in
                    period(key: key, title: title)
                }
                trend
                DisclosureGroup(history.includesEstimates ? L("Daily Recorded + Estimated Values") : L("Recorded Daily Values")) {
                    ForEach(history.daily, id: \.key) { bucket in
                        VStack(alignment: .leading, spacing: SymairaSpacing.xSmall) {
                            Text("\(bucket.key) · \(history.summary(bucket))").symairaText(.caption).monospacedDigit()
                            modelRows(bucket)
                        }
                    }
                }.symairaText(.caption)
            }
        }
        .foregroundStyle(SymairaTokens.ink)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("\(providerName.lowercased())-recorded-history")
    }

    private var statusText: String {
        switch history.status {
        case .available: return L("Recorded data available · %d excluded events", history.excludedEvents)
        case .partial: return L("Incomplete local data · %d excluded events; complete cost totals withheld", history.excludedEvents)
        case .noData: return L("No recorded data. Complete a %@ session, then refresh. %d excluded events.", providerName, history.excludedEvents)
        case .unavailable: return L("Local history unavailable. Refresh to retry; no earlier totals are shown.")
        }
    }

    private func period(key: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: SymairaSpacing.xSmall) {
            Text(title).symairaText(.sectionLabel)
            if let bucket = history.periods.first(where: { $0.key == key }) {
                Text(history.summary(bucket)).symairaText(.body).monospacedDigit()
                if bucket.models.contains(where: { $0.costBasis != nil }) {
                    Text(history.costDetail(bucket)).symairaText(.caption).monospacedDigit()
                }
                DisclosureGroup(L("%@ Models (%d)", title, bucket.models.count)) { modelRows(bucket) }
                    .symairaText(.caption)
            } else {
                Text(L("No recorded data for this period — not zero.")).symairaText(.caption)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("%@, local unattributed recorded usage", title))
    }

    private func modelRows(_ bucket: AIUsageRecordedHistory.Bucket) -> some View {
        ForEach(bucket.models, id: \.model) { row in
            Text(row.detail)
                .symairaText(.caption).monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(row.detail)
                .accessibilityLabel(row.detail)
                .textSelection(.enabled)
        }
    }

    private var trend: some View {
        VStack(alignment: .leading, spacing: SymairaSpacing.xSmall) {
            Text(history.includesEstimates ? L("30-Day Cost Trend (USD, Includes Estimates)") : L("30-Day Recorded Cost Trend (USD)")).symairaText(.sectionLabel)
            if history.daily.contains(where: { history.total($0, cost: true) != nil }) {
                Chart(history.daily, id: \.key) { bucket in
                    if let amount = history.total(bucket, cost: true) {
                        BarMark(x: .value(L("Recorded date"), bucket.key),
                                y: .value(history.costLabel(for: bucket) + " USD", NSDecimalNumber(decimal: amount).doubleValue), width: .fixed(12))
                            .foregroundStyle(SymairaTokens.selected)
                            .accessibilityLabel(L("%@, local unattributed %@ cost", bucket.key, history.costLabel(for: bucket)))
                            .accessibilityValue(Text(String(describing: amount) + " USD"))
                    }
                }
                .frame(height: 100)
                .accessibilityLabel(L("30-day local unattributed %@ cost trend", history.costLabel))
            } else {
                Text(L("No complete daily costs to plot. Inspect recorded model values below.")).symairaText(.caption)
            }
            Text(L("Only recorded dates are shown; missing dates are unknown, not zero. Exact values are in Recorded Daily Values."))
                .symairaText(.caption).foregroundStyle(SymairaTokens.ink2)
        }
    }
}

struct AIUsageHistoryConsent: View {
    @ObservedObject var preferences: AIUsagePreferences

    var body: some View {
        VStack(alignment: .leading, spacing: SymairaSpacing.medium) {
            VStack(alignment: .leading, spacing: SymairaSpacing.small) {
                Text(L("Local Claude History"))
                    .symairaText(.sectionLabel)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: SymairaSpacing.small) {
                CockpitAccessibleSwitch(
                    title: L("Read Local Claude Session Usage"),
                    accessibilityLabel: L("Read local Claude session usage, unattributed"),
                    isOn: $preferences.claudeHistoryEnabled
                )
                VStack(alignment: .leading, spacing: SymairaSpacing.xSmall) {
                    CockpitAccessibleSwitch(
                        title: L("Claude History Only"),
                        accessibilityLabel: L("Claude history only, skip Claude quota credentials and requests"),
                        isOn: $preferences.claudeHistoryOnly
                )
                    Text(L("Only with Claude history enabled: skip Claude quota credentials and requests. Other providers are unchanged. Turning this off restores the existing Claude quota behavior."))
                        .symairaText(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .symairaCard()
                Text(L("Off by default. Reads local Claude Code session usage only when Claude is enabled. Local-machine data is unattributed, not your account bill. Recorded costs remain separate from frozen API-rate estimates."))
                    .symairaText(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: SymairaSpacing.small) {
                Text(L("Local Codex History"))
                    .symairaText(.sectionLabel)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: SymairaSpacing.small) {
                CockpitAccessibleSwitch(
                    title: L("Read Local Codex Session Usage"),
                    accessibilityLabel: L("Read local Codex session usage, unattributed"),
                    isOn: $preferences.codexHistoryEnabled
                )
                VStack(alignment: .leading, spacing: SymairaSpacing.xSmall) {
                    CockpitAccessibleSwitch(
                        title: L("Codex History Only"),
                        accessibilityLabel: L("Codex history only, skip Codex quota credentials and requests"),
                        isOn: $preferences.codexHistoryOnly
                )
                    Text(L("Only with Codex history enabled: skip Codex quota credentials and requests. Other providers are unchanged. Turning this off restores the existing Codex quota behavior."))
                        .symairaText(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .symairaCard()
                Text(L("Off by default. Reads local Codex session usage only when Codex is enabled. Local-machine data is unattributed, not your account bill. Recorded costs remain separate from frozen API-rate estimates."))
                    .symairaText(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: SymairaSpacing.small) {
                Text(L("Local Grok History"))
                    .symairaText(.sectionLabel)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: SymairaSpacing.small) {
                CockpitAccessibleSwitch(
                    title: L("Read Local Grok Session Usage"),
                    accessibilityLabel: L("Read local Grok session usage, unattributed"),
                    isOn: $preferences.grokHistoryEnabled
                )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .symairaCard()
                Text(L("Off by default. Reads local Grok session usage only when Grok is enabled. Local-machine data is unattributed, not your account bill. Recorded amounts only; no estimates."))
                    .symairaText(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: SymairaSpacing.small) {
                Text(L("Local OpenCode History"))
                    .symairaText(.sectionLabel)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: SymairaSpacing.small) {
                CockpitAccessibleSwitch(
                    title: L("Read Local OpenCode Session Usage"),
                    accessibilityLabel: L("Read local OpenCode session usage, unattributed"),
                    isOn: $preferences.opencodeHistoryEnabled
                )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .symairaCard()
                Text(L("Off by default. Reads local OpenCode session usage only when OpenCode is enabled. Local-machine data is unattributed, not your account bill. Recorded amounts only; no estimates."))
                    .symairaText(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
