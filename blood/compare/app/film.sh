#!/bin/bash
# film.sh MOVE [dark] [reduced]   Set FILM_BUILT=1 to reuse the last Mac build.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$HOME/.blood/bin:$PATH"
dir=$(mktemp -d "${TMPDIR:-/tmp}/ink-film.XXXXXX")
echo "$dir"
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_SILENT_SPEECH=1 INKLING_DATA_DIR="$dir"
export INKLING_DEMO=bundled INKLING_FIXTURES="${INKLING_FIXTURES:-$PWD/../target/fixtures}"
if [[ ${FILM_BUILT:-0} != 1 ]]; then
    blood pkg fetch
    INKLING_BUNDLE_ID=local.inkling.film ./build.sh mac
fi
clang -fobjc-arc -dynamiclib -framework AppKit -framework QuartzCore compare/app/film.m -o "$dir/film.dylib"
[[ " $* " != *" dark "* ]] || export INKLING_DARK=1
[[ " $* " != *" reduced "* ]] || export INKLING_REDUCED=1
timeout 90 env DYLD_INSERT_LIBRARIES="$dir/film.dylib" INKLING_FILM="${1:-panel}" out/mac/Inkling.app/Contents/MacOS/Inkling
ffmpeg -loglevel error -framerate 60 -i "$dir/%03d.png" -c:v libx264 -threads 3 -crf 15 -pix_fmt yuv420p "$dir/${1:-panel}.mp4"
echo "$dir/${1:-panel}.mp4"
