#!/usr/bin/env bash
set -euo pipefail

export PATH="$HOME/.blood/bin:$PATH"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BLOOD_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

if [ "${1:-}" != "--no-build" ]; then
  echo "==> Building Blood staticlib (markup_bridge)"
  (cd "$BLOOD_DIR" && blood build markup_bridge --emit staticlib --release -o "$SCRIPT_DIR/libmarkup_bridge.a" --emit-header "$SCRIPT_DIR/markup_bridge.h")

  echo "==> Building Swift comparison driver (MarkupCompare)"
  (cd "$SCRIPT_DIR" && swift build -c release)
fi

BIN="$SCRIPT_DIR/.build/release/MarkupCompare"
TMPDIR_RUN="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_RUN"' EXIT

echo "==> Running comparison shards in parallel (specs, real+demo+epub, 8x6250=50k random, 50k+5k edits, 5k+50k bench)"
START_TS=$(date +%s)

"$BIN" --specs > "$TMPDIR_RUN/specs.out" 2>&1 &
P_SPECS=$!
"$BIN" --real > "$TMPDIR_RUN/real.out" 2>&1 &
P_REAL=$!
"$BIN" --edits > "$TMPDIR_RUN/edits.out" 2>&1 &
P_EDITS=$!
"$BIN" --bench > "$TMPDIR_RUN/bench.out" 2>&1 &
P_BENCH=$!

RAND_PIDS=()
for s in 0 1 2 3 4 5 6 7; do
  SEED=$(( (s + 1) * 1158335458633293151 ))
  "$BIN" --rand "$SEED" 6250 > "$TMPDIR_RUN/rand${s}.out" 2>&1 &
  RAND_PIDS+=($!)
done

FAIL=0
for pid in $P_SPECS $P_REAL $P_EDITS $P_BENCH "${RAND_PIDS[@]}"; do
  if ! wait "$pid"; then FAIL=1; fi
done

END_TS=$(date +%s)
echo "==> All shards finished in $((END_TS - START_TS))s"

for name in specs real edits bench; do
  echo "----- $name -----"
  cat "$TMPDIR_RUN/${name}.out"
done

echo "----- random 50,000 aggregate (8 x 6,250) -----"
python3 - "$TMPDIR_RUN" <<'PY'
import sys, re, glob
d = sys.argv[1]
keys = ["docs","utf16_mm","live_mm","ast_struct_mm","ast_range_mm","ast_range_other","ast_delim_mm","reader_text_mm","reader_style_mm","reader_run_mm","ref_note_mm"]
totals = {k: 0 for k in keys}
truth = {"checked": 0, "blood_bad": 0, "swift_bad": 0}
samples = []
for p in sorted(glob.glob(f"{d}/rand*.out")):
    for line in open(p):
        if line.startswith("RANDOM_RESULTS "):
            for k in keys:
                m = re.search(rf"\b{k}=(\d+)", line)
                if m: totals[k] += int(m.group(1))
        elif line.startswith("RAND_RUN_TRUTH:"):
            for k in truth:
                m = re.search(rf"\b{k}=(\d+)", line)
                if m: truth[k] += int(m.group(1))
        elif line.startswith("  RAND_"):
            if len(samples) < 12: samples.append(line.rstrip())
print("RANDOM_50K_TOTAL:", " ".join(f"{k}={totals[k]}" for k in keys))
print("RANDOM_50K_RUN_TRUTH:", " ".join(f"{k}={truth[k]}" for k in truth))
for s in samples:
    print(s)
PY

exit $FAIL
