//! A `symvault` that keeps its session in memory.

use std::cell::{Cell, RefCell};
use std::collections::BTreeMap;
use std::time::Duration;

use symcockpit_core::ai_usage::CommandOutput;
use symcockpit_core::vault::{VaultCli, VaultCliError};

/// Unlocks and locks on request; an open session has `expires_in_s` left.
/// Records every argument list it was run with.
#[derive(Default)]
pub struct FakeVault {
    pub unlocked: Cell<bool>,
    pub expires_in_s: u64,
    pub calls: RefCell<Vec<String>>,
}

impl FakeVault {
    pub fn new(unlocked: bool, expires_in_s: u64) -> Self {
        Self {
            unlocked: Cell::new(unlocked),
            expires_in_s,
            calls: RefCell::default(),
        }
    }
}

impl VaultCli for FakeVault {
    fn run(
        &self,
        args: &[&str],
        _env: &BTreeMap<String, String>,
        _timeout: Duration,
    ) -> Result<CommandOutput, VaultCliError> {
        let line = args.join(" ");
        self.calls.borrow_mut().push(line.clone());
        let output = |status, stdout: String| CommandOutput {
            stdout: stdout.into_bytes(),
            stderr: Vec::new(),
            status,
        };
        Ok(match line.as_str() {
            "unlock --check --json" if self.unlocked.get() => output(
                0,
                format!(
                    r#"{{"unlocked":true,"expires_in_s":{},"idle_lock":"none"}}"#,
                    self.expires_in_s
                ),
            ),
            "unlock --check --json" => output(4, r#"{"unlocked":false}"#.into()),
            "unlock" => {
                self.unlocked.set(true);
                output(0, String::new())
            }
            "lock" => {
                self.unlocked.set(false);
                output(0, String::new())
            }
            _ => output(2, String::new()),
        })
    }
}
