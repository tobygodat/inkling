#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp=$(mktemp -d)
echo "$temp"
export INKLING_DATA_DIR="$temp" INKLING_FAKE_AI=1 INKLING_SNAPSHOTS=YES INKLING_BUNDLE_ID=com.tobygodat.inkling.bloodproof
case ${1:-mac} in
mac)
  ./build.sh mac
  binary=out/mac/Inkling.app/Contents/MacOS/Inkling
  timeout 60 "$binary"
  if [[ ${2:-} == stress ]]; then
    export INKLING_CYCLES=1000
    NSZombieEnabled=YES timeout 180 "$binary"
    timeout 180 leaks --atExit -- "$binary"
  fi
  ;;
iphone)
  ./build.sh sim
  cp compare/app/{project.yml,FoundationJourney.swift} "$temp/"
  shift
  [[ $# -gt 0 ]] || set -- FoundationJourney
  if [[ "$*" == FoundationJourney ]]; then
    # The foundation journey has no Swift core dependency.
    sed -i '' -e '/^packages:/,/^targets:/{ /^targets:/!d; }' -e '/- package: InklingCore/d' -e 's/Phone, FoundationJourney/FoundationJourney/' "$temp/project.yml"
  else
    if [[ -n ${INKLING_REFERENCE:-} ]]; then
      cp -R "$INKLING_REFERENCE/Snapshots/Phone" "$temp/"
    else
      git archive origin/t3/TOB-653-line-header apple/Snapshots/Phone | tar -xf - -C "$temp" --strip-components 2
    fi
    mkdir "$temp/InklingCore"
    cp -R ../apple/InklingCore/{Sources,Package.swift,Tests} "$temp/InklingCore/"
    core=${INKLING_CORE:-../apple/InklingCore}
    cp -R "$core/InklingFFI.xcframework" "$temp/InklingCore/"
    cp "$core/Sources/InklingCore/InklingFFI.swift" "$temp/InklingCore/Sources/InklingCore/"
  fi
  (cd "$temp" && xcodegen generate && xcodebuild build-for-testing -project Proof.xcodeproj -scheme Proof -destination 'generic/platform=iOS Simulator' -derivedDataPath build ARCHS=arm64 -quiet)
  products=$temp/build/Build/Products
  ditto out/sim/Inkling.app "$products/Debug-iphonesimulator/Inkling.app"
  id=$(xcrun simctl create "Inkling-proof-${temp##*/}" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "${INKLING_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-2}")
  trap 'xcrun simctl delete "$id"' EXIT
  xcrun simctl boot "$id"
  timeout 120 xcrun simctl bootstatus "$id"
  only=()
  for test in "$@"; do only+=("-only-testing:Journeys/$test"); done
  export TEST_RUNNER_INKLING_SNAP_DATA="$temp" TEST_RUNNER_INKLING_DEMO="$PWD/../apple/Demo" TEST_RUNNER_INKLING_FAKE_AI=1
  status=0
  timeout 480 xcodebuild test-without-building -xctestrun "$products"/Proof_*.xctestrun -destination "platform=iOS Simulator,id=$id" -parallel-testing-enabled NO -resultBundlePath "$temp/result.xcresult" "${only[@]}" || status=$?
  xcrun xcresulttool export attachments --path "$temp/result.xcresult" --output-path "$temp/shots"
  exit "$status"
  ;;
*) exit 2 ;;
esac
