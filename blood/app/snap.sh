#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp=$(mktemp -d)
echo "$temp"
collect() {
  if [[ -n ${id:-} && -z ${INKLING_PROOF_DEVICE:-} ]]; then xcrun simctl delete "$id" || true; fi
  if [[ -n ${OUT:-} ]]; then
    local dest="$OUT/${1:-mac}" file
    mkdir -p "$dest"
    for file in "$temp"/*.png "$temp"/*.xcresult "$temp"/{shots,reference}; do
      if [[ ${INKLING_STILLS:-} == 1 && $file == *.xcresult ]]; then continue; fi
      if [[ -e $file ]]; then
        if [[ ${INKLING_STILLS:-} == 1 && -d $file ]]; then
          mkdir -p "$dest/${file##*/}"
          for shot in "$file"/*.png "$file"/*.txt "$file"/manifest.json; do
            if [[ -f $shot ]]; then cp "$shot" "$dest/${file##*/}/"; fi
          done
        else
          ditto "$file" "$dest/${file##*/}"
        fi
      fi
    done
  fi
}
trap 'collect "${platform:-mac}"' EXIT
platform=${1:-mac}
blood pkg fetch
export INKLING_DATA_DIR="$temp" INKLING_FAKE_AI=1 INKLING_SNAPSHOTS=YES INKLING_BUNDLE_ID=com.tobygodat.inkling.bloodproof
if ! command -v timeout >/dev/null; then
  timeout() { perl -e 'alarm shift; exec @ARGV or die $!' "$@"; }
fi
case ${1:-mac} in
mac)
  export INKLING_DEMO=bundled INKLING_FIXTURES="${INKLING_FIXTURES:-$PWD/../target/fixtures}"
  ./build.sh mac
  binary=out/mac/Inkling.app/Contents/MacOS/Inkling
  timeout 60 "$binary"
  # Presses every control and opens Ask, which the stills above don't.
  mkdir "$temp/panel"
  INKLING_PANEL_PROOF=1 INKLING_DATA_DIR="$temp/panel" timeout 60 "$binary"
  # Draws everything in several themes, light and dark, and samples the ground of each part.
  mkdir "$temp/theme"
  INKLING_THEME_PROOF=1 INKLING_DATA_DIR="$temp/theme" timeout 60 "$binary" ||
    { cat "$temp/theme/misses.txt"; mkdir "$temp/shots"; cp "$temp/theme"/*.png "$temp/shots"; exit 1; }
  # Fills Up Next from the menus and listens with the page closed.
  mkdir "$temp/listen"
  INKLING_LISTEN_PROOF=1 INKLING_DATA_DIR="$temp/listen" timeout 60 "$binary"
  # Opens again, and Settings says what the first launch chose.
  INKLING_LISTEN_PROOF=2 INKLING_DATA_DIR="$temp/listen" timeout 60 "$binary"
  # Checks the style as he writes, and opens again with the check still on.
  mkdir "$temp/check"
  INKLING_CHECK_PROOF=1 INKLING_DATA_DIR="$temp/check" timeout 60 "$binary"
  INKLING_CHECK_PROOF=2 INKLING_DATA_DIR="$temp/check" timeout 60 "$binary"
  if [[ ${2:-} == stress ]]; then
    export INKLING_CYCLES=1000
    NSZombieEnabled=YES timeout 180 "$binary"
    timeout 180 leaks --atExit -- "$binary"
  fi
  ;;
iphone)
  INKLING_DISPLAY_NAME="Inkling QA" ./build.sh sim
  cp compare/app/{project.yml,FoundationJourney.swift} "$temp/"
  cp -R ../apple/Snapshots/ShareSource "$temp/"

  shift
  [[ $# -gt 0 ]] || set -- FoundationJourney
  if [[ " $* " == *" FoundationJourney/testS"*hare* ]]; then
    cat ../apple/Snapshots/Phone/SharedPageServer.swift share/SafariJourney.swift >> "$temp/FoundationJourney.swift"
  fi
  if [[ "$*" != *PhoneSnapshots* ]]; then
    # The foundation journey has no Swift core dependency.
    sed -i '' -e '/^packages:/,/^targets:/{ /^targets:/!d; }' -e '/- package: InklingCore/d' -e 's/Phone, FoundationJourney/FoundationJourney/' "$temp/project.yml"
  else
    if [[ -n ${INKLING_REFERENCE:-} ]]; then
      cp -R "$INKLING_REFERENCE/Snapshots/Phone" "$temp/"
    else
      cp -R ../apple/Snapshots/Phone "$temp/"
    fi
    (cd "$temp/Phone" && git apply -) < compare/app/phone-menus.patch
    cp compare/app/EmptyJourneys.swift "$temp/Phone/"
    mkdir "$temp/InklingCore"
    cp -R ../apple/InklingCore/{Sources,Package.swift,Tests} "$temp/InklingCore/"
    core=${INKLING_CORE:-../apple/InklingCore}
    cp -R "$core/InklingFFI.xcframework" "$temp/InklingCore/"
    cp "$core/Sources/InklingCore/InklingFFI.swift" "$temp/InklingCore/Sources/InklingCore/"
  fi
  (cd "$temp" && xcodegen generate && timeout 600 xcodebuild build-for-testing -project Proof.xcodeproj -scheme Proof -destination 'generic/platform=iOS Simulator' -derivedDataPath build ARCHS=arm64 -quiet)
  products=$temp/build/Build/Products
  ditto out/sim/Inkling.app "$products/Debug-iphonesimulator/Inkling.app"
  if [[ -z ${INKLING_RUNTIME:-} ]]; then
    INKLING_RUNTIME=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; print(max((r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and ".iOS-" in r["identifier"]),key=lambda r:tuple(map(int,r["version"].split("."))))["identifier"])')
  fi
  id=${INKLING_PROOF_DEVICE:-}
  if [[ -z $id ]]; then
    id=$(xcrun simctl create "Inkling-proof-${temp##*/}" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$INKLING_RUNTIME")
    xcrun simctl boot "$id"
  fi
  timeout 480 xcrun simctl bootstatus "$id"
  xcrun simctl status_bar "$id" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3
  # The system's own look, which the share sheet follows. Setting it from inside a journey does nothing.
  xcrun simctl ui "$id" appearance "${TEST_RUNNER_INKLING_SHARE_TONE:-light}"
  # A journey turns the system by writing light or dark to this file, and has the app forget its theme with new.
  (while [[ -d $temp ]] && kill -0 $$ 2>/dev/null; do
    if [[ -s $temp/turn ]]; then
      case $(cat "$temp/turn") in
      new) xcrun simctl spawn "$id" defaults delete "$(xcrun simctl get_app_container "$id" "$INKLING_BUNDLE_ID" data)/Library/Preferences/$INKLING_BUNDLE_ID" inkling.theme || true ;;
      dark) xcrun simctl ui "$id" appearance dark ;;
      *) xcrun simctl ui "$id" appearance light ;;
      esac
      rm -f "$temp/turn"
    fi
    sleep 0.2
  done) &
  for domain in com.apple.Preferences com.apple.keyboard.preferences; do
    xcrun simctl spawn "$id" defaults write "$domain" DidShowContinuousPathIntroduction -bool true
  done
  only=()
  for test in "$@"; do only+=("-only-testing:Journeys/$test"); done
  export TEST_RUNNER_INKLING_SNAP_DATA="$temp" TEST_RUNNER_INKLING_DEMO="$PWD/../apple/Demo" TEST_RUNNER_INKLING_FAKE_AI=1
  export TEST_RUNNER_INKLING_APPEARANCE="${INKLING_APPEARANCE:-light}"
  export TEST_RUNNER_INKLING_LARGE_SETTINGS="${INKLING_LARGE_SETTINGS:-0}"
  export TEST_RUNNER_INKLING_EXTRA_SETTINGS="${INKLING_EXTRA_SETTINGS:-0}"
  export TEST_RUNNER_INKLING_FIXTURES="${INKLING_FIXTURES:-$PWD/../target/fixtures}"
  status=0
  if [[ -n ${INKLING_SWIFT_APP:-} ]]; then
    app="$products/Debug-iphonesimulator/Inkling.app"
    mv "$app" "$temp/blood.app"
    ditto "$INKLING_SWIFT_APP" "$app"
    reference=(-only-testing:Journeys/ShellPictures)
    if [[ "$*" == *PhoneSnapshots/testEmptySections* ]]; then reference=(-only-testing:Journeys/PhoneSnapshots/testEmptySections); fi
    if [[ ${INKLING_PHONE_SETTINGS:-} == 1 ]]; then reference+=(-only-testing:Journeys/SettingsPictures); fi
    reference_timeout=360
    if [[ ${INKLING_LARGE_SETTINGS:-} == both ]]; then reference_timeout=720; fi
    TEST_RUNNER_INKLING_SNAP_DATA="$temp/swift" timeout "$reference_timeout" xcodebuild test-without-building -xctestrun "$products"/Proof_*.xctestrun -destination "platform=iOS Simulator,id=$id" -parallel-testing-enabled NO -resultBundlePath "$temp/swift.xcresult" "${reference[@]}" || status=$?
    xcrun xcresulttool export attachments --path "$temp/swift.xcresult" --output-path "$temp/reference" || status=$?
    xcrun simctl uninstall "$id" "$INKLING_BUNDLE_ID" || true
    mv "$app" "$temp/swift.app"
    mv "$temp/blood.app" "$app"
  fi
  if [[ -n ${INKLING_TEST_ITERATIONS:-} ]]; then only+=(-test-iterations "$INKLING_TEST_ITERATIONS"); fi
  timeout "${INKLING_JOURNEY_TIMEOUT:-720}" xcodebuild test-without-building -xctestrun "$products"/Proof_*.xctestrun -destination "platform=iOS Simulator,id=$id" -parallel-testing-enabled NO -resultBundlePath "$temp/result.xcresult" "${only[@]}" || status=$?
  xcrun xcresulttool export attachments --path "$temp/result.xcresult" --output-path "$temp/shots" || status=$?
  exit "$status"
  ;;
*) exit 2 ;;
esac
