#!/bin/bash
# Offline Mac smoke run (or paired Swift + Blood Mac comparison when INKLING_PAIRED=1).
# Build the exact Walden entries from the fixture generator without a full cold Rust build.
set -euo pipefail
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$HOME/.blood/bin:$PATH"
if ! command -v timeout >/dev/null; then
  timeout() { perl -e 'alarm shift; exec @ARGV or die $!' "$@"; }
fi
here=$(mktemp -d)
trap 'rm -rf "$here"' EXIT
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_DATA_DIR="$here"
export INKLING_READER_TEST=1 INKLING_SILENT_SPEECH=1

if [[ ${INKLING_PAIRED:-0} == 1 ]]; then
  : "${OUT:?set by mac-run.sh}"
  export INKLING_CORE_TARGETS=aarch64-apple-darwin PROFILE=ci
  timeout 180 rustup toolchain install
  timeout 1100 apple/core.sh
  mkdir -p target/fixtures
  MACOSX_DEPLOYMENT_TARGET=26.0 timeout 420 cargo run -q -p inkling-books --profile ci \
    --target aarch64-apple-darwin --example walden -- target/fixtures/walden.epub
  timeout 420 books/fetch-fixtures.sh
  status=0
  snap_swift="${RUNNER_TEMP:-$here}/swift"
  INKLING_SNAP_OUT="$snap_swift" timeout 420 apple/snap.sh mac \
    'everyScreenInLightAndDark()' 'chaptersAndFootnotes()' 'aLookIsKeptAndRedrawsTheReader()' 'listeningFollowsThePassage()' || status=$?
  mkdir -p "$OUT/swift"
  for file in "$snap_swift/mac/"{light,dark}-{inbox,reader-footnotes,reader-chapters,reader-listening,reader-sepia,contents,appearance}.png; do
    if [[ -e $file ]]; then ditto "$file" "$OUT/swift/${file##*/}"; fi
  done
  cd blood
  blood pkg fetch
  blood check && blood test app || status=$?
  timeout 300 app/snap.sh mac || status=$?
  exit "$status"
fi

export INKLING_FIXTURES="$here"
python3 blood/compare/app/reader-walden.py "$here/walden.epub"
cd blood
timeout 300 app/snap.sh mac
