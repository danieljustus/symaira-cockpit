#!/bin/bash
# Runs a cargo-fuzz target of this workspace (issue #485).
#   fuzz/run.sh [target] [-- libFuzzer options]     e.g. fuzz/run.sh list_archive -- -max_total_time=300
# Findings land in fuzz/artifacts/<target>/, the growing corpus in fuzz/corpus/<target>/
# (both ignored); fuzz/seeds/<target>/ stays read-only input.
set -euo pipefail
cd "$(dirname "$0")"
target="${1:-list_archive}"
[ $# -gt 0 ] && shift
[ "${1:-}" = "--" ] && shift
# The workspace release profile uses thin LTO and strips symbols, which drops most of the
# coverage instrumentation from dependencies; fuzz builds turn both off.
export CARGO_PROFILE_RELEASE_LTO=false CARGO_PROFILE_RELEASE_STRIP=none
# sevenz-rust2 also builds a cdylib; macOS refuses its unresolved sanitizer-coverage
# symbols at link time, which the fuzz binary itself provides at run time.
if [ "$(uname -s)" = Darwin ]; then
    export RUSTFLAGS="${RUSTFLAGS:-} -Clink-arg=-undefined -Clink-arg=dynamic_lookup"
fi
# Stable Rust has no sanitizers; with a nightly toolchain pass e.g. `+nightly` via CARGO_FUZZ_TOOLCHAIN.
mkdir -p "corpus/$target"
if [ -n "${CARGO_FUZZ_TOOLCHAIN:-}" ]; then
    exec cargo "$CARGO_FUZZ_TOOLCHAIN" fuzz run -s address "$target" "corpus/$target" "seeds/$target" -- "$@"
fi
exec cargo fuzz run -s none "$target" "corpus/$target" "seeds/$target" -- "$@"
