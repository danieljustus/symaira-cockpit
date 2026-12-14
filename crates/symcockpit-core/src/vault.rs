//! The Symaira Vault session as the HUD shows it: locked, or unlocked with the
//! seconds left until Vault locks it again on its own.
//!
//! Cockpit owns none of this. It asks the installed `symvault` CLI and reports
//! what that says; the Touch ID prompt, the session maximum and the lock all
//! stay in Vault (product boundary: Vault owns unlock and authorization).
//!
//! `symvault unlock --check --json` carries the remaining time. A `symvault`
//! from before that flag refuses `--json`; then the plain `unlock --check`
//! answers whether a session is open and the remaining time is reported as
//! unknown (`null`) rather than guessed from Vault's documented maximum.

use std::collections::BTreeMap;
use std::time::Duration;

use serde_json::{Value, json};
use symcockpit_contract::Error;

use crate::ai_usage::CommandOutput;

/// `unlock --check` never prompts and answers in about 40 ms.
pub const CHECK_TIMEOUT: Duration = Duration::from_secs(5);
/// `unlock` waits for the user at the Touch ID sheet.
pub const UNLOCK_TIMEOUT: Duration = Duration::from_secs(120);
pub const LOCK_TIMEOUT: Duration = Duration::from_secs(10);

/// The only variables `symvault` gets: where the vault lives and how to find
/// tools. Nothing else from the caller's environment, in particular no
/// `SYMVAULT_PASSPHRASE`, reaches the child.
pub const PASSED_ENV: [&str; 5] = ["HOME", "PATH", "USER", "LOGNAME", "TMPDIR"];

/// Why `symvault` produced no exit status.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum VaultCliError {
    /// No executable `symvault` on `PATH` or the install roots.
    Missing,
    TimedOut,
    Launch(String),
}

/// Runs `symvault` without a shell. Implemented by the binary crate.
pub trait VaultCli {
    fn run(
        &self,
        args: &[&str],
        env: &BTreeMap<String, String>,
        timeout: Duration,
    ) -> Result<CommandOutput, VaultCliError>;
}

/// The subset of `env` that is handed to `symvault`.
pub fn child_env(env: &BTreeMap<String, String>) -> BTreeMap<String, String> {
    env.iter()
        .filter(|(key, _)| PASSED_ENV.contains(&key.as_str()))
        .map(|(key, value)| (key.clone(), value.clone()))
        .collect()
}

fn run(
    cli: &dyn VaultCli,
    args: &[&str],
    env: &BTreeMap<String, String>,
    timeout: Duration,
) -> Result<CommandOutput, Error> {
    cli.run(args, &child_env(env), timeout)
        .map_err(|error| match error {
            VaultCliError::Missing => Error::Unsupported("symvault is not installed".into()),
            VaultCliError::TimedOut => {
                Error::Failed(format!("symvault {} timed out", args.join(" ")))
            }
            VaultCliError::Launch(reason) => Error::Failed(format!("symvault: {reason}")),
        })
}

/// The first non-empty stderr line, bounded: Vault's own explanation.
fn reason(output: &CommandOutput) -> Option<String> {
    let text = String::from_utf8_lossy(&output.stderr);
    let line = text.lines().map(str::trim).find(|l| !l.is_empty())?;
    let line = line.strip_prefix("Error: ").unwrap_or(line);
    Some(line.chars().take(200).collect())
}

/// `{"unlocked", "expires_in_s", "idle_lock", "message"}`. `expires_in_s` is
/// `null` whenever Vault did not say; `message` is Vault's reason for a
/// locked answer.
pub fn status_json(cli: &dyn VaultCli, env: &BTreeMap<String, String>) -> Result<Value, Error> {
    let output = run(cli, &["unlock", "--check", "--json"], env, CHECK_TIMEOUT)?;
    if let Ok(Value::Object(object)) = serde_json::from_slice::<Value>(&output.stdout)
        && let Some(unlocked) = object.get("unlocked").and_then(Value::as_bool)
    {
        let expires = object
            .get("expires_in_s")
            .and_then(Value::as_u64)
            .filter(|_| unlocked);
        return Ok(json!({
            "unlocked": unlocked,
            "expires_in_s": expires,
            "idle_lock": object.get("idle_lock").and_then(Value::as_str),
            "message": if unlocked { None } else { reason(&output) },
        }));
    }
    // A `symvault` without `--check --json`: the exit status is the answer.
    let output = run(cli, &["unlock", "--check"], env, CHECK_TIMEOUT)?;
    let unlocked = output.status == 0;
    Ok(json!({
        "unlocked": unlocked,
        "expires_in_s": Value::Null,
        "idle_lock": Value::Null,
        "message": if unlocked { None } else { reason(&output) },
    }))
}

/// `symvault unlock` (Vault raises the Touch ID sheet), then the new status.
pub fn unlock_json(cli: &dyn VaultCli, env: &BTreeMap<String, String>) -> Result<Value, Error> {
    act(cli, env, "unlock", UNLOCK_TIMEOUT)
}

/// `symvault lock`, then the new status.
pub fn lock_json(cli: &dyn VaultCli, env: &BTreeMap<String, String>) -> Result<Value, Error> {
    act(cli, env, "lock", LOCK_TIMEOUT)
}

fn act(
    cli: &dyn VaultCli,
    env: &BTreeMap<String, String>,
    verb: &str,
    timeout: Duration,
) -> Result<Value, Error> {
    let output = run(cli, &[verb], env, timeout)?;
    if output.status != 0 {
        return Err(Error::Failed(match reason(&output) {
            Some(why) => format!("symvault {verb} failed: {why}"),
            None => format!("symvault {verb} failed (exit {})", output.status),
        }));
    }
    status_json(cli, env)
}

#[cfg(test)]
mod tests {
    use std::cell::RefCell;
    use std::collections::VecDeque;

    use super::*;

    /// Exit status, stdout and stderr of one scripted run.
    type Answer = Result<(i32, &'static str, &'static str), VaultCliError>;
    /// Arguments, environment and deadline of one recorded run.
    type Call = (Vec<String>, BTreeMap<String, String>, Duration);

    /// Answers queued per call; records arguments and the environment.
    #[derive(Default)]
    struct Script {
        answers: RefCell<VecDeque<Answer>>,
        calls: RefCell<Vec<Call>>,
    }

    impl Script {
        fn new(answers: impl IntoIterator<Item = Answer>) -> Self {
            Self {
                answers: RefCell::new(answers.into_iter().collect()),
                calls: RefCell::default(),
            }
        }
        fn args(&self) -> Vec<String> {
            self.calls.borrow().iter().map(|c| c.0.join(" ")).collect()
        }
    }

    impl VaultCli for Script {
        fn run(
            &self,
            args: &[&str],
            env: &BTreeMap<String, String>,
            timeout: Duration,
        ) -> Result<CommandOutput, VaultCliError> {
            self.calls.borrow_mut().push((
                args.iter().map(|a| (*a).to_owned()).collect(),
                env.clone(),
                timeout,
            ));
            let (status, out, err) = self
                .answers
                .borrow_mut()
                .pop_front()
                .expect("an unexpected symvault call")?;
            Ok(CommandOutput {
                stdout: out.as_bytes().to_vec(),
                stderr: err.as_bytes().to_vec(),
                status,
            })
        }
    }

    fn env() -> BTreeMap<String, String> {
        [
            ("HOME", "/Users/test"),
            ("PATH", "/usr/bin"),
            ("SYMVAULT_PASSPHRASE", "never-passed"),
            ("SECRET_TOKEN", "never-passed"),
        ]
        .map(|(k, v)| (k.to_owned(), v.to_owned()))
        .into()
    }

    #[test]
    fn the_json_check_reports_the_remaining_time() {
        let cli = Script::new([Ok((
            0,
            r#"{"unlocked":true,"expires_in_s":25920,"idle_lock":"none","session":"helper"}"#,
            "",
        ))]);
        let value = status_json(&cli, &env()).unwrap();
        assert_eq!(
            value,
            json!({"unlocked": true, "expires_in_s": 25920, "idle_lock": "none", "message": null})
        );
        assert_eq!(cli.args(), ["unlock --check --json"]);
    }

    #[test]
    fn a_locked_json_answer_keeps_vaults_reason_and_no_time() {
        let cli = Script::new([Ok((
            4,
            r#"{"unlocked":false,"expires_in_s":null,"idle_lock":"none","session":"helper"}"#,
            "Error: helper session locked: run 'symvault unlock' to approve the unlock with Touch ID\n",
        ))]);
        let value = status_json(&cli, &env()).unwrap();
        assert_eq!(value["unlocked"], json!(false));
        assert_eq!(value["expires_in_s"], Value::Null);
        assert_eq!(
            value["message"],
            json!(
                "helper session locked: run 'symvault unlock' to approve the unlock with Touch ID"
            )
        );
    }

    #[test]
    fn an_older_symvault_falls_back_to_the_exit_status_without_inventing_a_time() {
        let refused = Ok((
            9,
            "",
            "Error: output format \"json\" is not supported by 'symvault unlock'\n",
        ));
        let cli = Script::new([refused.clone(), Ok((0, "", "Session active\n"))]);
        let value = status_json(&cli, &env()).unwrap();
        assert_eq!(
            value,
            json!({"unlocked": true, "expires_in_s": null, "idle_lock": null, "message": null})
        );
        assert_eq!(cli.args(), ["unlock --check --json", "unlock --check"]);

        let cli = Script::new([refused, Ok((4, "", "Error: no active session\n"))]);
        let value = status_json(&cli, &env()).unwrap();
        assert_eq!(value["unlocked"], json!(false));
        assert_eq!(value["message"], json!("no active session"));
    }

    #[test]
    fn a_missing_symvault_is_unsupported_so_the_subscription_ends() {
        let cli = Script::new([Err(VaultCliError::Missing)]);
        assert!(matches!(
            status_json(&cli, &env()),
            Err(Error::Unsupported(_))
        ));
    }

    #[test]
    fn unlock_waits_for_touch_id_then_reports_the_new_status() {
        let cli = Script::new([
            Ok((0, "", "Vault unlocked\n")),
            Ok((0, r#"{"unlocked":true,"expires_in_s":28800}"#, "")),
        ]);
        let value = unlock_json(&cli, &env()).unwrap();
        assert_eq!(value["expires_in_s"], json!(28800));
        assert_eq!(cli.args(), ["unlock", "unlock --check --json"]);
        assert_eq!(cli.calls.borrow()[0].2, UNLOCK_TIMEOUT);
    }

    #[test]
    fn a_cancelled_unlock_is_a_failure_with_vaults_reason() {
        let cli = Script::new([Ok((3, "", "Error: Touch ID was cancelled\n"))]);
        assert_eq!(
            unlock_json(&cli, &env()),
            Err(Error::Failed(
                "symvault unlock failed: Touch ID was cancelled".into()
            ))
        );
        let cli = Script::new([Err(VaultCliError::TimedOut)]);
        assert_eq!(
            unlock_json(&cli, &env()),
            Err(Error::Failed("symvault unlock timed out".into()))
        );
    }

    #[test]
    fn lock_then_status() {
        let cli = Script::new([
            Ok((0, "", "")),
            Ok((4, r#"{"unlocked":false}"#, "Error: no active session\n")),
        ]);
        let value = lock_json(&cli, &env()).unwrap();
        assert_eq!(value["unlocked"], json!(false));
        assert_eq!(cli.args(), ["lock", "unlock --check --json"]);
    }

    #[test]
    fn only_home_and_tool_lookup_reach_the_child() {
        let cli = Script::new([Ok((0, r#"{"unlocked":true}"#, ""))]);
        status_json(&cli, &env()).unwrap();
        let passed: Vec<String> = cli.calls.borrow()[0].1.keys().cloned().collect();
        assert_eq!(passed, ["HOME", "PATH"]);
    }
}
