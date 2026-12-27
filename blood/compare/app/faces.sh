#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$HOME/.blood/bin:$PATH"
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_SHARE=NO
export INKLING_BUNDLE_ID=com.tobygodat.inkling.facesproof
temp=$(mktemp -d)
export INKLING_DATA_DIR="$temp"
id=${INKLING_PROOF_DEVICE:-}
cleanup() {
  if [[ -n $id && -z ${INKLING_PROOF_DEVICE:-} ]]; then
    xcrun simctl shutdown "$id" || true
    xcrun simctl delete "$id"
  fi
  rm -rf "$temp"
}
trap cleanup EXIT
blood pkg fetch
./build.sh sim
ditto out/sim/Inkling.app "$temp/Inkling.app"
xcrun --sdk iphonesimulator clang -target arm64-apple-ios26.0-simulator -fblocks -fobjc-arc \
  compare/app/faces.m app/note_disk.c app/note_stream.c app/place_map.c app/plate_address.c native/blocks.c speech/ort.c \
  out/sim/phone.a speech/.ort/sim/libonnxruntime.a \
  -framework PhotosUI -framework UniformTypeIdentifiers -framework AuthenticationServices \
  -framework Foundation -framework UIKit -framework QuartzCore -framework CoreText -framework CoreGraphics \
  -framework ImageIO -framework Security -framework CoreML -framework WebKit -framework PDFKit app/out/resvg/sim/libresvg.a -Wl,-dead_strip -lobjc -lsqlite3 -lc++ -o "$temp/Inkling.app/Inkling"
if [[ -z $id ]]; then
  id=$(xcrun simctl create "Inkling-faces-${temp##*/}" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro)
  xcrun simctl boot "$id"
fi
xcrun simctl bootstatus "$id"
xcrun simctl install "$id" "$temp/Inkling.app"
dir="$(xcrun simctl get_app_container "$id" "$INKLING_BUNDLE_ID" data)/tmp/$(uuidgen)"
mkdir -p "$dir"
export SIMCTL_CHILD_INKLING_FAKE_AI=1 SIMCTL_CHILD_INKLING_SNAPSHOTS=YES SIMCTL_CHILD_INKLING_DEMO=bundled
export SIMCTL_CHILD_INKLING_DATA_DIR="$dir" SIMCTL_CHILD_INKLING_APPEARANCE="${TONE:-light}"
xcrun simctl launch --console --terminate-running-process "$id" "$INKLING_BUNDLE_ID" | tee "$temp/log"
grep -q '^PASS:' "$temp/log"
if [[ -n ${OUT:-} ]]; then mkdir -p "$OUT"; cp "$dir"/*.png "$OUT/"; fi
