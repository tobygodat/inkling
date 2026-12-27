#!/bin/bash
# list.sh NAME=APP [NAME=APP ...]   What a frame costs the main thread while the Mac's lists scroll past a
# thousand articles, off screen at 2x. A frame is 8.3 ms at 120 Hz. The builds take turns.
#   LIST_ROUNDS=5   LIST_STILLS=dir keeps pictures of the first build's lists   INKLING_DARK=1
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/ink-list.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_SILENT_SPEECH=1 INKLING_FILM=list
export INKLING_DEMO=bundled INKLING_FIXTURES="${INKLING_FIXTURES:-$PWD/../target/fixtures}"
clang -O2 -fobjc-arc -dynamiclib -framework AppKit -framework QuartzCore compare/app/list.m -o "$tmp/list.dylib"
run() { INKLING_DATA_DIR=$2 perl -e 'alarm shift; exec @ARGV or die $!' 90 env DYLD_INSERT_LIBRARIES="$tmp/list.dylib" "$1/Contents/MacOS/Inkling" </dev/null; }
mkdir "$tmp/seed"
stills=${LIST_STILLS:-}; unset LIST_STILLS
run "${1#*=}" "$tmp/seed" >/dev/null
python3 - "$tmp/seed/library/library.json" <<'P'
import json, os, sys
d = json.load(open(sys.argv[1])); home = os.path.dirname(sys.argv[1])
articles = [b for b in d["books"] if b["format"] == "Article" and not b["archived"]]
more = ["", ", and What Came of It", " and Other Papers for the Young, with Some Remarks on the Season and a Word about the Weather"]
for n in range(334):
    for k, b in enumerate(articles):
        b = dict(b, id=f"{b['id']}{n}", title=b["title"] + more[(n + k) % 3])
        # Each has a picture of its own, as real ones do.
        if b.get("picture") and n % 4:
            stem, end = os.path.splitext(b["picture"]); mine = f"{stem}-{b['id']}{end}"
            os.path.exists(f"{home}/{mine}") or os.link(f"{home}/{b['picture']}", f"{home}/{mine}"); b["picture"] = mine
        elif b.get("picture"): b["picture"] = None
        if n % 5 == 3: b["position"] = {"chapter": 0, "fraction": 1.0}
        d["books"].append(b)
json.dump(d, open(sys.argv[1], "w"))
P
echo "load before $(sysctl -n vm.loadavg)"
for ((round = 0; round < ${LIST_ROUNDS:-5}; round++)); do
  for pair in "$@"; do
    rm -rf "$tmp/data"; cp -Rc "$tmp/seed" "$tmp/data"
    if [[ $round == 0 && $pair == "$1" && -n $stills ]]; then mkdir -p "$stills"; export LIST_STILLS=$stills; else unset LIST_STILLS; fi
    run "${pair#*=}" "$tmp/data" | sed "s/^/${pair%%=*}	/" >>"$tmp/all"
  done
done
echo "load after  $(sysctl -n vm.loadavg)"
python3 - "$tmp/all" <<'P'
import statistics as s, sys
rows = [l.rstrip("\n").split("\t") for l in open(sys.argv[1])]
print(f"{'ms a frame, median of runs':<30}{'build':<10}{'median':>8}{'95th':>8}{'worst':>8}")
for move in dict.fromkeys((r[1], r[2]) for r in rows):
    for app in dict.fromkeys(r[0] for r in rows):
        mine = [r for r in rows if r[0] == app and (r[1], r[2]) == move]
        print(f"{move[0] + ' ' + move[1] + ' pt a frame':<30}{app:<10}" + "".join(f"{s.median(float(r[k]) for r in mine):>8.2f}" for k in (3, 4, 5)))
P
