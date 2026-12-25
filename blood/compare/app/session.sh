#!/bin/bash
# session.sh [SEED ...]   A day's use of the Mac app in about a minute: 300 random moves for each seed,
# side by side, off screen. Each seed quits in the middle, then opens the same library twice more: once
# killed outright, once to see that all of it still opens. Prints memory at the same quiet place six
# times on the way, threads, and what held the main thread longest. No seed picks two and prints them.
#   SESSION_MOVES=300   moves in the first run      SESSION_APP=path   another build
#   SESSION_CHECK=zombies|leaks                     SESSION_KEEP=dir   leave the logs and libraries there
#   SESSION_SECONDS=150 longest the first run takes SESSION_LOOK=cmd   run on it before it quits, PID filled in
#   SESSION_SYNC=1      may sign in too. The headless server then keeps every book in memory, so the figures are its own.
set -uo pipefail
cd "$(dirname "$0")/../.."
tmp=${SESSION_KEEP:-$(mktemp -d "${TMPDIR:-/tmp}/ink-session.XXXXXX")}
mkdir -p "$tmp"
[[ -n ${SESSION_KEEP:-} ]] || trap 'rm -rf "$tmp"' EXIT
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_SILENT_SPEECH=1 INKLING_MEMORY_KEYS=1 INKLING_FILM=session
export INKLING_DEMO=bundled INKLING_FIXTURES="${INKLING_FIXTURES:-$PWD/../target/fixtures}"
[[ -f $INKLING_FIXTURES/walden.epub ]] || { echo "No walden.epub in $INKLING_FIXTURES. Run books/fetch-fixtures.sh." >&2; exit 1; }
app="${SESSION_APP:-out/mac/Inkling.app}/Contents/MacOS/Inkling"
clang -O2 -fobjc-arc -dynamiclib -framework AppKit -framework QuartzCore compare/app/session.m -o "$tmp/session.dylib" || exit 1
[[ $# -gt 0 ]] || set -- $RANDOM $RANDOM
[[ ${SESSION_CHECK:-} != zombies ]] || export NSZombieEnabled=YES
# The app looks at itself, because leaks --atExit would take the place of the library loaded here.
[[ ${SESSION_CHECK:-} != leaks ]] || export MallocStackLogging=lite SESSION_LOOK="leaks PID"
run() { # seed, moves, seconds, name
  env SESSION_SEED=$1 SESSION_MOVES=$2 SESSION_LOG="$tmp/$1/$4.moves" INKLING_DATA_DIR="$tmp/$1/data" DYLD_INSERT_LIBRARIES="$tmp/session.dylib" \
    timeout -s KILL "$3" "$app" </dev/null >"$tmp/$1/$4.txt" 2>&1
}
one() {
  local seed=$1 bad=0 r
  mkdir -p "$tmp/$seed/data"
  run "$seed" "${SESSION_MOVES:-300}" "${SESSION_SECONDS:-150}" day; r=$?
  [[ $r == 0 ]] || { bad=1; echo "the day stopped with $r, after:" >>"$tmp/$seed/day.txt"; tail -4 "$tmp/$seed/day.moves" >>"$tmp/$seed/day.txt"; }
  if [[ -z ${SESSION_CHECK:-} ]]; then
    run "$seed" 9999 $((4 + seed % 4)) killed 2>/dev/null; r=$?
    [[ $r == 137 ]] || { bad=1; echo "stopped with $r before it was killed" >>"$tmp/$seed/day.txt"; }
    find "$tmp/$seed/data" -name '*.json' -print0 | xargs -0 -n 1 python3 -c 'import json,sys; json.load(open(sys.argv[1]))' 2>>"$tmp/$seed/day.txt" || bad=1
    run "$seed" 20 60 again; r=$?
    [[ $r == 0 ]] || { bad=1; echo "opening it again stopped with $r" >>"$tmp/$seed/day.txt"; }
  fi
  return $bad
}
jobs=()
for seed; do one "$seed" & jobs+=($!); done
status=0
for job in "${jobs[@]}"; do wait "$job" || status=1; done
for seed; do echo; echo "== seed $seed"; cat "$tmp/$seed/day.txt"; done
exit $status
