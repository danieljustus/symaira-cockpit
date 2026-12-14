import Foundation
import SymCockpitCore

/// One HUD item, resolved to the strings the view draws.
///
/// The view never reaches into the model for an item's value, so the mapping
/// from "the user asked for the battery" to "82 %" exists once. That matters
/// more than it looks: the same item is drawn three ways — compact on a
/// shoulder, as a row in the card, and as a settings preview — and three call
/// sites formatting the same number independently is how they drift apart.
struct HUDItemValue: Identifiable, Equatable {
    let kind: HUDItemKind
    /// Long form, for the card: `Memory`.
    let title: String
    /// What the number or state actually is: `62 %`, `Awake`, `KW 37`.
    let value: String
    /// SF Symbol drawn beside it.
    let symbolName: String
    /// Whether this item is currently *doing* something, as opposed to merely
    /// reporting. Drives the accent: an idle fan profile is not worth gold.
    let isActive: Bool
    /// The state of the row's switch, for the items the card can change
    /// directly (keep awake, the vault). `nil`: a readout, no switch.
    var toggle: Bool?
    /// A switch whose action is still running; drawn disabled.
    var isBusy = false
    /// The value only restates the switch (`Awake` / `Sleep allowed`), so the
    /// card leaves it out and gives the width to the title; VoiceOver and the
    /// compact shoulders still read it.
    var valueRestatesSwitch = false

    var id: String { kind.rawValue }
}

/// Turning the view model into HUD items.
///
/// An item with nothing behind it is **dropped**, not drawn as a placeholder.
/// A HUD reading `RAM --` is worse than a HUD one readout shorter, and on a
/// narrow parked shoulder it is also indistinguishable from a bug.
@MainActor
enum HUDItemResolver {
    /// Resolve `kinds` against the model, skipping the ones with no data.
    static func values(
        for kinds: [HUDItemKind],
        model: TuneViewModel,
        now: Date = Date()
    ) -> [HUDItemValue] {
        kinds.compactMap { value(for: $0, model: model, now: now) }
    }

    static func value(
        for kind: HUDItemKind,
        model: TuneViewModel,
        now: Date = Date()
    ) -> HUDItemValue? {
        if let metric = kind.metric {
            // Absent from `metricRows` means the metric is not being monitored,
            // which is a decision the user already made in the menu-bar
            // switches. The HUD honours it rather than sampling behind its back.
            guard let row = model.metricRows.first(where: { $0.id == metric }) else { return nil }
            return HUDItemValue(
                kind: kind,
                title: row.title,
                value: row.current,
                symbolName: metric.statusItemSymbol,
                isActive: false
            )
        }

        switch kind {
        case .battery:
            guard let battery = model.battery,
                  battery.present,
                  let percent = battery.currentCapacityPercent
            else { return nil }
            return HUDItemValue(
                kind: kind,
                title: L("Battery"),
                value: "\(percent) %",
                symbolName: batterySymbol(percent: percent, charging: battery.charging == true),
                isActive: battery.charging == true
            )

        case .calendarWeek:
            return HUDItemValue(
                kind: kind,
                title: L("Calendar week"),
                value: CalendarWeekFormatting.text(for: now),
                symbolName: kind.symbolName,
                isActive: false
            )

        case .keepAwake:
            let active = model.keepAwake.active
            return HUDItemValue(
                kind: kind,
                title: L("Keep awake"),
                value: active ? L("Awake") : L("Sleep allowed"),
                symbolName: active ? "cup.and.saucer.fill" : "cup.and.saucer",
                isActive: active,
                toggle: active,
                valueRestatesSwitch: true
            )

        case .vault:
            // No `symvault` (or no answer yet): no row, rather than a switch
            // that cannot do anything.
            guard let vault = model.vault else { return nil }
            let value: String
            if model.vaultBusy {
                value = vault.unlocked ? L("Locking…") : L("Touch ID…")
            } else if vault.unlocked {
                value = vault.remainingText ?? L("Unlocked")
            } else {
                value = model.vaultFailure == nil ? L("Locked") : L("Unlock failed")
            }
            return HUDItemValue(
                kind: kind,
                title: L("Vault"),
                value: value,
                symbolName: vault.unlocked ? "lock.open.fill" : "lock.fill",
                isActive: vault.unlocked,
                toggle: vault.unlocked,
                isBusy: model.vaultBusy
            )

        case .fanProfile:
            let selected = model.fanProfile != .system
            // A profile with no privileged governor behind it is a selection,
            // not a state the fans are in, and the readout says so rather than
            // claiming a curve that is not being enforced.
            let suffix = selected && !model.fanGovernorRunning ? L(" (idle)") : ""
            return HUDItemValue(
                kind: kind,
                title: L("Fan profile"),
                value: model.fanProfile.displayName + suffix,
                symbolName: kind.symbolName,
                isActive: selected && model.fanGovernorRunning
            )

        default:
            return nil
        }
    }

    /// The battery glyph for a level, so the icon carries the reading too — on
    /// a shoulder that is a good deal of information for no extra width.
    private static func batterySymbol(percent: Int, charging: Bool) -> String {
        if charging { return "battery.100.bolt" }
        switch percent {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }
}
