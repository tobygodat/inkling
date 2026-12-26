#!/bin/bash
# Moves made-up data folders between the original app and the Blood one, both ways, and compares
# every stored field. INKLING_FIXTURES=generated uses only synthetic books and demo artwork.
#   blood/compare/migrate/data/run.sh [SEEDS] [FIRST SEED]
set -euo pipefail
cd "$(dirname "$0")"
root=$PWD/../../../..
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.blood/bin:$PATH"
fixtures=${INKLING_FIXTURES:-$root/target/fixtures}
core=$root/apple/InklingCore/Sources/InklingCore
mkdir -p out/swift
if [[ -z ${SKIP_BUILD:-} ]]; then
  "$root/blood/speech/ort.sh" mac
  (cd rust && CARGO_TARGET_DIR="$PWD/../out/target" cargo build --release --quiet)
  # One module, so the app's file needs no InklingCore, and the voices need no model.
  sed '/^import InklingCore/d' "$root/apple/Inkling/Reader/NarrationProfile.swift" >out/swift/NarrationProfile.swift
  sed '/^\/\/\/ The only network operation/,$d' "$core/NarrationEngine.swift" >out/swift/NarrationTake.swift
  sources=()
  for file in SourceAddress SharedArticle SourceEntry BookmarkExport SubscriptionFeed SourceCatalog SourceLibrary SourceNetwork \
    SourceImporter PictureFetcher RaindropSource NotionSource ReadwiseSource ReadingHistory ReadingScope BookRender BookRenderStore; do
    sources+=("$core/$file.swift")
  done
  xcrun swiftc -O -parse-as-library ../../sources/stubs.swift "${sources[@]}" out/swift/*.swift swift/main.swift -o out/original-swift
  (cd "$root/blood" && blood build migratedata.main --release -o compare/migrate/data/out/blood)
fi
export INKLING_FAKE_AI=1 INKLING_SNAPSHOTS=YES
exec python3 migrate.py "$PWD/out" "$fixtures" "$root/apple/Demo" "${1:-20}" "${2:-1}"
