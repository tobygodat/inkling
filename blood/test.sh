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
sync='app.two devices, crashes, lost answers, full disks and unreadable drafts lose no text'
sweep='app.fault cat1+2: systematic write-N crash-before/after, disk-full, perm-denied, short-write, failed-rename in SyncClient.apply and fetch'
part() { # name, then blood test's arguments
  local name=$1; shift
  blood --db "$out/$name.db" test "$@" >"$out/$name.log" 2>&1
  echo $? >"$out/$name.exit"
}
all=(app native core books markup sources server pdftext html feeds importing sync mcp share host)
[[ $# -gt 0 ]] || set -- "${all[@]}"
names=(); rest=()
run() { names+=("$1"); part "$@" & }
for p in "$@"; do
  case $p in
  app)
    # The two slowest tests run beside the others. Whatever --list names is what runs.
    others=(); found=0
    while IFS= read -r test; do
      if [[ $test = "$sync" || $test = "$sweep" ]]; then found=$((found+1)); else others+=(-k "$test"); fi
    done < <(blood --db "$out/list.db" test app --list 2>/dev/null | sed -nE 's/^(app\..*) \(depth .*/\1/p' | sort -u)
    if [[ $found != 2 || ${#others[@]} -eq 0 ]]; then
      run app app --timeout="$sync=120" --timeout="$sweep=120"
    else
      run app-sync app --exact -k "$sync" --timeout="$sync=120"
      run app-sweep app --exact -k "$sweep" --timeout="$sweep=120"
      run app app --exact "${others[@]}"
    fi ;;
  native|core) run "$p" "$p" ;;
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
