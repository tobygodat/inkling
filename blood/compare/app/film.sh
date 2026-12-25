#!/bin/bash
# film.sh MOVE|all [dark] [reduced]   Films land in FILM_DIR, or a new temporary folder.
# FILM_MOVES names another list of moves. Set FILM_BUILT=1 to reuse the last Mac build, or FILM_APP to film another one. film.py reads the frames back as numbers.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$HOME/.blood/bin:$PATH"
out=${FILM_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/ink-film.XXXXXX")}
mkdir -p "$out"
out=$(cd "$out" && pwd)
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_SILENT_SPEECH=1
export INKLING_DEMO=bundled INKLING_FIXTURES="${INKLING_FIXTURES:-$PWD/../target/fixtures}"
[[ " $* " != *" dark "* ]] || export INKLING_DARK=1
[[ " $* " != *" reduced "* ]] || export INKLING_REDUCED=1
if [[ ${FILM_BUILT:-0} != 1 && -z ${FILM_APP:-} ]]; then
    blood pkg fetch
    INKLING_BUNDLE_ID=local.inkling.film ./build.sh mac
fi
clang -fobjc-arc -dynamiclib -framework AppKit -framework QuartzCore compare/app/film.m -o "$out/film.dylib"
export FILM_OUT="$out"
one() {
    IFS='|' read -r move size gap before steps <<<"$1"
    move=${move// /}
    dir="$FILM_OUT/$move"
    rm -rf "$dir"
    mkdir -p "$dir"
    INKLING_DATA_DIR="$dir" INKLING_FILM="$move" FILM_SIZE=${size// /} FILM_GAP=${gap// /} FILM_BEFORE=$before FILM_STEPS=$steps \
        timeout 90 env DYLD_INSERT_LIBRARIES="$FILM_OUT/film.dylib" "${FILM_APP:-out/mac/Inkling.app}"/Contents/MacOS/Inkling </dev/null ||
        { echo "$move did not film" >&2; return; }
    ffmpeg -nostdin -y -loglevel error -framerate 60 -i "$dir/%03d.png" -c:v libx264 -threads 2 -crf 15 -pix_fmt yuv420p "$FILM_OUT/$move.mp4"
    echo "$FILM_OUT/$move.mp4"
}
export -f one
# Four at a time. Each move is its own process with its own data.
grep -v '^#' "${FILM_MOVES:-compare/app/moves.txt}" | awk -F'|' -v want=" ${1:-panel} " '{ n=$1; gsub(/ /,"",n) } n!="" && (want==" all " || index(want," " n " "))' |
    tr '\n' '\0' | xargs -0 -n 1 -P 4 bash -c 'one "$0"'
