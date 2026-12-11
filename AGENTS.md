# Agent Instructions — symaira-cockpit

## Current product contract

[PB-2026-09-09](docs/product-boundaries.md) defines Cockpit as the
macOS hardware/system-tuning product under the sole name Symaira Cockpit
(`symcockpit`). **Cutover 2026-09-13:** Operate and Scope moved to Symaira
Brain as independently optional modules and have been removed from this repo.
`SymOperate` and `SymScope` sources, user interfaces and MCP servers belong to
Brain; `symcockpit operate` and `symcockpit scope` print a migration hint and
exit 4. Do not reintroduce them here or move hardware control into Brain.

**This machine.** One binary, `symcockpit`, owns thermals/power/display through
direct root commands (the `tune` prefix was removed in v0.12). It ships one Tune MCP server,
a menu-bar HUD and a tuning GUI. macOS-only, Swift 6, public Apache-2.0.

This repo is the result of merging the archived `symaira-tune`,
`symaira-operate` and `symaira-scope` repositories (repo consolidation step 8,
2026-08-23). The latter two families moved on to Brain in the 2026-09-13
cutover; their old Homebrew formulae/casks remain only as compatibility
history. No release is implied by this source cutover.

## Adding an area command

One `specs()` in `crates/symcockpit-contract/src/areas/<area>.rs`, one line in
`areas::all()`, one handler family in `crates/symcockpit/src/areas.rs` (ports
in `Ports`, live adapters in `live::ports`), a description in `mcp.rs`
(`AREA_TOOLS`) if agents get a tool, and a shape snapshot. Risky commands only
*record a plan* (`plan_*` tool, `Risk::Risky`); an action kind registers in
`areas::with_engine`. Exposure (architecture 5.3) is the register's
decision, never the handler's. `snapshots/mcp/tools_list.json` follows with
`SYMCOCKPIT_UPDATE_SNAPSHOTS=1 cargo test -p symcockpit --test mcp`.

## Layout

| Path | Role | Language |
| :--- | :--- | :--- |
| `Sources/symcockpit/` | tune-only dispatcher and version report | Swift 6 |
| `Sources/SymCockpitApp/` | tune-only menu-bar and window GUI; owns the app-wide `AgentSession` (starts it at launch, closes it at quit) | Swift 6 (SwiftUI/AppKit) |
| `tuning/` | thermals, power, display and brightness | Swift 6 (AppKit/IOKit) |
| `history/` | canonical history store, replay codec, secret redaction and bounded subprocess runner | Swift 6 |
| `extensions/` | Quick Look and FinderSync extensions (Swift, no Xcode project; `scripts/build-extensions.sh`, `docs/extensions.md`), linked against `crates/symcockpit-ffi` | Swift 6 |
| `crates/` | Rust workspace (ADR 0001/0003), growing next to the Swift code: `symcockpit-contract` (command register, risk classes, exit codes), `-core` (logic behind ports; `plan` is the one two-step plan engine), `-macos` (the only crate allowed `unsafe`, besides `symcockpit-ffi`, whose `unsafe` is confined to the C-ABI pointer handling for the extensions), `-testkit` (fakes, one shape-snapshot helper), `-store` (v0.12 files), `-db` (the one SQLite access: `cockpit.sqlite`, plus the separate encrypted `clipboard/clipboard.sqlite`), `-ffi` (staticlib for the extensions), `symcockpit` (bin: every v0.12 command and MCP tool natively, plus the newer areas in `areas.rs` and the app agent; nothing hands over to the Swift binary any more, a command without a handler answers unsupported, exit 4, and `tests/no_swift.rs` guards it) and `symcockpit-oracle` (compares a binary with the frozen v0.12 fixtures in `oracle/`) | Rust 1.98 |

`SymCockpitCLI` is a library target consumed by both Tune's own executable target
and the root dispatcher, so Tune stays independently buildable while
`symcockpit` remains the released CLI surface.

`history/` is not a product family: it has no CLI or MCP server. It is a plain
SPM package that Tune depends on by path. It holds the live privacy boundary
for persisted data: `SecretRedactor` sits at the output boundary.
`ReplayCodec` has no production replay caller. The package is built and tested
alongside Tune (`PACKAGES` in the `Makefile`, both CI matrices).

## Build & Test

```bash
make build                 # swift build in Tune and history
make test                  # swift test in Tune and history
make build-tuning            # a single package (also test-tune / test-history)
swift build && swift test  # root dispatcher and GUI integration tests
make rust-build rust-test  # Rust workspace (cargo fmt/clippy/test as in CI)
make oracle BIN=<symcockpit>  # frozen v0.12 oracle against any binary (needs oracle/v0.12)
```

- The full Xcode toolchain is required for app targets and tests;
  CommandLineTools alone fails on `actool`. The Makefile resolves a full local
  Xcode automatically, or set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.
- CI (`.github/workflows/ci.yml`) runs Tune, history and root `swift build` +
  `swift test`, plus the `rust` job (`cargo fmt --check`, `clippy -D warnings`,
  `test --locked`), on `macos-latest`.
  A `changes` job (`scripts/ci-changed-areas.sh`) starts only the macOS jobs a
  change can affect; unknown paths run everything, and skipped jobs still
  report their required checks. Add new source areas to that table.
- The GUI is assembled by `make build-app` (`scripts/build-app.sh`): SwiftPM
  builds `SymCockpitApp` and the script wraps it in
  `build/app/Symaira Cockpit.app`. There is deliberately **no** Xcode project
  for it — the dependency graph is declared once in `Package.swift`.
  `make smoke-app` checks the bundle; `make run-app` launches it.
  Pass `CODE_SIGN_IDENTITY` (any code-signing certificate, self-signed is fine)
  when working on the GUI: macOS keys TCC grants and Keychain "always allow"
  decisions to the signature, so ad-hoc builds re-ask after every rebuild.

## Release

Tag `v*` triggers `.github/workflows/release.yml`: it builds a universal
binary (`--arch arm64 --arch x86_64`), packs a tarball plus checksums, and
publishes the release. A guard fails the run when the tag and
`CockpitVersion.current` disagree — bump the version in the same commit that
carries the tag.

Two more jobs follow the CLI one: `release-macos-app` deep-signs, notarizes
(fail-closed) and uploads `Symaira-Cockpit-*-macos.dmg` plus the GUI `.zip`;
`bump-homebrew` updates `Formula/symcockpit.rb` and `Casks/symcockpit.rb` in
`danieljustus/homebrew-tap` once every artifact is on the release. Their
secrets live in the repo environment `release`.

`symcockpit version` prints the dispatcher and Tune versions. The retired
families are not version components.

## Conventions

### GUI

`Sources/SymCockpitApp` and `tuning/Sources/SymCockpitUI` follow the Symaira
Interface Guidelines shipped with the pinned `symaira-corekit` (AppKit lives under `swift/`): read its
`GUIDELINES.md`, then `DESIGN.md` and `docs/workspace-foundation.md`, and
review a UI change with `python3 <symaira-corekit>/swift/scripts/gui-review.py
tuning/Sources/SymCockpitUI` plus the manual checklist in GUIDELINES.md
section 13. Cockpit is the design pilot: a reusable rule agreed here moves
into AppKit with its implementation and regression check before other
products adopt it.

### Localization

The GUI ships English (source) and German and follows the system language
(CoreKit COPY-1). Every user-visible Swift string goes through
`L("English text")` or `L("Text with %@ and %d", a, n)` from
`tuning/Sources/SymCockpitCore/Localization.swift`; add the German text to
`tuning/Sources/SymCockpitCore/Resources/Localizable.xcstrings` in the same
change (only `%@`/`%d`, same order in both languages). `make check-strings`
enforces it. Never localize protocol values, identifiers or CLI/MCP output.
Tests compare against `L(...)`, so they pass on English (CI) and German Macs.

### Naming and compatibility

- The GUI is displayed and shipped as `Symaira Cockpit.app`; the Swift target
  remains `SymCockpitApp` for project continuity.
- `com.symaira.symtune` (Keychain service/UserDefaults namespace) and
  `com.symaira.symtune-helper` (privileged helper identity) are grandfathered
  identifiers. Do not rename them: doing so would orphan stored credentials and
  preferences or break helper authorization.
- **One shipped CLI binary.** `symcockpit` is the only Cockpit command-line
  product. Do not reintroduce standalone distribution for `symtune`,
  `symoperate` or `symscope`; Brain owns the latter two module binaries.
  `SymCockpitApp` is a different artifact class (an `.app`, distributed as a
  cask), not a second CLI.
- **No credential I/O at construction — and no plaintext at all.** The
  AI-usage provider catalog is built on every launch and every CLI invocation,
  so an eager credential read would pop a system dialog for an entry the user
  may never use. `SymBrainUsageProvider` carries metadata only.
  `SymVaultCredentialStore.reference(for:)` builds an opaque `symvault://` URI;
  that reference — never a secret — goes into the child environment for
  `symbrain usage`, which resolves it itself. Tests protect this boundary.
- **The GUI owns no logic.** It reads the Cockpit agent (`symcockpit agent --stdio`,
  `docs/agent-protocol.md`) through the app-wide `AgentSession` and embeds `SymCockpitUI`'s
  panel rather than reimplementing it, so the window cannot report something
  `symcockpit` would contradict. The UI never constructs a `TuneController`: data come
  from agent events, actions are agent commands (a risky one is a plan the user confirms
  in the app). Presentation state (sparkline buffers, status-item text) may live in the
  app. Without a running agent the UI shows a diagnosis, never old values.
- **One panel, two chromes.** `MainStatusView` renders the same cards for the
  popover and cockpit window; `TunePanelChrome` decides only the frame. Do not
  fork the panel for the window.
- **`SymCockpitUI` is shared.** Tune's menu-bar UI lives in
  `tuning/Sources/SymCockpitUI/`, consumed by both `SymCockpitMenuBarApp` and the cockpit GUI.
  `tuning/project.yml` mirrors that split for XcodeGen — keep both in sync when
  adding files.
- **Brightness keys are opt-in and default to macOS.**
  `BrightnessKeyHandling` / `BrightnessKeyStep` (SymCockpitCore) hold the
  preference and step arithmetic; `BrightnessKeyController` (SymCockpitUI) owns
  the `CGEventTap` and `BrightnessHUDPanel` the stand-in HUD. It runs only when
  the host offers it and the user picks it. Preserve pass-through for
  non-brightness keys, re-enable disabled taps, honour secure event input, and
  tear the tap down on disable and `deinit`.
- **The readout has one surface at a time.** `ReadoutSurface` is the choice
  (menu bar or notch). `StatusBarController.syncReadoutSurface()` is the only
  place that chooses the active surface; an unavailable notch preference must
  leave the menu-bar status item visible.
- **The HUD is opt-in and isolated.** Geometry and presentation rules live in
  SymCockpitCore; `HUDDockController` / `HUDDockView` / `NotchHUDView` render from
  the shared `TuneViewModel`. Keep the HUD removable and free of business rules.
- **The HUD opens in three steps, and the shoulders are a hard budget.**
  `HUDPresentation` is ordered (`collapsed < peek < expanded`); shoulders never
  render past `.peek` because card-width content there becomes a clipped fragment.
- Environment prefix: `SYMTUNE_*`. Tune uses its documented XDG paths.
- Exit codes: `0` ok · `1` error · `2` usage/config · `3` permission ·
  `4` unsupported/not-implemented.
- **Zero stdio pollution** in `serve`: stdout carries JSON-RPC only;
  everything else goes to stderr.
- Public Apache-2.0 — no billing, tenant or cloud code here. There is no Pro
  edition; see `tuning/docs/commercial-boundary.md`.
- Tune's SMC writes (fans, charge limits) need `sudo`. The GUI elevates through
  `osascript`'s `do shell script … with administrator privileges`. Resolve the
  elevated CLI only with `PrivilegedExecutableResolver`, which requires the
  binary and every parent directory to be root-owned and not group- or
  other-writable. Do not widen it to the unprivileged fallback search: it
  includes `~/.symaira/bin` and Homebrew prefixes, which are user-writable on a
  normal Mac, and a binary planted there could be authenticated into root by the
  user's own password prompt. GUI fan control therefore requires a root-owned
  install (e.g. `/usr/local/bin`); the README documents the trade-off.
- Anything an elevated child writes must be told where to write. It runs under
  `osascript`, which sets no `SUDO_*` variables, so pass `--data-dir` (as the
  fan governor passes `--state`) and restore ownership from the directory owner
  via `StateFilePermissions`, never from `SUDO_UID` alone.

Cross-repo conventions live in the workspace `AGENTS.md` and `ECOSYSTEM.md`,
which are not part of this repository.
