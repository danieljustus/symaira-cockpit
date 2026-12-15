# Fuzz targets

`list_archive` feeds arbitrary bytes to `symcockpit_ffi::list_archive`, the archive listing
the Quick Look extension runs on any file a user selects (ZIP, TAR, 7z headers parsed by
`zip`, `tar` and `sevenz-rust2`). It fails on a panic, on a hang past libFuzzer's timeout and
on any answer outside the documented JSON shape (`ok` plus `entries` or `error`).

```bash
cargo install cargo-fuzz        # once
fuzz/run.sh list_archive -- -max_total_time=300
```

`run.sh` turns off the workspace's LTO and symbol stripping for the fuzz build (they remove
most coverage instrumentation) and adds the macOS linker flags `sevenz-rust2`'s cdylib needs.
It runs on stable Rust without a sanitizer; set `CARGO_FUZZ_TOOLCHAIN=+nightly` to run under
AddressSanitizer. A crash input lands in `fuzz/artifacts/list_archive/`; turn it into a
regression test in `crates/symcockpit-ffi/src/tests.rs` before fixing.

The crate is a workspace member outside `default-members`, so it shares `Cargo.lock` and
Dependabot updates, while plain `cargo build`, `cargo test` and `cargo clippy` skip it.
CI checks that it still compiles (`cargo check -p symcockpit-fuzz --locked`).
