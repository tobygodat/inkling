#!/bin/bash
# pace.sh NAME=APP [NAME=APP ...]   How long the iPhone app's main thread is held, launch by launch.
# Runs on your own booted simulator (PACE_UDID) and takes the builds in turn, so load falls on all of
# them alike. An APP is a simulator bundle, Blood's or Swift's, built with its own bundle ID.
# PACE_ROUNDS=7 launches of each. PACE_ONLY="book inbox" picks journeys; "session", "mixed-SEED" and "wild-SEED" are
# only run when asked for. PACE_KEEP=FILE keeps
# every line. "work" is the main thread's own time in its longest turn, "held" is by the clock.
set -euo pipefail
cd "$(dirname "$0")/../.."
udid=${PACE_UDID:?}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/ink-pace.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
xcrun -sdk iphonesimulator clang -O2 -fobjc-arc -dynamiclib -target "$(uname -m)-apple-ios26.0-simulator" \
  -framework UIKit -framework Foundation -framework CoreFoundation -framework CoreGraphics -framework QuartzCore compare/app/pace.m -o "$tmp/pace.dylib"
export SIMCTL_CHILD_INKLING_SNAPSHOTS=YES SIMCTL_CHILD_INKLING_FAKE_AI=1 SIMCTL_CHILD_INKLING_SILENT_SPEECH=1 SIMCTL_CHILD_INKLING_APPEARANCE=light

names=() ids=()
for pair in "$@"; do
  app=${pair#*=}
  names+=("${pair%%=*}"); ids+=("$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")")
  xcrun simctl install "$udid" "$app"
done

# One library for every build: the demo, and the same with a thousand articles in the Inbox.
if [[ ! -d ${PACE_SEED:-$tmp/seed} ]]; then
  SIMCTL_CHILD_INKLING_DATA_DIR="${PACE_SEED:-$tmp/seed}" SIMCTL_CHILD_INKLING_DEMO="$PWD/../apple/Demo" SIMCTL_CHILD_INKLING_FIXTURES="$PWD/../target/fixtures" \
    xcrun simctl launch "$udid" "${ids[0]}" >/dev/null
  sleep 12
  xcrun simctl terminate "$udid" "${ids[0]}"
fi
cp -Rc "${PACE_SEED:-$tmp/seed}" "$tmp/demo"
cp -Rc "$tmp/demo" "$tmp/long"
python3 - "$tmp/long/library/library.json" <<'P'
import json, os, sys
d = json.load(open(sys.argv[1]))
articles = [b for b in d["books"] if b["format"] == "Article" and not b["archived"]]
more = ["", ", and What Came of It", " and Other Papers for the Young, with Some Remarks on the Season"]
d["books"] += [dict(b, id=f"{b['id']}{n}", title=b["title"] + more[n % 7 % 3]) for n in range(334) for b in articles]
# Each has a picture of its own, as real ones do.
home = os.path.dirname(sys.argv[1])
for b in d["books"][-1002:]:
    if b.get("picture"):
        stem, end = os.path.splitext(b["picture"]); mine = f"{stem}-{b['id']}{end}"
        os.path.exists(f"{home}/{mine}") or os.link(f"{home}/{b['picture']}", f"{home}/{mine}"); b["picture"] = mine
json.dump(d, open(sys.argv[1], "w"))
P

# Points on the 402 pt page of an iPhone 17 Pro.
library=130,818 inbox=51,818 ask=201,807 back=38,84
script() {
  case $1 in
    book) echo "tap:library:$library:700 page:open-book:200,365:3500 scroll:book-down:50:70 rest:300 scroll:book-down-fast:150:70 rest:300 scroll:book-up:-50:70 rest:300 scroll:book-up-fast:-150:120 still:save-place:1000 tap:leave-book:$back:900 page:reopen-book:200,365:3000" ;;
    fresh) echo "tap:-:$library:700 page:-:200,365:3500 scroll:first-up:-50:70 rest:200 scroll:first-up-fast:-150:400 rest:900" ;;
    article) echo "page:open-article:200,200:1500 scroll:article-down:50:70 rest:300 scroll:article-up:-50:70 rest:900 tap:ask-on-page:$ask:1200" ;;
    inbox) echo "scroll:list-down:30:60 rest:200 scroll:list-down-fast:120:90 rest:200 scroll:list-up-fast:-120:90 rest:400 tap:tab-away:$library:700 tap:tab-back:$inbox:700 tap:filter:110,138:700 tap:-:30,138:700 page:open-from-long:200,200:1500 scroll:-:50:20 still:save-place-long:1000" ;;
    ask) echo "tap:ask-first:$ask:1500" ;;
    # Eight times round a long book, an article and the lists: what is still held at the end.
    session) for n in 1 2 3 4 5 6 7 8; do
        echo "tap:-:$library:400 page:-:200,365:1500 scroll:-:150:60 scroll:-:-150:60 tap:round-$n:$back:700 tap:-:$inbox:400 page:-:200,200:700 scroll:-:50:30 tap:-:$back:600"
      done | tr '\n' ' ' ;;
    # The same random reading for every build from one seed, with memory warnings and time in the background.
    mixed-*) python3 - "${1#*-}" "$library" "$inbox" "$back" <<'P' ;;
import random, sys
seed, library, inbox, back = sys.argv[1:]
r = random.Random(int(seed)); out = []
for n in range(1, 16):
    if r.random() < .5: out += [f"tap:-:{library}:400", "page:-:200,365:1000"]
    else: out += [f"tap:-:{inbox}:400", "page:-:200,200:700"]
    for _ in range(r.randint(1, 3)): out.append(f"scroll:-:{r.choice([-150, -50, 50, 150])}:{r.randint(5, 40)}")
    out += r.choice([[], [], ["warn:-:200"], ["away:-:300"], ["away:-:100", "warn:-:100"]])
    out.append(f"tap:round-{n}:{back}:500")
print(*out)
P
    # Touches anywhere at all, for what falls over rather than for its times.
    wild-*) python3 - "${1#*-}" <<'P' ;;
import random, sys
r = random.Random(int(sys.argv[1])); out = []
for n in range(1, 171):
    k = r.random()
    if k < .8: out.append(f"tap:{'touch-%d' % n if n % 17 == 0 else '-'}:{r.randint(5, 397)},{r.choice([r.randint(50, 860), 84, 818])}:{r.choice([20, 100, 400])}")
    elif k < .93: out.append(f"scroll:-:{r.choice([-200, -50, 50, 200])}:{r.randint(5, 30)}")
    else: out.append(r.choice(["warn:-:20", "away:-:20"]))
print(*out)
P
  esac
}
echo "load before $(sysctl -n vm.loadavg)"
for ((round = 0; round < ${PACE_ROUNDS:-7}; round++)); do
  for journey in ${PACE_ONLY:-book fresh article inbox ask}; do
    for k in "${!names[@]}"; do
      seed=demo; [[ $journey != inbox ]] || seed=long
      rm -rf "$tmp/data"; cp -Rc "$tmp/$seed" "$tmp/data"; rm -f "$tmp/raw"
      SIMCTL_CHILD_DYLD_INSERT_LIBRARIES="$tmp/pace.dylib" SIMCTL_CHILD_INKLING_DATA_DIR="$tmp/data" \
        SIMCTL_CHILD_PACE_OUT="$tmp/raw" SIMCTL_CHILD_PACE_SCRIPT="$(script $journey)" \
        timeout 90 xcrun simctl launch --console "$udid" "${ids[$k]}" >"$tmp/log" 2>&1 </dev/null || { [[ -s $tmp/raw ]] || tail -5 "$tmp/log" >&2; }
      grep -q ^end "$tmp/raw" || echo "  ${names[$k]} stopped early in $journey" >&2
      sed "s/^launch/launch-$journey/; s/^end/end-$journey/; s/^/${names[$k]}	/" "$tmp/raw" >>"$tmp/all"
    done
  done
done
echo "load after  $(sysctl -n vm.loadavg)"
[[ -z ${PACE_KEEP:-} ]] || cp "$tmp/all" "$PACE_KEEP"
python3 - "$tmp/all" <<'P'
import statistics as s, sys
rows = [l.rstrip("\n").split("\t") for l in open(sys.argv[1])]
for r in rows:
    if r[1].startswith("#"): print(*r)
rows = [r for r in rows if len(r) == 9]
apps = list(dict.fromkeys(r[0] for r in rows))
print(f"{'ms, median (low-high)':<22}{'build':<8}{'longest work':>20}{'next':>7}{'all work':>9}{'>8.3':>6}{'longest held':>20}{'shown':>20}{'MB':>7}")
for move in dict.fromkeys(r[1] for r in rows):
    for app in apps:
        mine = [r for r in rows if r[0] == app and r[1] == move]
        if not mine: continue
        col = lambda k: [float(r[k]) for r in mine]
        spread = lambda k: f"{s.median(col(k)):.1f} ({min(col(k)):.1f}-{max(col(k)):.1f})"
        seen = spread(7) if max(col(7)) > 0 else ""
        print(f"{move:<22}{app:<8}{spread(3):>20}{s.median(col(4)):>7.1f}{s.median(col(5)):>9.0f}{s.median(col(6)):>6.0f}{spread(2):>20}{seen:>20}{s.median(col(8)):>7.0f}")
P
