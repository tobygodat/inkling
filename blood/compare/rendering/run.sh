#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$DIR/../../.." && pwd)"
BLOOD_DIR="$REPO/blood"
SRC="$REPO/apple/InklingCore/Sources/InklingCore"
OUT="$DIR/out"

export PATH="$HOME/.blood/bin:$PATH"
mkdir -p "$OUT"

echo "==> Building Blood driver (compare_rendering)..."
(cd "$BLOOD_DIR" && blood build compare_rendering.main --release -o "$OUT/compare_rendering_blood")

echo "==> Building Swift driver against original BookRender*.swift..."
xcrun swiftc -O \
    -parse-as-library \
    "$SRC/BookRender.swift" \
    "$SRC/BookRenderStore.swift" \
    "$SRC/BookRenderCoordinator.swift" \
    "$DIR/main.swift" \
    -o "$OUT/compare_rendering_swift"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "==> Comparing SHA-256 hashes (bookIDs, fingerprints, segment keys)..."
"$OUT/compare_rendering_blood" check-hashes > "$TMP/blood.hashes"
"$OUT/compare_rendering_swift" check-hashes > "$TMP/swift.hashes"
diff -u "$TMP/swift.hashes" "$TMP/blood.hashes"
echo "hashes: 0 mismatches ($(wc -l < "$TMP/swift.hashes" | tr -d ' ') vectors)"

echo "==> Direction 1: Swift writes -> Blood reads, resumes, repairs -> Swift verifies..."
"$OUT/compare_rendering_swift" write-partial "$TMP/s2b"
"$OUT/compare_rendering_blood" verify-and-finish "$TMP/s2b" | tee "$TMP/s2b.blood"
grep -q "mismatches=0" "$TMP/s2b.blood"
"$OUT/compare_rendering_swift" verify-finished "$TMP/s2b"

echo "==> Direction 2: Blood writes -> Swift reads, resumes, repairs -> Blood verifies..."
"$OUT/compare_rendering_blood" write-partial "$TMP/b2s"
"$OUT/compare_rendering_swift" verify-and-finish "$TMP/b2s"
"$OUT/compare_rendering_blood" verify-finished "$TMP/b2s" | tee "$TMP/b2s.blood"
grep -q "mismatches=0" "$TMP/b2s.blood"

echo "==> Comparing on-disk folder layout and raw audio container bytes (s2b vs b2s)..."
(cd "$TMP/s2b/books" && find . -type f | sort) > "$TMP/s2b.files"
(cd "$TMP/b2s/books" && find . -type f | sort) > "$TMP/b2s.files"
diff -u "$TMP/s2b.files" "$TMP/b2s.files"
audio_files=0
while IFS= read -r rel; do
    case "$rel" in
        */manifest.json) ;;
        *)
            cmp -s "$TMP/s2b/books/$rel" "$TMP/b2s/books/$rel"
            audio_files=$((audio_files + 1))
            ;;
    esac
done < "$TMP/s2b.files"
echo "layout & audio containers: 0 mismatches ($audio_files segment files byte-identical)"
echo "ALL CROSS-READING CHECKS PASSED"
