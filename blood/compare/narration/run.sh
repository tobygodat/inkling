#!/bin/bash
# Records the opening of a book through the app's own path, silently, into out/narration/.
#   run.sh <public-domain.txt> <kokoro-v1 folder>
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$HOME/.blood/bin:$PATH"
out="$PWD/out/narration"
mkdir -p "$out"
./speech/ort.sh mac
blood build narrationproof.main -o "$out/narration"
for mode in plain cast; do python3 compare/narration/book.py "$1" "$out/$mode.epub" $mode; done
record() { # plain|cast
  local data; data=$(mktemp -d)
  mkdir -p "$data/InklingVoices"
  cp -R "$2" "$data/InklingVoices/kokoro-v1"
  local ok=0
  INKLING_FAKE_AI=1 INKLING_SILENT_SPEECH=0 INKLING_DATA_DIR="$data" "$out/narration" "$out/$1.epub" "$out/$1.wav" "$1" >"$out/$1.txt" || ok=$?
  rm -rf "$data"
  return $ok
}
record plain "$2" & plain=$!
record cast "$2" & cast=$!
bad=0
wait $plain || bad=1
wait $cast || bad=1
grep -hE '^recorded|takes,|failed' "$out/plain.txt" "$out/cast.txt"
exit $bad
