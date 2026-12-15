import Foundation

/// Localization of English text the Rust agent sends (#474).
///
/// The agent carries English sentences for the CLI, MCP and older clients. Next
/// to the sentences it sends stable codes and ordered arguments; this type maps
/// a known code to `L(...)` with those arguments and falls back to the English
/// sentence when the code is unknown or absent. Protocol values and identifiers
/// are never localized.
public enum AgentText {
    /// A code and its ordered arguments as sent in an agent payload.
    public struct Coding: Equatable, Sendable {
        public let code: String
        public let args: [AgentJSON]

        public init(code: String?, args: [AgentJSON] = []) {
            self.code = code ?? ""
            self.args = args
        }

        public init?(code: AgentJSON?, args: AgentJSON?) {
            guard let code = code?.stringValue, !code.isEmpty else { return nil }
            self.code = code
            self.args = args?.arrayValue ?? []
        }
    }

    /// A code attached to a JSON object under `<prefix>_code` / `<prefix>_args`.
    public static func coding(in object: AgentJSON?, prefix: String = "message") -> Coding? {
        Coding(code: object?["\(prefix)_code"], args: object?["\(prefix)_args"])
    }

    /// Resolves a coding to its localized sentence, or returns `fallback`
    /// (the agent's English text) when the code is unknown or absent.
    public static func resolved(_ coding: Coding?, fallback: String) -> String {
        guard let coding, let localized = localized(coding) else { return fallback }
        return localized
    }

    /// Resolves an error payload (`message`, with an optional `data.code`/`data.args`).
    public static func error(message: String, data: AgentJSON?) -> String {
        resolved(coding(in: data), fallback: message)
    }

    /// Resolves a plan item detail (`detail` with `detail_code`/`detail_args`).
    public static func planDetail(detail: String?, code: AgentJSON?, args: AgentJSON?) -> String? {
        guard let detail else { return nil }
        return resolved(Coding(code: code, args: args), fallback: detail)
    }

    private static func string(_ args: [AgentJSON], _ index: Int) -> String {
        guard index < args.count else { return "" }
        switch args[index] {
        case .string(let value): return value
        case .number(let value):
            return value == value.rounded() ? String(Int(value)) : String(value)
        case .bool(let value): return value ? "true" : "false"
        default: return args[index].stringValue ?? ""
        }
    }

    private static func integer(_ args: [AgentJSON], _ index: Int) -> Int {
        guard index < args.count else { return 0 }
        switch args[index] {
        case .number(let value): return Int(value)
        case .string(let value): return Int(value) ?? 0
        default: return args[index].intValue ?? 0
        }
    }

    /// Maps a known code to localized text. Returns `nil` for unknown codes.
    public static func localized(_ coding: Coding) -> String? {
        let a = coding.args
        let s0 = { string(a, 0) }
        let s1 = { string(a, 1) }
        let s2 = { string(a, 2) }
        let d0 = { integer(a, 0) }
        let d1 = { integer(a, 1) }
        switch coding.code {
        // Plans and their items
        case "plan.unknown": return L("Unknown plan %@.", s0())
        case "plan.already_confirmed": return L("Plan %@ was already confirmed.", s0())
        case "plan.expired": return L("Plan %@ expired; create a new plan.", s0())
        case "plan.digest_mismatch": return L("Plan %@ does not match its digest.", s0())
        case "plan.item.invalid": return L("Plan item without action or target.")
        case "plan.id.failed": return L("No randomness for plan id: %@.", s0())
        case "plan.item.no_handler": return L("No handler for action %@.", s0())
        case "plan.item.missing_field": return L("Plan item is missing %@.", s0())
        case "plan.item.not_audio": return L("Not an audio plan item: %@.", s0())
        case "fs.outside_root": return L("Target is outside its root.")
        case "fs.parent_changed": return L("Parent directory changed.")
        case "fs.changed": return L("Changed since the plan was made.")
        case "fs.no_longer_exists": return L("No longer exists.")
        case "fs.keep_changed": return L("The copy to keep changed or is gone.")
        case "fs.app_running": return L("The app is running.")
        case "fs.needs_helper": return L("Owned by another user; needs the privileged helper.")
        case "fs.still_exists": return L("Reported done but the path still exists.")
        case "fs.cannot_verify": return L("Reported done but cannot verify: %@.", s0())
        case "fs.failed_but_gone": return L("Failed (%@) but the path is gone.", s0())
        case "write.changed": return L("The fans or the charge limit changed since the plan was made.")
        case "fan.readback_mismatch": return L("The write returned, but the fans do not read back as asked.")
        case "command.no_longer_risky": return L("The command is unknown or no longer risky.")
        case "ai_usage.claim.invalid_ends_at": return L("Plan item with an invalid ends_at.")
        case "ai_usage.claim.invalid_identity": return L("Plan item with an invalid claim identity.")
        case "ai_usage.claim.changed": return L("The reset grant, login or limit family changed since the plan was made.")
        case "kill.changed": return L("PID %@ now belongs to another process (%@).", s0(), s1())
        case "kill.not_running": return L("No longer running.")
        case "kill.not_permitted": return L("Not permitted: %@.", s0())
        case "item.cannot_verify": return L("Cannot verify: %@.", s0())

        // Fan and charge writes
        case "fan.smc_unavailable": return L("SMC not available — fan control requires a real Mac.")
        case "fan.no_fans": return L("SMC reports no fans; fan control is unavailable.")
        case "fan.mode_rejected": return L("SMC rejected manual mode for fan %@; run with sudo.", s0())
        case "fan.target_rejected": return L("SMC rejected target RPM for fan %@.", s0())
        case "fan.restore_failed": return L("SMC rejected %@ while returning the fans to firmware control; they may still be forced.", s0())
        case "fan.restore_needs_root": return L("Returning the fans to firmware control needs root (SMC rejected %@); run with sudo.", s0())
        case "fan.thermal_emergency": return L("Thermal emergency at %@°C; refusing write.", s0())
        case "fan.max_rpm_unavailable": return L("SMC did not report maximum RPM for fan %@.", s0())
        case "charge.no_macos_limit": return L("No macOS charge limit.")
        case "charge.ac_required": return L("Charge limit requires AC power and SMC write access.")
        case "charge.unsupported": return L("This Mac's firmware has no charge-limit SMC key and macOS offers no charge limit either.")
        case "charge.smc_unreachable": return L("The SMC is not reachable and the macOS charge limit is not available.")
        case "charge.not_applied": return L("Charge limit not applied.")
        case "charge.below_macos_min": return L("The macOS charge limit offers %@; %@ is below that.", s0(), s1())
        case "charge.readback_stop": return L("Charging was asked to stop at %@%%, but the SMC reads back inhibit = %@.", s0(), s1())
        case "charge.readback_resume": return L("Charging was asked to resume, but the SMC reads back inhibit = %@.", s0())
        case "charge.readback_set": return L("The macOS charge limit was set to %@%%, but reads back enabled = %@, limit = %@.", s0(), s1(), s2())
        case "charge.readback_clear": return L("The macOS charge limit was switched off, but reads back enabled = %@.", s0())
        case "charge.inhibit_write_failed": return L("The charge limit could not be set.")
        case "charge.allow_write_failed": return L("Charging could not be resumed.")

        // Processes
        case "kill.pid_range": return L("PID must be 2 or greater.")
        case "kill.self": return L("Refusing to end symcockpit itself.")
        case "kill.no_process": return L("No process with ID %@.", s0())
        case "kill.other_user": return L("%@ (PID %@) belongs to another user.", s0(), s1())
        case "storage.health.no_device": return L("No SMART-capable NVMe device found.")
        case "storage.uninstall.system_app": return L("%@ is a system app.", s0())
        case "storage.uninstall.running": return L("%@ is running; quit it first.", s0())
        case "vault.not_installed": return L("symvault is not installed.")
        case "vault.timed_out": return L("symvault timed out.")
        case "vault.failed": return L("symvault %@ failed: %@.", s0(), s1())

        // AI usage
        case "ai_usage.unavailable": return L("AI usage unavailable.")
        case "ai_usage.not_reported": return L("AI usage unavailable. symbrain did not report this provider; it may need an update.")
        case "ai_usage.not_configured": return L("Not configured.")
        case "ai_usage.last_refresh_failed": return L("Last refresh failed.")
        case "ai_usage.symbrain_missing": return L("symbrain is not installed.")
        case "ai_usage.symbrain_failed": return L("symbrain usage failed.")
        case "ai_usage.symbrain_empty": return L("symbrain usage returned no output.")
        case "ai_usage.symbrain_bad_json": return L("symbrain usage returned invalid JSON.")
        case "ai_usage.symbrain_schema": return L("symbrain usage returned an unsupported schema version.")
        case "ai_usage.symbrain_too_old": return L("Installed symbrain is too old for provider-specific refresh; update symbrain.")
        case "ai_usage.claim_invalid_value": return L("symbrain usage returned an invalid claim-reset value.")
        case "ai_usage.symbrain_invalid_value": return L("symbrain usage returned an invalid %@ value.", s0())

        // Other area errors
        case "display.none": return L("No built-in display detected.")
        case "display.brightness_not_finite": return L("Brightness is not a finite number.")
        case "audio.volume_range": return L("Volume must be between 0 and 1.")
        case "audio.per_app_unavailable": return L("Per-app volume is not available on this system.")
        case "audio.per_app_needs_taps": return L("Per-app volume needs process taps (macOS 14.2 or later).")
        case "audio.device_problem": return L("Audio device problem: %@.", s0())
        case "bluetooth.permission": return L("Bluetooth access was not granted.")
        case "permission.root": return L("Needs root.")
        case "bluetooth.subscription": return L("This connection cannot keep a subscription.")
        case "value.not_finite": return L("Value must be finite.")

        // Drive health checks and changes
        case "health.check.critical_warning_good": return L("No critical warning bit set.")
        case "health.check.critical_warning_critical": return L("Critical warning bits %@ include a critical bit (spare, reliability, read-only or volatile backup).", s0())
        case "health.check.critical_warning_warning": return L("Critical warning bits %@: temperature or an unlisted bit.", s0())
        case "health.check.available_spare": return L("Available spare %d %% against threshold %d %%.", d0(), d1())
        case "health.check.percentage_used": return L("%d %% of the rated endurance used.", d0())
        case "health.check.media_errors_rose": return L("Media errors rose from %d to %d.", d0(), d1())
        case "health.check.media_errors_some": return L("%d media errors, none new since the last measurement.", d0())
        case "health.check.media_errors_none": return L("No media errors.")
        case "health.check.temperature_none": return L("Temperature not reported.")
        case "health.check.temperature": return L("%@ °C", s0())
        case "health.change.grade": return L("Overall grade went from %@ to %@.", s0(), s1())
        case "health.change.critical_warning": return L("New critical warning bits %@.", s0())
        case "health.change.available_spare": return L("Available spare fell from %d %% to %d %%.", d0(), d1())
        case "health.change.media_errors": return L("Media errors rose from %d to %d.", d0(), d1())

        // Notes (shared with CLI/MCP output as English)
        case "note.sensors.smc_unavailable": return L("SMC unavailable — detailed die temperatures and fan RPM cannot be read. This happens on a VM, and on macOS builds that no longer let unprivileged processes talk to the AppleSMC driver.")
        case "note.sensors.no_enumeration": return L("SMC connected but index-based key enumeration is unavailable — temperatures come from the built-in candidate table without host key verification.")
        case "note.sensors.no_temperatures": return L("SMC connected but no temperature sensors returned data. Your Mac may use keys not yet in the probe list.")
        case "note.sensors.no_fans": return L("No fans detected (fanless Mac or SMC returned fan count 0).")
        case "note.battery.no_node": return L("No AppleSmartBattery node — likely a desktop Mac.")
        case "note.battery.read_failed": return L("Failed to read AppleSmartBattery properties.")
        case "note.battery.raw_keys": return L("Read from raw AppleSmartBattery keys; interpretation can vary by Mac model.")
        case "note.battery.no_charge_limit_key": return L("Charge-limit SMC key not detected on this Mac.")
        case "note.displays.none": return L("No displays reported — symtune must run inside a logged-in GUI session.")
        case "note.displays.edr": return L("potential_edr_headroom > 1.0 means extended (>100%) brightness is possible on that display.")
        case "note.metrics.cpu_needs_two_samples": return L("CPU percentages need a second sample; only memory is ranked so far.")
        case "note.processes.gpu_measuring": return L("Measuring — GPU percentages need a second sample; none is shown yet.")
        case "note.processes.gpu_no_app_usage": return L("The IORegistry exposes no per-process GPU usage (AppUsage) on this Mac.")
        case "note.processes.gpu_needs_root": return L("The GPU usage source needs root.")
        case "note.processes.gpu_no_powermetrics": return L("powermetrics is not available.")
        case "note.processes.other_user": return L("%d processes are owned by another user (usually root) and are not readable without elevation.", d0())

        default: return nil
        }
    }

    // MARK: - Known English sentences

    /// Localizes agent-vocabulary English sentences that the Swift side generates
    /// itself (for example AIUsageService's own fallbacks). Unknown text stays as is.
    public static func localizedEnglish(_ text: String) -> String? {
        switch text {
        case "AI usage unavailable.": return L("AI usage unavailable.")
        case "AI usage unavailable. symbrain did not report this provider; it may need an update.":
            return L("AI usage unavailable. symbrain did not report this provider; it may need an update.")
        case "not configured": return L("Not configured.")
        case "Last refresh failed": return L("Last refresh failed.")
        case "symbrain is not installed": return L("symbrain is not installed.")
        case "symbrain usage failed": return L("symbrain usage failed.")
        case "symbrain usage returned no output": return L("symbrain usage returned no output.")
        case "symbrain usage returned invalid JSON": return L("symbrain usage returned invalid JSON.")
        case "symbrain usage returned an unsupported schema version":
            return L("symbrain usage returned an unsupported schema version.")
        case "symbrain usage returned an invalid claim-reset value":
            return L("symbrain usage returned an invalid claim-reset value.")
        default: return nil
        }
    }

    // MARK: - Storage vocabulary

    /// Cleanup category title by stable id (`storage.clean`), else the agent's title.
    public static func cleanTitle(id: String, fallback: String) -> String {
        switch id {
        case "user_caches": return L("User caches")
        case "user_logs": return L("User logs")
        case "xcode_derived_data": return L("Xcode DerivedData")
        case "empty_trash": return L("Empty the Trash")
        default: return fallback
        }
    }

    /// Cleanup category reason by stable id (`storage.clean`), else the agent's reason.
    public static func cleanReason(id: String, fallback: String) -> String {
        switch id {
        case "user_caches":
            return L("Apps rebuild their caches on demand. Apple's own caches (com.apple.*) are left alone.")
        case "user_logs":
            return L("Log and crash report files; nothing reads them back.")
        case "xcode_derived_data":
            return L("Build products and indexes that Xcode regenerates on the next build.")
        case "empty_trash":
            return L("Removes what is already in the Trash for good. Never part of the default selection.")
        default: return fallback
        }
    }

    /// Uninstall leftover category by stable id (`apps.uninstall`), else a
    /// humanized version of the id.
    public static func uninstallCategory(id: String) -> String {
        switch id {
        case "application": return L("Application")
        case "app_support": return L("App Support")
        case "cache": return L("Cache")
        case "preferences": return L("Preferences")
        case "saved_state": return L("Saved State")
        case "container": return L("Container")
        case "logs": return L("Logs")
        case "launch_agent": return L("Launch Agent")
        case "launch_daemon": return L("Launch Daemon")
        case "helper_tool": return L("Helper Tool")
        case "group_container": return L("Group Container")
        case "installed_file": return L("Installed File")
        case "documents": return L("Documents")
        case "name_match": return L("Name Match")
        default: return id.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    /// Uninstall exclusion reason by its stable English form, else the text as sent
    /// (file-system errors stay as they are).
    public static func uninstallReason(_ reason: String) -> String {
        if reason == "the selected app" { return L("The selected app") }
        if reason == "documents are never removed" { return L("Documents are never removed") }
        if reason == "iCloud documents are never removed" { return L("iCloud documents are never removed") }
        if reason == "matches only by name, not by bundle id" {
            return L("Matches only by name, not by bundle id")
        }
        if let bundle = reason.dropPrefix("bundle id ") {
            return L("Bundle id %@", bundle)
        }
        if let pkg = reason.dropPrefix("installer receipt ") {
            return L("Installer receipt %@", pkg)
        }
        return reason
    }
}

private extension String {
    func dropPrefix(_ prefix: String) -> String? {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil
    }
}
