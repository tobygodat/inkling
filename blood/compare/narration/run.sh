#!/bin/bash
# Three two-minute recordings made through the app's own path, silently, into out/narration/.
#   run.sh <public-domain.txt> <little-women.txt> <kokoro-v1 folder>
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$HOME/.blood/bin:$PATH"
out="$PWD/out/narration"
mkdir -p "$out"
./speech/ort.sh mac
blood build narrationproof.main -o "$out/narration"
python3 compare/narration/book.py "$1" "$out/plain.epub" plain
python3 compare/narration/book.py "$1" "$out/cast.epub" cast
python3 compare/narration/book.py "$2" "$out/other.epub" other
record() { # name, plain|cast, voices, live or nothing
  local name=$1 voices=$3 ok=0 data
  data=$(mktemp -d)
  mkdir -p "$data/InklingVoices"
  cp -R "$voices" "$data/InklingVoices/kokoro-v1"
  INKLING_FAKE_AI=1 INKLING_SILENT_SPEECH=0 INKLING_DATA_DIR="$data" "$out/narration" "$out/$name.epub" "$out/$name.wav" "$2" ${4:-} >"$out/$name.txt" || ok=$?
  rm -rf "$data"
  return $ok
}
record plain plain "$3" & plain=$!
record cast cast "$3" live & cast=$!
bad=0
wait $plain || bad=1
wait $cast || bad=1
record other cast "$3" live || bad=1
grep -hE '^recorded|takes,|failed' "$out/plain.txt" "$out/cast.txt" "$out/other.txt"
exit $bad
