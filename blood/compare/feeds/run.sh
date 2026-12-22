#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
export PATH="$HOME/.blood/bin:$PATH"
export BLOOD_WASM_LD="${BLOOD_WASM_LD:-$HOME/.rustup/toolchains/1.99.1-aarch64-apple-darwin/lib/rustlib/aarch64-apple-darwin/bin/gcc-ld/wasm-ld}"

echo "Building release wasm32-unknown-unknown module..."
mkdir -p "$ROOT/blood/out"
(cd "$ROOT/blood" && blood build feeds_wasm --release --opt 3 --target wasm32-unknown-unknown --emit cdylib -o out/feeds_wasm.wasm)

echo "Running fixtures + public corpora + 50k feeds + 50k messages comparison..."
TZ=UTC bun run "$ROOT/blood/compare/feeds/compare.ts"

echo "Running 1 MB feed and 1 MB message benchmark under Node..."
TMP_BENCH="$(mktemp /tmp/feeds_bench.XXXXXX.mjs)"
trap 'rm -f "$TMP_BENCH"' EXIT
bun build --target=node "$ROOT/blood/compare/feeds/bench.ts" --outfile="$TMP_BENCH" >/dev/null
(cd "$ROOT" && node "$TMP_BENCH")
