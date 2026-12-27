#!/bin/bash
# Opens an article with a table, a formula and code on its first screen, and fails when a block
# there wasn't drawn or covers what follows it. A simulator's own taps get lost on a slow machine,
# so the article is opened from inside the app.
#   compare/app/first-screen.sh <folder for the pictures>
# INKLING_PROOF_DEVICE names a booted simulator to use; otherwise one is made and deleted.
set -euo pipefail
mkdir -p "$1"
out=$(cd "$1" && pwd)
cd "$(dirname "$0")/../.."
export INKLING_BUNDLE_ID=com.tobygodat.inkling.firstscreen INKLING_DISPLAY_NAME="Inkling QA" INKLING_FAKE_AI=1
temp=$(mktemp -d)
made=
finish() {
  if [[ -n $made ]]; then xcrun simctl delete "$made" || true; else xcrun simctl uninstall "$id" "$INKLING_BUNDLE_ID" || true; fi
  rm -rf "$temp"
}
./build.sh sim
xcrun --sdk iphonesimulator clang -target arm64-apple-ios26.0-simulator -dynamiclib -fobjc-arc -framework UIKit -framework Foundation -framework CoreGraphics \
  compare/app/first-screen.m -o "$temp/first-screen.dylib"
id=${INKLING_PROOF_DEVICE:-}
if [[ -z $id ]]; then
  runtime=${INKLING_RUNTIME:-$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; print(max((r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and ".iOS-" in r["identifier"]),key=lambda r:tuple(map(int,r["version"].split("."))))["identifier"])')}
  made=$(xcrun simctl create first-screen com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$runtime")
  id=$made
fi
trap finish EXIT
[[ -z $made ]] || xcrun simctl boot "$id"
xcrun simctl bootstatus "$id" >/dev/null
xcrun simctl install "$id" out/sim/Inkling.app
failed=0
for look in light dark reopened; do
  data=$temp/$look
  mkdir "$data"
  cp -R compare/app/first-screen "$data/library"
  tone=$look
  if [[ $look == reopened ]]; then
    # Kept from an earlier visit, a place in the page brings it up already scrolled.
    tone=light
    sed -i '' 's/"fraction": 0\.0/"fraction": 0.08/' "$data/library/library.json"
    grep -q '"fraction": 0.08' "$data/library/library.json"
  fi
  SIMCTL_CHILD_INKLING_DATA_DIR=$data SIMCTL_CHILD_INKLING_FAKE_AI=1 SIMCTL_CHILD_INKLING_APPEARANCE=$tone \
    SIMCTL_CHILD_FIRST_SCREEN=$out/$look SIMCTL_CHILD_DYLD_INSERT_LIBRARIES=$temp/first-screen.dylib \
    xcrun simctl launch --terminate-running-process "$id" "$INKLING_BUNDLE_ID" >/dev/null
  for _ in $(seq 180); do if [[ -f $out/$look ]]; then break; fi; sleep 1; done
  if [[ ! -f $out/$look ]]; then echo "$look: the article didn't open" >&2; failed=1; continue; fi
  band=$(<"$out/$look")
  echo "$look: tallest blank band $band pt"
  if (( band >= 70 )); then echo "$look: a block wasn't drawn, or covers what follows it" >&2; failed=1; fi
done
exit "$failed"
