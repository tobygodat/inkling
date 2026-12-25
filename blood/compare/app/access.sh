#!/bin/bash
# access.sh [NAME...]   What VoiceOver finds on each Mac screen, what is announced and where Tab goes.
# One text file per walk lands in ACCESS_OUT, or a new temporary folder, with any stills.
# ACCESS_BUILT=1 reuses the last Mac build. ACCESS_CONTRAST, ACCESS_UNCOLOURED and ACCESS_DARK turn those on.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$HOME/.blood/bin:$PATH"
export ACCESS_OUT=${ACCESS_OUT:-$(mktemp -d "${TMPDIR:-/tmp}/ink-access.XXXXXX")}
mkdir -p "$ACCESS_OUT"
ACCESS_OUT=$(cd "$ACCESS_OUT" && pwd)
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_SILENT_SPEECH=1 INKLING_DEMO=bundled INKLING_FILM=access
export INKLING_FIXTURES="${INKLING_FIXTURES:-$PWD/../target/fixtures}"
if [[ ${ACCESS_BUILT:-0} != 1 ]]; then INKLING_BUNDLE_ID=local.inkling.film ./build.sh mac; fi
lib=$(mktemp -d)
data=$(mktemp -d)
trap 'rm -rf "$lib" "$data"' EXIT
clang -fobjc-arc -dynamiclib -framework AppKit compare/app/access.m -o "$lib/access.dylib"
while IFS='|' read -r name steps; do
  name=${name// /}
  [[ -n $name && $name != \#* ]] || continue
  [[ $# -eq 0 || " $* " == *" $name "* ]] || continue
  mkdir "$data/$name"
  while (( $(jobs -rp | wc -l) >= 4 )); do sleep 0.1; done
  ACCESS_LOG="$ACCESS_OUT/$name.txt" ACCESS_STEPS=$steps INKLING_DATA_DIR="$data/$name" \
    perl -e 'alarm shift; exec @ARGV or die $!' 60 env DYLD_INSERT_LIBRARIES="$lib/access.dylib" out/mac/Inkling.app/Contents/MacOS/Inkling </dev/null || echo "$name did not finish" >&2 &
done < compare/app/access.txt
wait
echo "$ACCESS_OUT"
