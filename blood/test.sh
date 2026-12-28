#!/bin/bash
# Every Blood test, split into parts that run side by side.
#   blood/test.sh            everything
#   blood/test.sh app sync   only these packages
# A second `blood test` in one checkout cancels the first, so each part keeps its own store.
set -uo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.blood/bin:$PATH"
out=out/test
mkdir -p "$out"
# The fault tests flush thousands of small files and simulate their crashes in code. On a real disk
# those flushes queue behind each other, so on a Mac the temp folder is a RAM disk while this runs.
if [[ $(uname) = Darwin && -z ${INKLING_TEST_DISK:-} ]] && disk=$(hdiutil attach -nomount ram://1048576 2>/dev/null); then
  disk=${disk%%[[:space:]]*}
  ram=$(mktemp -d)
  leave() {
    for _ in 1 2 3 4 5; do
      umount -f "$ram" 2>/dev/null
      if diskutil eject "$disk" >/dev/null 2>&1; then rmdir "$ram"; return; fi
      sleep 1
    done
    echo "The test RAM disk $disk is still attached at $ram" >&2
  }
  trap leave EXIT
  if newfs_hfs -v inkling-test "$disk" >/dev/null && mount -t hfs -o nobrowse "$disk" "$ram"; then export TMPDIR="$ram/"; fi
fi
# The speech tests link ONNX Runtime, which a fresh checkout doesn't have.
[[ $(uname) != Darwin ]] || ./speech/ort.sh mac || exit 1
[[ $(uname) != Darwin ]] || bash app/resvg.sh mac || exit 1
# Without this a test of what the app remembers would keep it in this Mac's own preferences, and find it there next time.
export INKLING_FAKE_AI=1
# A test that listens to a book must not be heard.
export INKLING_SILENT_SPEECH=1
# The note-link tests flush to the real disk, as they fail on the RAM one. Alone they take 6 to 12 s, but beside the
# other parts they can pass the default 30 s. CI allows the same.
export BLOOD_TEST_TIMEOUT_MS=${BLOOD_TEST_TIMEOUT_MS:-120000}
part() { # name, then blood test's arguments
  local name=$1; shift
  blood --db "$out/$name.db" test "$@" >"$out/$name.log" 2>&1
  echo $? >"$out/$name.exit"
}
all=(app native core books markup sources server pdftext html feeds importing sync mcp share host speech rendering)
[[ $# -gt 0 ]] || set -- "${all[@]}"
names=(); rest=()
run() { names+=("$1"); part "$@" & }
for p in "$@"; do
  case $p in
  app|native|core) run "$p" "$p" ;;
  *) rest+=("$p") ;;
  esac
done
if [[ ${#rest[@]} -gt 0 ]]; then run rest "${rest[@]}"; fi
wait
bad=0
for n in "${names[@]}"; do
  echo "$n: $(grep 'picked=' "$out/$n.log" | tail -1)"
  if [[ $(cat "$out/$n.exit") != 0 ]]; then bad=1; tail -30 "$out/$n.log"; fi
done
exit $bad
