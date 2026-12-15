//! Stable machine codes for English agent text (issue #474).
//!
//! The agent keeps sending its English sentences for the CLI, MCP and older
//! clients. Next to them it now carries a code and ordered arguments so the
//! GUI can localize them (`AgentText` in SymCockpitCore) and fall back to the
//! sentence when a code is unknown. Additive only: the English text and its
//! shape snapshots do not change.

use serde_json::{Value, json};

use crate::Error;

/// A stable code plus the ordered arguments to format its localized text.
/// Arguments are JSON numbers (for `%d`) or strings (for `%@`).
#[derive(Clone, Debug, PartialEq)]
pub struct MessageCode {
    pub code: &'static str,
    pub args: Vec<Value>,
}

impl MessageCode {
    fn new(code: &'static str) -> Self {
        Self {
            code,
            args: Vec::new(),
        }
    }

    fn arg(mut self, value: impl Into<Value>) -> Self {
        self.args.push(value.into());
        self
    }

    /// Inserts `code` and `args` (only when non-empty) into an object under a
    /// prefix: `prefix_code` always, `prefix_args` only when arguments exist.
    pub fn write_into(&self, object: &mut serde_json::Map<String, Value>, prefix: &str) {
        object.insert(
            format!("{prefix}_code"),
            Value::String(self.code.to_owned()),
        );
        if !self.args.is_empty() {
            object.insert(format!("{prefix}_args"), Value::Array(self.args.clone()));
        }
    }

    /// Inserts `code` and, when non-empty, `args` (unprefixed keys).
    pub fn write_into_plain(&self, object: &mut serde_json::Map<String, Value>) {
        object.insert("code".into(), Value::String(self.code.to_owned()));
        if !self.args.is_empty() {
            object.insert("args".into(), Value::Array(self.args.clone()));
        }
    }
}

fn text(v: &str) -> Value {
    Value::String(v.to_owned())
}

fn between<'a>(text: &'a str, start: &str, end: &str) -> Option<&'a str> {
    text.strip_prefix(start)?.strip_suffix(end)
}

/// Code for a command error (`Error`'s displayed form, prefix included).
pub fn error_code(error: &Error) -> Option<MessageCode> {
    message_code(&error.to_string())
}

/// Code for any known agent sentence (error message, plan detail, note, check).
pub fn message_code(message: &str) -> Option<MessageCode> {
    // ---- plans and their items -------------------------------------------
    if let Some(id) = message.strip_prefix("unknown plan ") {
        return Some(MessageCode::new("plan.unknown").arg(text(id)));
    }
    if let Some(id) = between(message, "plan ", " was already confirmed") {
        return Some(MessageCode::new("plan.already_confirmed").arg(text(id)));
    }
    if let Some(id) = between(message, "plan ", " expired; create a new plan") {
        return Some(MessageCode::new("plan.expired").arg(text(id)));
    }
    if let Some(id) = between(message, "plan ", " does not match its digest") {
        return Some(MessageCode::new("plan.digest_mismatch").arg(text(id)));
    }
    if message == "plan item without action or target" {
        return Some(MessageCode::new("plan.item.invalid"));
    }
    if let Some(err) = message.strip_prefix("no randomness for plan id: ") {
        return Some(MessageCode::new("plan.id.failed").arg(text(err)));
    }
    if let Some(kind) = message.strip_prefix("no handler for action ") {
        return Some(MessageCode::new("plan.item.no_handler").arg(text(kind)));
    }
    if let Some(key) = message
        .strip_prefix("plan item without ")
        .or_else(|| message.strip_prefix("plan item lacks "))
    {
        return Some(MessageCode::new("plan.item.missing_field").arg(text(key)));
    }
    if let Some(other) = message.strip_prefix("not an audio plan item: ") {
        return Some(MessageCode::new("plan.item.not_audio").arg(text(other)));
    }
    if message == "target is outside its root" {
        return Some(MessageCode::new("fs.outside_root"));
    }
    if message == "parent directory changed" {
        return Some(MessageCode::new("fs.parent_changed"));
    }
    if message == "changed since the plan was made" {
        return Some(MessageCode::new("fs.changed"));
    }
    if message == "no longer exists" {
        return Some(MessageCode::new("fs.no_longer_exists"));
    }
    if message == "the copy to keep changed or is gone" {
        return Some(MessageCode::new("fs.keep_changed"));
    }
    if message == "the app is running" {
        return Some(MessageCode::new("fs.app_running"));
    }
    if message == "owned by another user; needs the privileged helper" {
        return Some(MessageCode::new("fs.needs_helper"));
    }
    if message == "reported done but the path still exists" {
        return Some(MessageCode::new("fs.still_exists"));
    }
    if let Some(err) = message.strip_prefix("reported done but cannot verify: ") {
        return Some(MessageCode::new("fs.cannot_verify").arg(text(err)));
    }
    if let Some(inner) = between(message, "failed (", ") but the path is gone") {
        return Some(MessageCode::new("fs.failed_but_gone").arg(text(inner)));
    }
    if message == "the fans or the charge limit changed since the plan was made" {
        return Some(MessageCode::new("write.changed"));
    }
    if message == "the write returned, but the fans do not read back as asked" {
        return Some(MessageCode::new("fan.readback_mismatch"));
    }
    if message == "the command is unknown or no longer risky" {
        return Some(MessageCode::new("command.no_longer_risky"));
    }
    if message == "plan item with an invalid ends_at" {
        return Some(MessageCode::new("ai_usage.claim.invalid_ends_at"));
    }
    if message == "plan item with an invalid claim identity" {
        return Some(MessageCode::new("ai_usage.claim.invalid_identity"));
    }
    if message == "the reset grant, login or limit family changed since the plan was made" {
        return Some(MessageCode::new("ai_usage.claim.changed"));
    }
    if let Some(rest) = message.strip_prefix("pid ")
        && let Some((pid, rest)) = rest.split_once(" now belongs to another process (")
        && let Some(name) = rest.strip_suffix(')')
    {
        return Some(
            MessageCode::new("kill.changed")
                .arg(text(pid))
                .arg(text(name)),
        );
    }
    if message == "no longer running" {
        return Some(MessageCode::new("kill.not_running"));
    }
    if let Some(why) = message.strip_prefix("not permitted: ") {
        return Some(MessageCode::new("kill.not_permitted").arg(text(why)));
    }
    if let Some(err) = message.strip_prefix("cannot verify: ") {
        return Some(MessageCode::new("item.cannot_verify").arg(text(err)));
    }

    // ---- fan / charge writes ---------------------------------------------
    if message == "permission error: SMC not available — fan control requires a real Mac" {
        return Some(MessageCode::new("fan.smc_unavailable"));
    }
    if message == "unsupported: SMC reports no fans; fan control is unavailable" {
        return Some(MessageCode::new("fan.no_fans"));
    }
    if let Some(rest) = message.strip_prefix("permission error: SMC rejected manual mode for fan ")
        && let Some(i) = rest.strip_suffix("; run with sudo")
    {
        return Some(MessageCode::new("fan.mode_rejected").arg(text(i)));
    }
    if let Some(i) = between(
        message,
        "permission error: SMC rejected target RPM for fan ",
        "",
    ) {
        return Some(MessageCode::new("fan.target_rejected").arg(text(i)));
    }
    if let Some(rest) = message.strip_prefix("SMC rejected ")
        && let Some(key) = rest
            .strip_suffix(" while returning the fans to firmware control; they may still be forced")
    {
        return Some(MessageCode::new("fan.restore_failed").arg(text(key)));
    }
    if let Some(rest) = message.strip_prefix(
        "permission error: returning the fans to firmware control needs root (SMC rejected ",
    ) && let Some(key) = rest.strip_suffix("); run with sudo")
    {
        return Some(MessageCode::new("fan.restore_needs_root").arg(text(key)));
    }
    if let Some(rest) = message.strip_prefix("permission error: thermal emergency at ")
        && let Some(c) = rest.strip_suffix("°C; refusing write")
    {
        return Some(MessageCode::new("fan.thermal_emergency").arg(text(c)));
    }
    if let Some(i) = message.strip_prefix("unsupported: SMC did not report maximum RPM for fan ") {
        return Some(MessageCode::new("fan.max_rpm_unavailable").arg(text(i)));
    }
    if message == "unsupported: no macOS charge limit" {
        return Some(MessageCode::new("charge.no_macos_limit"));
    }
    if message == "permission error: charge limit requires AC power and SMC write access" {
        return Some(MessageCode::new("charge.ac_required"));
    }
    if message.starts_with("unsupported: this Mac's firmware has no charge-limit SMC key") {
        return Some(MessageCode::new("charge.unsupported"));
    }
    if message
        == "unsupported: the SMC is not reachable and the macOS charge limit is not available"
    {
        return Some(MessageCode::new("charge.smc_unreachable"));
    }
    if message == "charge limit not applied" {
        return Some(MessageCode::new("charge.not_applied"));
    }
    if let Some(rest) = message.strip_prefix("the macOS charge limit offers ")
        && let Some((range, rest)) = rest.split_once("; ")
        && let Some(clamped) = rest.strip_suffix("% is below that")
    {
        return Some(
            MessageCode::new("charge.below_macos_min")
                .arg(text(range))
                .arg(text(clamped)),
        );
    }
    if let Some(rest) = message.strip_prefix("charging was asked to stop at ")
        && let Some((clamped, rest)) = rest.split_once("%, but the SMC reads back inhibit = ")
    {
        return Some(
            MessageCode::new("charge.readback_stop")
                .arg(text(clamped))
                .arg(text(rest)),
        );
    }
    if let Some(other) =
        message.strip_prefix("charging was asked to resume, but the SMC reads back inhibit = ")
    {
        return Some(MessageCode::new("charge.readback_resume").arg(text(other)));
    }
    if let Some(rest) = message.strip_prefix("the macOS charge limit was set to ")
        && let Some((clamped, rest)) = rest.split_once("%, but reads back enabled = ")
        && let Some((enabled, limit)) = rest.split_once(", limit = ")
    {
        return Some(
            MessageCode::new("charge.readback_set")
                .arg(text(clamped))
                .arg(text(enabled))
                .arg(text(limit)),
        );
    }
    if let Some(other) =
        message.strip_prefix("the macOS charge limit was switched off, but reads back enabled = ")
    {
        return Some(MessageCode::new("charge.readback_clear").arg(text(other)));
    }
    if message.contains("SymCockpitCore.ChargeLimitError error 2") {
        return Some(MessageCode::new("charge.inhibit_write_failed"));
    }
    if message.contains("SymCockpitCore.ChargeLimitError error 3") {
        return Some(MessageCode::new("charge.allow_write_failed"));
    }

    // ---- kill errors ------------------------------------------------------
    if message == "pid must be 2 or greater" {
        return Some(MessageCode::new("kill.pid_range"));
    }
    if message == "refusing to end symcockpit itself" {
        return Some(MessageCode::new("kill.self"));
    }
    if let Some(pid) = message.strip_prefix("no process with id ") {
        return Some(MessageCode::new("kill.no_process").arg(text(pid)));
    }
    if let Some(rest) = message.strip_prefix("permission error: ")
        && let Some((name, pid)) = rest.split_once(" (pid ")
        && let Some(pid) = pid.strip_suffix(") belongs to another user")
        && message.ends_with("belongs to another user")
    {
        return Some(
            MessageCode::new("kill.other_user")
                .arg(text(name))
                .arg(text(pid)),
        );
    }

    // ---- storage ----------------------------------------------------------
    if message == "unsupported: no SMART-capable NVMe device found" {
        return Some(MessageCode::new("storage.health.no_device"));
    }
    if let Some(name) = message.strip_suffix(" is a system app") {
        return Some(MessageCode::new("storage.uninstall.system_app").arg(text(name)));
    }
    if let Some(name) = message.strip_suffix(" is running; quit it first") {
        return Some(MessageCode::new("storage.uninstall.running").arg(text(name)));
    }
    if message == "symvault is not installed" {
        return Some(MessageCode::new("vault.not_installed"));
    }
    if message.ends_with(" timed out") && message.starts_with("symvault ") {
        return Some(MessageCode::new("vault.timed_out"));
    }
    if let Some(reason) = message.strip_prefix("symvault ")
        && let Some((verb, rest)) = reason.split_once(" failed: ")
    {
        return Some(
            MessageCode::new("vault.failed")
                .arg(text(verb))
                .arg(text(rest)),
        );
    }

    // ---- AI usage ---------------------------------------------------------
    if message == "AI usage unavailable." {
        return Some(MessageCode::new("ai_usage.unavailable"));
    }
    if message
        == "AI usage unavailable. symbrain did not report this provider; it may need an update."
    {
        return Some(MessageCode::new("ai_usage.not_reported"));
    }
    if message == "not configured" {
        return Some(MessageCode::new("ai_usage.not_configured"));
    }
    if message == "Last refresh failed" {
        return Some(MessageCode::new("ai_usage.last_refresh_failed"));
    }
    if message == "symbrain is not installed" {
        return Some(MessageCode::new("ai_usage.symbrain_missing"));
    }
    if message == "symbrain usage failed" || message.starts_with("symbrain usage failed") {
        return Some(MessageCode::new("ai_usage.symbrain_failed"));
    }
    if message == "symbrain usage returned no output" {
        return Some(MessageCode::new("ai_usage.symbrain_empty"));
    }
    if message == "symbrain usage returned invalid JSON" {
        return Some(MessageCode::new("ai_usage.symbrain_bad_json"));
    }
    if message == "symbrain usage returned an unsupported schema version" {
        return Some(MessageCode::new("ai_usage.symbrain_schema"));
    }
    if message.starts_with("Installed symbrain is too old for provider-specific refresh") {
        return Some(MessageCode::new("ai_usage.symbrain_too_old"));
    }
    if message == "symbrain usage returned an invalid claim-reset value" {
        return Some(MessageCode::new("ai_usage.claim_invalid_value"));
    }
    if let Some(field) = message
        .strip_prefix("symbrain usage returned an invalid ")
        .and_then(|rest| rest.strip_suffix(" value"))
    {
        return Some(MessageCode::new("ai_usage.symbrain_invalid_value").arg(text(field)));
    }

    // ---- other area errors the GUI can show ------------------------------
    if message == "unsupported: No built-in display detected." {
        return Some(MessageCode::new("display.none"));
    }
    if message == "brightness is not a finite number" {
        return Some(MessageCode::new("display.brightness_not_finite"));
    }
    if message == "volume must be between 0 and 1" {
        return Some(MessageCode::new("audio.volume_range"));
    }
    if message == "per-app volume is not available on this system" {
        return Some(MessageCode::new("audio.per_app_unavailable"));
    }
    if message == "per-app volume needs process taps (macOS 14.2 or later)" {
        return Some(MessageCode::new("audio.per_app_needs_taps"));
    }
    if message == "permission error: Bluetooth access was not granted" {
        return Some(MessageCode::new("bluetooth.permission"));
    }
    if message == "permission error: needs root" {
        return Some(MessageCode::new("permission.root"));
    }
    if message == "unsupported: this connection cannot keep a subscription" {
        return Some(MessageCode::new("bluetooth.subscription"));
    }
    if let Some(rest) = message.strip_prefix("unsupported: ")
        && rest.starts_with("the audio device ")
    {
        return Some(MessageCode::new("audio.device_problem").arg(text(rest)));
    }
    if message == "Value must be finite." {
        return Some(MessageCode::new("value.not_finite"));
    }

    None
}

/// Code for one drive-health check message (`storage.health` checks).
pub fn health_check_code(message: &str) -> Option<MessageCode> {
    if message == "no critical warning bit set" {
        return Some(MessageCode::new("health.check.critical_warning_good"));
    }
    if let Some(bits) = between(
        message,
        "critical warning bits ",
        " include a critical bit (spare, reliability, read-only or volatile backup)",
    ) {
        return Some(MessageCode::new("health.check.critical_warning_critical").arg(text(bits)));
    }
    if let Some(bits) = between(
        message,
        "critical warning bits ",
        ": temperature or an unlisted bit",
    ) {
        return Some(MessageCode::new("health.check.critical_warning_warning").arg(text(bits)));
    }
    if let Some(rest) = message.strip_prefix("available spare ")
        && let Some((spare, threshold)) = rest.split_once(" % against threshold ")
        && let Some(threshold) = threshold.strip_suffix(" %")
    {
        return Some(
            MessageCode::new("health.check.available_spare")
                .arg(text(spare))
                .arg(text(threshold)),
        );
    }
    if let Some(used) = message.strip_suffix(" % of the rated endurance used")
        && !used.is_empty()
    {
        return Some(MessageCode::new("health.check.percentage_used").arg(text(used)));
    }
    if let Some(rest) = message.strip_prefix("media errors rose from ")
        && let Some((before, after)) = rest.split_once(" to ")
    {
        return Some(
            MessageCode::new("health.check.media_errors_rose")
                .arg(text(before))
                .arg(text(after)),
        );
    }
    if let Some((errors, tail)) =
        message.split_once(" media errors, none new since the last measurement")
        && tail.is_empty()
    {
        return Some(MessageCode::new("health.check.media_errors_some").arg(text(errors)));
    }
    if message == "no media errors" {
        return Some(MessageCode::new("health.check.media_errors_none"));
    }
    if message == "temperature not reported" {
        return Some(MessageCode::new("health.check.temperature_none"));
    }
    if let Some(c) = message.strip_suffix(" °C")
        && !c.is_empty()
    {
        return Some(MessageCode::new("health.check.temperature").arg(text(c)));
    }
    None
}

/// Code for one recorded drive-health change (`sample.changes[]`).
pub fn health_change_code(message: &str) -> Option<MessageCode> {
    if let Some(rest) = message.strip_prefix("overall grade went from ")
        && let Some((before, after)) = rest.split_once(" to ")
    {
        return Some(
            MessageCode::new("health.change.grade")
                .arg(text(before))
                .arg(text(after)),
        );
    }
    if let Some(bits) = message.strip_prefix("new critical warning bits ") {
        return Some(MessageCode::new("health.change.critical_warning").arg(text(bits)));
    }
    if let Some(rest) = message.strip_prefix("available spare fell from ")
        && let Some((before, after)) = rest.strip_suffix(" %").and_then(|r| r.split_once(" % to "))
    {
        return Some(
            MessageCode::new("health.change.available_spare")
                .arg(text(before))
                .arg(text(after)),
        );
    }
    if let Some(rest) = message.strip_prefix("media errors rose from ")
        && let Some((before, after)) = rest.split_once(" to ")
    {
        return Some(
            MessageCode::new("health.change.media_errors")
                .arg(text(before))
                .arg(text(after)),
        );
    }
    None
}

/// Code for an English note sentence (sensors, battery, displays, metrics, processes).
pub fn note_code(note: &str) -> Option<MessageCode> {
    if note.starts_with("SMC unavailable — detailed die temperatures") {
        return Some(MessageCode::new("note.sensors.smc_unavailable"));
    }
    if note.starts_with("SMC connected but index-based key enumeration is unavailable") {
        return Some(MessageCode::new("note.sensors.no_enumeration"));
    }
    if note.starts_with("SMC connected but no temperature sensors returned data") {
        return Some(MessageCode::new("note.sensors.no_temperatures"));
    }
    if note.starts_with("No fans detected (fanless Mac or SMC returned fan count 0)") {
        return Some(MessageCode::new("note.sensors.no_fans"));
    }
    if note == "No AppleSmartBattery node — likely a desktop Mac." {
        return Some(MessageCode::new("note.battery.no_node"));
    }
    if note == "Failed to read AppleSmartBattery properties." {
        return Some(MessageCode::new("note.battery.read_failed"));
    }
    if note == "Read from raw AppleSmartBattery keys; interpretation can vary by Mac model." {
        return Some(MessageCode::new("note.battery.raw_keys"));
    }
    if note == "Charge-limit SMC key not detected on this Mac." {
        return Some(MessageCode::new("note.battery.no_charge_limit_key"));
    }
    if note.starts_with("No displays reported") {
        return Some(MessageCode::new("note.displays.none"));
    }
    if note.starts_with("potential_edr_headroom > 1.0") {
        return Some(MessageCode::new("note.displays.edr"));
    }
    if note == "CPU percentages need a second sample; only memory is ranked so far." {
        return Some(MessageCode::new("note.metrics.cpu_needs_two_samples"));
    }
    if note == "Measuring — GPU percentages need a second sample; none is shown yet." {
        return Some(MessageCode::new("note.processes.gpu_measuring"));
    }
    if note == "The IORegistry exposes no per-process GPU usage (AppUsage) on this Mac." {
        return Some(MessageCode::new("note.processes.gpu_no_app_usage"));
    }
    if note.starts_with("The GPU usage source needs root") {
        return Some(MessageCode::new("note.processes.gpu_needs_root"));
    }
    if note.starts_with("powermetrics is not available") {
        return Some(MessageCode::new("note.processes.gpu_no_powermetrics"));
    }
    if let Some((count, tail)) =
        note.split_once(" processes are owned by another user (usually root) and are not readable without elevation.")
        && tail.is_empty() {
            return Some(MessageCode::new("note.processes.other_user").arg(text(count)));
        }
    None
}

/// Adds `note_codes` (aligned with `notes`) to a JSON report object when it
/// has notes. Existing fields stay byte-identical.
pub fn annotate_notes(value: &mut Value) {
    let Some(object) = value.as_object_mut() else {
        return;
    };
    let Some(notes) = object.get("notes").and_then(Value::as_array) else {
        return;
    };
    let codes: Vec<Value> = notes
        .iter()
        .map(|note| {
            let note = note.as_str().unwrap_or_default();
            match note_code(note) {
                Some(code) => code_json(&code),
                None => Value::Null,
            }
        })
        .collect();
    if codes.iter().any(|c| !c.is_null()) {
        object.insert("note_codes".into(), Value::Array(codes));
    }
}

fn code_json(code: &MessageCode) -> Value {
    if code.args.is_empty() {
        json!({"code": code.code})
    } else {
        json!({"code": code.code, "args": code.args})
    }
}

/// Helper for plan item details: the detail string itself is the lookup key.
pub fn detail_code(detail: &str) -> Option<MessageCode> {
    message_code(detail)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::agent_proto;

    #[test]
    fn plan_errors_get_stable_codes_and_args() {
        let code = message_code("plan pl_abc expired; create a new plan").unwrap();
        assert_eq!(code.code, "plan.expired");
        assert_eq!(code.args, vec![json!("pl_abc")]);

        let code = message_code("permission error: the fan helper is not approved");
        assert!(code.is_none(), "unknown sentences stay uncoded");
    }

    #[test]
    fn command_error_gains_data_code_only_for_known_messages() {
        let known = agent_proto::command_error(&Error::Usage("unknown plan pl_1".into()));
        assert_eq!(known["data"]["message_code"], "plan.unknown");
        assert_eq!(known["data"]["message_args"], json!(["pl_1"]));
        assert_eq!(known["data"]["class"], "usage");

        let unknown = agent_proto::command_error(&Error::Permission("no".into()));
        assert_eq!(
            unknown["data"],
            json!({"exit_code": 3, "class": "permission"})
        );
    }

    #[test]
    fn plan_details_and_health_messages_are_coded() {
        assert_eq!(
            message_code("changed since the plan was made")
                .unwrap()
                .code,
            "fs.changed"
        );
        let code = health_check_code("available spare 90 % against threshold 10 %").unwrap();
        assert_eq!(code.code, "health.check.available_spare");
        assert_eq!(code.args, vec![json!("90"), json!("10")]);
        let code = health_change_code("overall grade went from good to warning").unwrap();
        assert_eq!(code.args, vec![json!("good"), json!("warning")]);
        assert_eq!(health_check_code("3 °C").unwrap().args, vec![json!("3")]);
    }

    #[test]
    fn notes_are_annotated_without_changing_text() {
        let mut v =
            json!({"notes": ["No AppleSmartBattery node — likely a desktop Mac.", "free text"]});
        annotate_notes(&mut v);
        assert_eq!(
            v["notes"][0],
            "No AppleSmartBattery node — likely a desktop Mac."
        );
        assert_eq!(v["note_codes"][0]["code"], "note.battery.no_node");
        assert!(v["note_codes"][1].is_null());
    }
}
