#!/bin/bash
# Offline Mac smoke run. Build the exact Walden entries from the fixture
# generator without a full cold Rust build. The paired run uses Rust itself.
set -euo pipefail
export PATH="$HOME/.blood/bin:$PATH"
here=$(mktemp -d)
trap 'rm -rf "$here"' EXIT
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_DATA_DIR="$here"
export INKLING_READER_TEST=1 INKLING_SILENT_SPEECH=1 INKLING_FIXTURES="$here"
python3 blood/compare/app/reader-walden.py "$here/walden.epub"
cd blood
timeout 300 app/snap.sh mac
