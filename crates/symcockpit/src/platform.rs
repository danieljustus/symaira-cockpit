//! Production wiring: the real process environment, the bounded usage runner
//! (`symaira agents`, falling back to the deprecated `symbrain` alias) and the
//! system time zone. Areas that need hardware extend [`app`] (or build their
//! own [`App`]) with their handlers and ports.

use std::collections::BTreeMap;
use std::io::Read;
use std::os::unix::fs::PermissionsExt;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use symcockpit_core::ai_usage::{CommandOutput, UsageError, UsageRunner};
use symcockpit_store::Paths;

use crate::app::{App, Handlers, Services};
use crate::live;

/// The `symbrain usage` budget of v0.12.
const TIMEOUT: Duration = Duration::from_secs(30);
const MAX_OUTPUT: usize = 8 * 1024 * 1024;

/// Install roots searched after `PATH`, as `BoundedProcessRunner` does: a GUI
/// launched by launchd has no Homebrew on its `PATH`.
fn fallback_dirs(home: &str) -> Vec<String> {
    let mut dirs: Vec<String> = [
        "/opt/homebrew/bin",
        "/opt/homebrew/sbin",
        "/usr/local/bin",
        "/usr/local/sbin",
    ]
    .map(str::to_owned)
    .into();
    if !home.is_empty() {
        dirs.push(format!("{home}/.symaira/bin"));
    }
    dirs
}

fn is_executable(path: &Path) -> bool {
    std::fs::metadata(path).is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
}

/// Every executable `name` on `PATH` and the fallback roots, in search order
/// without duplicates (`BoundedProcessRunner.resolveCandidates`).
pub fn executable_candidates(name: &str, env: &BTreeMap<String, String>) -> Vec<PathBuf> {
    let path = env.get("PATH").cloned().unwrap_or_default();
    let mut seen = std::collections::BTreeSet::new();
    path.split(':')
        .filter(|d| !d.is_empty())
        .map(str::to_owned)
        .chain(fallback_dirs(env.get("HOME").map_or("", String::as_str)))
        .map(|dir| Path::new(&dir).join(name))
        .filter(|candidate| seen.insert(candidate.clone()) && is_executable(candidate))
        .collect()
}

/// PATH-first resolution of a bare executable name.
pub fn resolve_executable(name: &str, env: &BTreeMap<String, String>) -> Option<PathBuf> {
    executable_candidates(name, env).into_iter().next()
}

/// Reads at most `MAX_OUTPUT` bytes, then keeps draining so the child never blocks.
fn drain(mut stream: impl Read + Send + 'static) -> std::thread::JoinHandle<Vec<u8>> {
    std::thread::spawn(move || {
        let mut kept = Vec::new();
        let mut chunk = [0u8; 16 * 1024];
        while let Ok(n) = stream.read(&mut chunk) {
            if n == 0 {
                break;
            }
            let room = MAX_OUTPUT.saturating_sub(kept.len());
            kept.extend_from_slice(&chunk[..n.min(room)]);
        }
        kept
    })
}

/// Why a bounded run produced no exit status.
#[derive(Debug)]
pub enum RunFailure {
    Launch(String),
    TimedOut,
}

/// Runs `path` without a shell, with a cleared environment, a deadline and a
/// bounded output. Its own process group, like the Swift runner.
pub fn run_bounded(
    path: &Path,
    args: &[String],
    env: &BTreeMap<String, String>,
    timeout: Duration,
) -> Result<CommandOutput, RunFailure> {
    let launch = |e: std::io::Error| RunFailure::Launch(e.to_string());
    let mut child = Command::new(path)
        .args(args)
        .env_clear()
        .envs(env)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .process_group(0)
        .spawn()
        .map_err(launch)?;
    let missing = || RunFailure::Launch("no output pipe".into());
    let stdout = drain(child.stdout.take().ok_or_else(missing)?);
    let stderr = drain(child.stderr.take().ok_or_else(missing)?);
    let deadline = Instant::now() + timeout;
    let status = loop {
        match child.try_wait() {
            Ok(Some(status)) => break status,
            Ok(None) if Instant::now() < deadline => std::thread::sleep(Duration::from_millis(10)),
            // shortcut: only the child is killed, not a grandchild that
            // keeps the pipes open; the readers then end at EOF anyway.
            Ok(None) => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(RunFailure::TimedOut);
            }
            Err(e) => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(launch(e));
            }
        }
    };
    Ok(CommandOutput {
        stdout: stdout.join().unwrap_or_default(),
        stderr: stderr.join().unwrap_or_default(),
        status: status.code().unwrap_or(-1),
    })
}

/// `SYMBRAIN_USAGE_*` flags that also have a `SYMAIRA_AGENTS_USAGE_*` spelling
/// (Brain's `env_alias.rs` USER_FACING list). Flags without an alias (the
/// `_HISTORY_ONLY` markers) keep their old spelling because Brain reads no
/// other name for them.
const SYMAIRA_USAGE_ENV_ALIASES: [(&str, &str); 5] = [
    (
        "SYMBRAIN_USAGE_CLAUDE_HISTORY",
        "SYMAIRA_AGENTS_USAGE_CLAUDE_HISTORY",
    ),
    (
        "SYMBRAIN_USAGE_CODEX_HISTORY",
        "SYMAIRA_AGENTS_USAGE_CODEX_HISTORY",
    ),
    (
        "SYMBRAIN_USAGE_DISCOVERY_HELPER",
        "SYMAIRA_AGENTS_USAGE_DISCOVERY_HELPER",
    ),
    (
        "SYMBRAIN_USAGE_GROK_HISTORY",
        "SYMAIRA_AGENTS_USAGE_GROK_HISTORY",
    ),
    (
        "SYMBRAIN_USAGE_OPENCODE_HISTORY",
        "SYMAIRA_AGENTS_USAGE_OPENCODE_HISTORY",
    ),
];

/// What the usage command resolved to: the new unified binary, the legacy
/// alias, or an explicit non-default binary name.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum UsageBinary {
    Symaira,
    Symbrain,
    Explicit,
}

/// Resolves the usage executable: `symaira` first, `symbrain` only when
/// `symaira` is absent. The legacy binary field is honoured when it is not the
/// default `symbrain` name.
fn resolve_usage_binary(
    binary: &str,
    env: &BTreeMap<String, String>,
    fallback: Option<Vec<String>>,
) -> Option<(PathBuf, UsageBinary)> {
    let candidates = |name: &str| match &fallback {
        Some(dirs) => candidates_in(name, env, dirs.clone()),
        None => executable_candidates(name, env),
    };
    if binary != "symbrain" {
        return candidates(binary)
            .into_iter()
            .next()
            .map(|path| (path, UsageBinary::Explicit));
    }
    if let Some(path) = candidates("symaira").into_iter().next() {
        return Some((path, UsageBinary::Symaira));
    }
    candidates("symbrain")
        .into_iter()
        .next()
        .map(|path| (path, UsageBinary::Symbrain))
}

fn candidates_in(
    name: &str,
    env: &BTreeMap<String, String>,
    fallback: Vec<String>,
) -> Vec<PathBuf> {
    let path = env.get("PATH").cloned().unwrap_or_default();
    let mut seen = std::collections::BTreeSet::new();
    path.split(':')
        .filter(|d| !d.is_empty())
        .map(str::to_owned)
        .chain(fallback)
        .map(|dir| Path::new(&dir).join(name))
        .filter(|candidate| seen.insert(candidate.clone()) && is_executable(candidate))
        .collect()
}

/// The argv and environment in the spelling the resolved binary expects.
/// `symaira` takes the same usage argv behind `agents` and prefers the new
/// `SYMAIRA_AGENTS_USAGE_*` names; the deprecated `symbrain` fallback prefers
/// the old `SYMBRAIN_USAGE_*` names. The target spelling wins when both are
/// present; only a missing target is filled from the other spelling.
fn adapt_usage_invocation(
    binary: UsageBinary,
    args: &[String],
    env: &BTreeMap<String, String>,
) -> (Vec<String>, BTreeMap<String, String>) {
    let mut adapted = env.clone();
    match binary {
        UsageBinary::Explicit => (args.to_vec(), adapted),
        UsageBinary::Symaira => {
            for (old, new) in SYMAIRA_USAGE_ENV_ALIASES {
                if adapted.contains_key(new) {
                    adapted.remove(old);
                } else if let Some(value) = adapted.remove(old) {
                    adapted.insert(new.to_owned(), value);
                }
            }
            let mut argv = Vec::with_capacity(args.len() + 1);
            if args.first().is_some_and(|a| a == "usage") {
                argv.push("agents".to_owned());
            }
            argv.extend(args.iter().cloned());
            (argv, adapted)
        }
        UsageBinary::Symbrain => {
            for (old, new) in SYMAIRA_USAGE_ENV_ALIASES {
                if adapted.contains_key(old) {
                    adapted.remove(new);
                } else if let Some(value) = adapted.remove(new) {
                    adapted.insert(old.to_owned(), value);
                }
            }
            (args.to_vec(), adapted)
        }
    }
}

/// Runs `symaira agents` without a shell, with a deadline and a bounded
/// output; falls back to `symbrain` only when `symaira` is not installed.
pub struct SymbrainRunner {
    pub binary: String,
    /// `None`: the production PATH and managed-install fallbacks. Tests pass
    /// an explicit list (often empty) to keep `/opt/homebrew/bin` out.
    pub fallback_dirs: Option<Vec<String>>,
}

impl UsageRunner for SymbrainRunner {
    fn run(
        &self,
        args: &[String],
        env: &BTreeMap<String, String>,
    ) -> Result<CommandOutput, UsageError> {
        let (path, binary) = resolve_usage_binary(&self.binary, env, self.fallback_dirs.clone())
            .ok_or(UsageError::BinaryUnavailable)?;
        let (argv, adapted_env) = adapt_usage_invocation(binary, args, env);
        run_bounded(&path, &argv, &adapted_env, TIMEOUT).map_err(|failure| match failure {
            RunFailure::Launch(_) => UsageError::BinaryUnavailable,
            RunFailure::TimedOut => UsageError::CommandFailed(-1),
        })
    }
}

/// Runs the installed `symvault` without a shell, with a deadline and a
/// bounded output; the environment is already reduced by the caller.
pub struct SymvaultCli;

impl symcockpit_core::vault::VaultCli for SymvaultCli {
    fn run(
        &self,
        args: &[&str],
        env: &BTreeMap<String, String>,
        timeout: Duration,
    ) -> Result<CommandOutput, symcockpit_core::vault::VaultCliError> {
        use symcockpit_core::vault::VaultCliError;
        let path = resolve_executable("symvault", env).ok_or(VaultCliError::Missing)?;
        let args: Vec<String> = args.iter().map(|a| (*a).to_owned()).collect();
        run_bounded(&path, &args, env, timeout).map_err(|failure| match failure {
            RunFailure::Launch(reason) => VaultCliError::Launch(reason),
            RunFailure::TimedOut => VaultCliError::TimedOut,
        })
    }
}

/// The GUI's persisted selection: the first of its preference domains that holds the key
/// (`AIUsageEnabledProviders.loadPersisted`); nothing enabled when none does.
pub fn enabled_ai_providers() -> std::collections::BTreeSet<String> {
    const KEY: &str = "com.symaira.symtune.aiUsage.enabledProviders";
    ["com.symaira.cockpit", "com.symaira.tune"]
        .iter()
        .find_map(|domain| symcockpit_macos::prefs::string_array(domain, KEY))
        .unwrap_or_default()
        .into_iter()
        .collect()
}

/// `releases/latest` over HTTPS through `/usr/bin/curl`: no TLS or async stack in this
/// binary, and `--max-time` bounds the whole request like Swift's 3 s timeout.
pub struct CurlReleases {
    pub curl: PathBuf,
    pub url: String,
}

impl CurlReleases {
    pub fn github() -> Self {
        Self {
            curl: "/usr/bin/curl".into(),
            url: format!(
                "https://api.github.com/repos/{}/{}/releases/latest",
                symcockpit_core::update_check::OWNER,
                symcockpit_core::update_check::REPO
            ),
        }
    }
}

impl crate::app::ReleaseSource for CurlReleases {
    fn latest(&self) -> symcockpit_core::update_check::Fetched {
        let mut args: Vec<String> = [
            "-q",
            "-sS",
            "-L",
            "--max-redirs",
            "3",
            "--max-time",
            "3",
            "--connect-timeout",
            "3",
            "--max-filesize",
            "1048576",
        ]
        .map(String::from)
        .into();
        if self.url.starts_with("https://") {
            args.extend([
                "--proto".into(),
                "=https".into(),
                "--proto-redir".into(),
                "=https".into(),
            ]);
        }
        args.extend([
            "-H".into(),
            "Accept: application/vnd.github+json".into(),
            "-A".into(),
            format!("symcockpit/{}", crate::VERSION),
            "-w".into(),
            "\n%{http_code}".into(),
            self.url.clone(),
        ]);
        let output = run_bounded(&self.curl, &args, &BTreeMap::new(), Duration::from_secs(5))
            .map_err(|_| 7)?;
        if output.status != 0 {
            return Err(output.status);
        }
        // The body, a newline and the status code.
        let at = output.stdout.iter().rposition(|b| *b == b'\n').ok_or(56)?;
        let status = std::str::from_utf8(&output.stdout[at + 1..])
            .ok()
            .and_then(|s| s.trim().parse::<u16>().ok())
            .ok_or(56)?;
        Ok((status, output.stdout[..at].to_vec()))
    }
}

/// Unix seconds as `yyyy-MM-dd HH:mm:ss` in the system time zone (`TZ` wins).
pub fn local_time(unix: f64) -> String {
    jiff::Timestamp::from_second(unix.floor() as i64)
        .map(|t| {
            t.to_zoned_datetime(jiff::tz::TimeZone::system())
                .strftime("%Y-%m-%d %H:%M:%S")
                .to_string()
        })
        .unwrap_or_default()
}

/// The process environment as a sorted map; non-UTF-8 entries are dropped.
pub fn process_env() -> BTreeMap<String, String> {
    std::env::vars().collect()
}

/// The production app: the live read areas of [`live::wire`] on top of the
/// real environment.
pub fn app() -> App {
    let env = process_env();
    let lookup = |key: &str| env.get(key).cloned();
    let paths = Paths::from_process(&lookup, symcockpit_macos::system::running_as_root());
    let mut app = App {
        env,
        paths,
        handlers: Handlers::default(),
        services: Services {
            hardware: None,
            overrides: None,
            fan_control: None,
            usage_runner: Box::new(SymbrainRunner {
                binary: "symbrain".into(),
                fallback_dirs: None,
            }),
            vault_entry_paths: BTreeMap::new(),
            local_time: Box::new(local_time),
            enabled_ai_providers: Box::new(enabled_ai_providers),
            release_source: Box::new(CurlReleases::github()),
            stdout_is_terminal: std::io::IsTerminal::is_terminal(&std::io::stdout()),
        },
    };
    live::wire(&mut app);
    crate::write::wire(&mut app);
    app
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn local_time_honours_the_formatting_and_utc_epoch() {
        // TZ is process-wide, so only an unambiguous UTC instant is asserted.
        assert_eq!(
            jiff::Timestamp::from_second(0)
                .unwrap()
                .to_zoned_datetime(jiff::tz::TimeZone::UTC)
                .strftime("%Y-%m-%d %H:%M:%S")
                .to_string(),
            "1970-01-01 00:00:00"
        );
        assert_eq!(
            local_time(f64::MAX).len(),
            0,
            "out-of-range timestamps give an empty string, not a panic"
        );
    }

    fn fake_usage_binary(dir: &Path, name: &str) -> PathBuf {
        let path = dir.join(name);
        std::fs::write(
            &path,
            "#!/bin/sh\nprintf 'bin=%s\\n' \"$0\"\nprintf 'args=%s\\n' \"$*\"\nprintf 'new=%s\\n' \"${SYMAIRA_AGENTS_USAGE_CLAUDE_HISTORY-unset}\"\nprintf 'old=%s\\n' \"${SYMBRAIN_USAGE_CLAUDE_HISTORY-unset}\"\nprintf 'only=%s\\n' \"${SYMBRAIN_USAGE_CLAUDE_HISTORY_ONLY-unset}\"\n",
        )
        .unwrap();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).unwrap();
        path
    }

    fn usage_env(dir: &Path) -> BTreeMap<String, String> {
        BTreeMap::from([
            ("PATH".to_owned(), dir.display().to_string()),
            ("SYMBRAIN_USAGE_CLAUDE_HISTORY".to_owned(), "1".to_owned()),
            (
                "SYMBRAIN_USAGE_CLAUDE_HISTORY_ONLY".to_owned(),
                "1".to_owned(),
            ),
        ])
    }

    #[test]
    fn usage_runs_symaira_agents_when_both_binaries_exist() {
        let tmp = tempfile::tempdir().unwrap();
        fake_usage_binary(tmp.path(), "symaira");
        fake_usage_binary(tmp.path(), "symbrain");
        let runner = SymbrainRunner {
            binary: "symbrain".into(),
            fallback_dirs: Some(Vec::new()),
        };
        let out = runner
            .run(
                &["usage".into(), "--output".into(), "json".into()],
                &usage_env(tmp.path()),
            )
            .unwrap();
        assert_eq!(out.status, 0);
        let text = String::from_utf8(out.stdout).unwrap();
        assert!(text.contains("/symaira\n"), "{text}");
        assert!(text.contains("args=agents usage --output json\n"), "{text}");
        assert!(text.contains("new=1\n"), "{text}");
        assert!(text.contains("old=unset\n"), "{text}");
        assert!(text.contains("only=1\n"), "{text}");
        assert!(
            text.contains("only=1\n"),
            "flags without an alias keep their old spelling: {text}"
        );
    }

    #[test]
    fn usage_prefers_new_spelling_when_both_are_set_under_symaira() {
        let tmp = tempfile::tempdir().unwrap();
        fake_usage_binary(tmp.path(), "symaira");
        let runner = SymbrainRunner {
            binary: "symbrain".into(),
            fallback_dirs: Some(Vec::new()),
        };
        let mut env = usage_env(tmp.path());
        env.insert(
            "SYMAIRA_AGENTS_USAGE_CLAUDE_HISTORY".to_owned(),
            "new".to_owned(),
        );
        let out = runner
            .run(&["usage".into(), "--output".into(), "json".into()], &env)
            .unwrap();
        let text = String::from_utf8(out.stdout).unwrap();
        assert!(text.contains("/symaira\n"), "{text}");
        assert!(text.contains("new=new\n"), "{text}");
        assert!(text.contains("old=unset\n"), "{text}");
    }

    #[test]
    fn usage_falls_back_to_symbrain_when_symaira_is_absent() {
        let tmp = tempfile::tempdir().unwrap();
        fake_usage_binary(tmp.path(), "symbrain");
        let runner = SymbrainRunner {
            binary: "symbrain".into(),
            fallback_dirs: Some(Vec::new()),
        };
        let out = runner
            .run(
                &["usage".into(), "--output".into(), "json".into()],
                &usage_env(tmp.path()),
            )
            .unwrap();
        let text = String::from_utf8(out.stdout).unwrap();
        assert!(text.contains("/symbrain\n"), "{text}");
        assert!(text.contains("args=usage --output json\n"), "{text}");
        assert!(text.contains("new=unset\n"), "{text}");
        assert!(text.contains("old=1\n"), "{text}");
        assert!(text.contains("only=1\n"), "{text}");
    }

    #[test]
    fn usage_translates_only_new_spelling_for_symbrain_fallback() {
        let tmp = tempfile::tempdir().unwrap();
        fake_usage_binary(tmp.path(), "symbrain");
        let runner = SymbrainRunner {
            binary: "symbrain".into(),
            fallback_dirs: Some(Vec::new()),
        };
        let mut env = usage_env(tmp.path());
        env.remove("SYMBRAIN_USAGE_CLAUDE_HISTORY");
        env.insert(
            "SYMAIRA_AGENTS_USAGE_CLAUDE_HISTORY".to_owned(),
            "new".to_owned(),
        );
        let out = runner
            .run(&["usage".into(), "--output".into(), "json".into()], &env)
            .unwrap();
        let text = String::from_utf8(out.stdout).unwrap();
        assert!(text.contains("/symbrain\n"), "{text}");
        assert!(text.contains("args=usage --output json\n"), "{text}");
        assert!(text.contains("new=unset\n"), "{text}");
        assert!(text.contains("old=new\n"), "{text}");
    }

    #[test]
    fn usage_without_either_binary_is_not_installed() {
        let tmp = tempfile::tempdir().unwrap();
        let runner = SymbrainRunner {
            binary: "symbrain".into(),
            fallback_dirs: Some(Vec::new()),
        };
        assert_eq!(
            runner.run(&["usage".into()], &usage_env(tmp.path())).err(),
            Some(symcockpit_core::ai_usage::UsageError::BinaryUnavailable)
        );
    }

    #[test]
    fn executables_resolve_path_first_and_skip_non_executables() {
        let tmp = tempfile::tempdir().unwrap();
        let (a, b) = (tmp.path().join("a"), tmp.path().join("b"));
        std::fs::create_dir_all(&a).unwrap();
        std::fs::create_dir_all(&b).unwrap();
        let put = |dir: &Path, mode: u32| {
            let f = dir.join("symbrain");
            std::fs::write(&f, "#!/bin/sh\n").unwrap();
            std::fs::set_permissions(&f, std::fs::Permissions::from_mode(mode)).unwrap();
            f
        };
        put(&a, 0o644);
        let wanted = put(&b, 0o755);
        let env = BTreeMap::from([(
            "PATH".to_owned(),
            format!("{}:{}", a.display(), b.display()),
        )]);
        assert_eq!(resolve_executable("symbrain", &env), Some(wanted));
        assert_eq!(resolve_executable("no-such-tool", &env), None);
    }
}
