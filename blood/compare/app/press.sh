#!/bin/bash
# press.sh   How long the slowest Mac presses hold the main thread, off screen at 2x, and when their page is drawn.
# PRESS_RUNS=20 presses each. PRESS_ONLY="open tone" keeps some. PRESS_APP times another build.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/ink-press.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_SILENT_SPEECH=1 INKLING_DATA_DIR="$tmp/data"
export INKLING_DEMO=bundled INKLING_FIXTURES="${INKLING_FIXTURES:-$PWD/../target/fixtures}" INKLING_FILM=press PRESS_RUNS=${PRESS_RUNS:-20}
mkdir "$tmp/data"
clang -O2 -fobjc-arc -dynamiclib -framework AppKit -framework QuartzCore compare/app/press.m -o "$tmp/press.dylib"
echo "load before $(sysctl -n vm.loadavg)"
timeout 100 env DYLD_INSERT_LIBRARIES="$tmp/press.dylib" "${PRESS_APP:-out/mac/Inkling.app}/Contents/MacOS/Inkling" </dev/null >"$tmp/raw.tsv"
echo "load after  $(sysctl -n vm.loadavg)"
[[ -z ${PRESS_RAW:-} ]] || cp "$tmp/raw.tsv" "$PRESS_RAW"
python3 - "$tmp/raw.tsv" <<'X'
import statistics as s, sys
rows = [l.rstrip("\n").split("\t") for l in open(sys.argv[1])]
head, rows = rows[0], rows[1:]
print(f"{'ms':<16}{'runs':>5}{'first frame':>16}{'cpu':>14}{'after':>14}{'page':>14}   median by step")
print(f"{'':<16}{'':>5}{'median worst':>16}{'median worst':>14}{'median worst':>14}{'median worst':>14}")
for name in dict.fromkeys(r[0] for r in rows):
    mine = [r for r in rows if r[0] == name]
    col = lambda k: [float(r[k]) for r in mine]
    pair = lambda k: f"{s.median(col(k)):.1f} {max(col(k)):6.1f}"
    steps = [f"{head[k]} {s.median(col(k)):.1f}" for k in (1, 2, 3)]
    for k in range(8, len(head)):
        a, b = (s.median(float(r[k].split("/")[j]) for r in mine) for j in (0, 1))
        if a + b >= 0.05: steps.append(f"{head[k]} {a:.1f}+{b:.1f}")
    print(f"{name:<16}{len(mine):>5}{pair(4):>16}{pair(5):>14}{pair(6):>14}{pair(7):>14}   {', '.join(steps)}")
X
