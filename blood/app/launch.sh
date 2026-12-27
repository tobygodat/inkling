#!/bin/bash
# Opens the simulator build with the demo library and fails unless it is still running with its first
# screen drawn. A build can link and still end at launch, which compiling alone never shows.
set -euo pipefail
cd "$(dirname "$0")/.."
export INKLING_BUNDLE_ID=com.tobygodat.inkling.launchproof
./build.sh sim
temp=$(mktemp -d)
made=
id=${INKLING_PROOF_DEVICE:-}
trap 'xcrun simctl uninstall "$id" "$INKLING_BUNDLE_ID" 2>/dev/null || true; [[ -z $made ]] || xcrun simctl delete "$made" || true; rm -rf "$temp"' EXIT
if [[ -z $id ]]; then
  read -r type runtime < <(xcrun simctl list -j | python3 -c '
import json, sys
all = json.load(sys.stdin)
runtime = max((r for r in all["runtimes"] if r["isAvailable"] and ".iOS-" in r["identifier"]), key=lambda r: tuple(map(int, r["version"].split("."))))
phone = [t for t in runtime["supportedDeviceTypes"] if t["productFamily"] == "iPhone"][-1]
print(phone["identifier"], runtime["identifier"])')
  id=$(xcrun simctl create "Inkling launch" "$type" "$runtime")
  made=$id
  xcrun simctl bootstatus "$id" -b >/dev/null
fi
xcrun simctl install "$id" out/sim/Inkling.app
mkdir "$temp/data"
SIMCTL_CHILD_INKLING_DATA_DIR="$temp/data" SIMCTL_CHILD_INKLING_FAKE_AI=1 SIMCTL_CHILD_INKLING_SNAPSHOTS=YES \
  SIMCTL_CHILD_INKLING_SILENT_SPEECH=1 SIMCTL_CHILD_INKLING_DEMO="$PWD/../apple/Demo" \
  xcrun simctl launch --stdout="$temp/out" --stderr="$temp/err" "$id" "$INKLING_BUNDLE_ID"
sleep 15
[[ -z ${OUT:-} ]] || { mkdir -p "$OUT"; xcrun simctl io "$id" screenshot "$OUT/launch.png"; }
if ! xcrun simctl spawn "$id" launchctl list | grep -E "^[0-9]+.*$INKLING_BUNDLE_ID"; then
  echo "The app ended within 15 s of launch." >&2
  cat "$temp/out" "$temp/err" >&2
  exit 1
fi
[[ -n $(ls "$temp/data") ]] || { echo "The app is running but never opened its library." >&2; exit 1; }
