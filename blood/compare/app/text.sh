#!/bin/bash
# text.sh [PART ...]   Types, selects and scrolls in a 20,000-word draft, an article and a book, off
# screen at 2x, and says what each frame costs the main thread. A frame is 8.3 ms at 120 Hz.
# The parts run side by side. TEXT_FENCE=1 puts a code block in the draft.
# TEXT_PARAGRAPHS=900 makes it 50,000 words, and TEXT_PRESS=455,458 presses those controls first. TEXT_APP times another build.
# TEXT_LINE is the paragraph the draft repeats, with the words "nobody" and "walked beside" in it.
# TEXT_REOPEN=1 closes the draft and opens it again before typing.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/ink-text.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_SILENT_SPEECH=1 INKLING_FILM=text
export INKLING_DEMO=bundled INKLING_FIXTURES="${INKLING_FIXTURES:-$PWD/../target/fixtures}" TEXT_RUNS=${TEXT_RUNS:-20}
clang -O2 -fobjc-arc -dynamiclib -framework AppKit -framework QuartzCore compare/app/text.m -o "$tmp/text.dylib"
[[ $# -gt 0 ]] || set -- "write start" "write middle" "write end" "write mouse" "read article" "read Pride" review broken
for part; do
    dir="$tmp/${part// /-}"
    mkdir "$dir"
    INKLING_DATA_DIR="$dir" TEXT_ONLY="$part" timeout 55 env DYLD_INSERT_LIBRARIES="$tmp/text.dylib" \
        "${TEXT_APP:-out/mac/Inkling.app}/Contents/MacOS/Inkling" </dev/null >"$dir.txt" 2>&1 || echo "$part stopped with $?" >>"$dir.txt" &
done
wait
for part; do echo; echo "== $part"; cat "$tmp/${part// /-}.txt"; done
