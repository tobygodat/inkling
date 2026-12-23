#!/usr/bin/env bash
# Unattended macOS verification script for `blood/importing` and `blood/compare/importing`:
#   1. Runs all 13 `blood test importing` tests (including the 3 CoreGraphics PDF tests).
#   2. Builds the Apple `compare_importing.main` worker (NSURLSession + CoreGraphics).
#   3. Compares all existing macOS system PDFs from `blood/compare/pdf/system.list`
#      (including `prepare` + `open` parser-upgrade) and the lifecycle suite via NSURLSession.
#
# Run locally on macOS or via `blood/ci/mac-run.sh imports 'blood/compare/importing/run-macos.sh'`.
set -euo pipefail

export PATH="$HOME/.blood/bin:/opt/homebrew/opt/rustup/bin:/opt/homebrew/bin:$HOME/.cargo/bin:$PATH"
export CARGO_PROFILE_DEV_DEBUG=0
export CARGO_BUILD_JOBS=8

REPO_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
OUT_DIR="${OUT:-$REPO_ROOT/blood/compare/importing/target}"
mkdir -p "$OUT_DIR" "$REPO_ROOT/blood/compare/importing/target"

LOG="$OUT_DIR/macos-importing.log"
exec > >(tee "$LOG") 2>&1

echo "=== macOS environment ==="
sw_vers
blood --version
cargo --version

echo "=== blood pkg fetch & blood test importing (all 13 tests incl. CoreGraphics) ==="
(cd "$REPO_ROOT/blood" && blood pkg fetch && blood test importing)

echo "=== build Apple compare_importing.main worker ==="
(cd "$REPO_ROOT/blood" && blood build compare_importing.main -o compare/importing/target/compare_importing)

echo "=== build compare-importing-driver ==="
cargo build --manifest-path "$REPO_ROOT/blood/compare/importing/rust/Cargo.toml" \
  --target-dir "$REPO_ROOT/blood/compare/importing/target/cargo"

echo "=== run System PDFs (all existing from system.list) & Lifecycle via NSURLSession ==="
"$REPO_ROOT/blood/compare/importing/target/cargo/debug/compare-importing-driver" \
  "$REPO_ROOT/blood/compare/importing/target/compare_importing" \
  "$REPO_ROOT/blood/compare/importing/target" \
  pdfs lifecycle

if [ -z "${KEEP_TARGET:-}" ]; then
  rm -rf "$REPO_ROOT/blood/compare/importing/target"
fi
echo "=== macOS importing verification complete ==="
