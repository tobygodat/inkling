#!/bin/sh
set -eu
DIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$DIR/../../.." && pwd)
BLOOD_DIR="$REPO/blood"
OUT="$DIR/out"
SRC="$REPO/apple/InklingCore/Sources/InklingCore"

export PATH="$HOME/.blood/bin:$PATH"
mkdir -p "$OUT"

echo "==> Building Blood staticlib (compare_sources)..."
(cd "$BLOOD_DIR" && blood build compare_sources --release --emit staticlib --emit-header "$OUT/compare_sources.h" -o "$OUT/libcompare_sources.a")

echo "==> Compiling Swift differential driver against original InklingCore sources..."
xcrun swiftc -O \
    -parse-as-library \
    -import-objc-header "$OUT/compare_sources.h" \
    "$DIR/stubs.swift" \
    "$SRC/SourceAddress.swift" \
    "$SRC/SharedArticle.swift" \
    "$SRC/SourceEntry.swift" \
    "$SRC/BookmarkExport.swift" \
    "$SRC/SubscriptionFeed.swift" \
    "$SRC/SourceCatalog.swift" \
    "$SRC/SourceLibrary.swift" \
    "$SRC/SourceNetwork.swift" \
    "$SRC/SourceImporter.swift" \
    "$SRC/PictureFetcher.swift" \
    "$SRC/RaindropSource.swift" \
    "$SRC/NotionSource.swift" \
    "$SRC/ReadwiseSource.swift" \
    "$SRC/ReadingHistory.swift" \
    "$SRC/ReadingScope.swift" \
    "$DIR/main.swift" \
    "$OUT/libcompare_sources.a" \
    -o "$OUT/compare_sources"

echo "==> Running differential comparisons (fixtures + 60,000+ random inputs)..."
"$OUT/compare_sources"
