#!/bin/sh
# Rebuilds docs/screenshots/mac (or $INKLING_SNAP_OUT) headless and asserts the app's behaviour as it goes.
# Offscreen render, input dispatched inside the app, fake AI, keys in memory, a temp data folder.
set -eu
export PATH=/opt/homebrew/opt/rustup/bin:$PATH
here=$(cd "$(dirname "$0")" && pwd)
out="${INKLING_SNAP_OUT:-$here/../docs/screenshots/mac}"
export INKLING_FIXTURES="${INKLING_FIXTURES:-$here/../target/fixtures}"
"$here/../books/fetch-fixtures.sh" >/dev/null
cargo build --manifest-path "$here/../Cargo.toml" -p inkling-mac --features snap
bin="$here/../target/debug/inkling"
data=$(mktemp -d)
trap 'rm -rf "$data"' EXIT

# Every snap mode uses its own isolated data folder and disjoint output PNG names, so all six
# run in parallel. Fake AI uses a short 5 ms word delay so streaming states still register without
# burning seconds sleeping.
export INKLING_FAKE_DELAY_MS="${INKLING_FAKE_DELAY_MS:-5}"
INKLING_FAKE_AI=1 INKLING_DATA_DIR="$data/fake" "$bin" --snap "$out" &
p1=$!
env -u INKLING_FAKE_AI INKLING_MEMORY_KEYS=1 INKLING_DATA_DIR="$data/nokey" "$bin" --snap "$out" &
p2=$!
INKLING_FAKE_AI=1 INKLING_DATA_DIR="$data/live" "$bin" --snap-live "$out" &
p3=$!
INKLING_FAKE_AI=1 INKLING_DATA_DIR="$data/books" "$bin" --snap-books "$out" &
p4=$!
INKLING_FAKE_AI=1 INKLING_DATA_DIR="$data/account" "$bin" --snap-account "$out" &
p5=$!
GPUI_A11Y_ACTIVE=1 INKLING_FAKE_AI=1 INKLING_DATA_DIR="$data/a11y" "$bin" --snap-a11y "$out" &
p6=$!

failed=0
for pid in "$p1" "$p2" "$p3" "$p4" "$p5" "$p6"; do
  if ! wait "$pid"; then
    failed=1
  fi
done
[ "$failed" -eq 0 ]
echo "ok   a11y-10 every run of mac/snap.sh passed"
