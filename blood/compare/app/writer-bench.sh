#!/bin/bash
# Same host, same booted Simulator, same unmodified benchmark and probe files.
set -euo pipefail
: "${OUT:?}" "${RUNNER_TEMP:?}"
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$HOME/.blood/bin:$PATH"
export INKLING_CORE_TARGETS="aarch64-apple-darwin aarch64-apple-ios-sim" PROFILE=ci
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_DATA_DIR="$(mktemp -d)"
export INKLING_FIXTURES="$PWD/target/fixtures"
export TEST_RUNNER_INKLING_SNAPSHOTS=YES TEST_RUNNER_INKLING_FAKE_AI=1
export TEST_RUNNER_INKLING_DATA_DIR="$INKLING_DATA_DIR"
temp=$(mktemp -d)
status=0
# Build both Apple targets and time the Mac before starting CoreSimulator.
timeout 1900 blood/compare/app/writer-mac-bench.sh paired || status=$?
id=$(xcrun simctl create "Inkling-${GITHUB_RUN_ID}" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro com.apple.CoreSimulator.SimRuntime.iOS-26-5)
trap 'xcrun simctl delete "$id"' EXIT
timeout 120 xcrun simctl boot "$id"
timeout 480 xcrun simctl bootstatus "$id"
for domain in com.apple.Preferences com.apple.keyboard.preferences; do
  xcrun simctl spawn "$id" defaults write "$domain" DidShowContinuousPathIntroduction -bool true
done
swift=(-project apple/Inkling.xcodeproj -scheme PhoneSnapshots -destination "platform=iOS Simulator,id=$id" -derivedDataPath "$PWD/target/apple" CODE_SIGNING_ALLOWED=NO)
timeout 600 xcodebuild build-for-testing "${swift[@]}" -quiet
export INKLING_BUNDLE_ID=com.tobygodat.inkling.bloodproof
(cd blood; ./build.sh sim)
cp blood/compare/app/{project.yml,FoundationJourney.swift} "$temp/"
cp -R apple/Snapshots/{Phone,ShareSource} "$temp/"
(cd "$temp/Phone" && git apply -) < blood/compare/app/phone-menus.patch
cp blood/compare/app/WriterFiles.swift "$temp/Phone/"
mkdir "$temp/InklingCore"
cp -R apple/InklingCore/{Sources,Tests,Package.swift,InklingFFI.xcframework} "$temp/InklingCore/"
(cd "$temp" && xcodegen generate && timeout 600 xcodebuild build-for-testing -project Proof.xcodeproj -scheme Proof -destination 'generic/platform=iOS Simulator' -derivedDataPath build ARCHS=arm64 -quiet)
products=$temp/build/Build/Products
ditto blood/out/sim/Inkling.app "$products/Debug-iphonesimulator/Inkling.app"
export TEST_RUNNER_INKLING_SNAP_DATA="$temp/bytes"
run_phone() {
  timeout 360 xcodebuild test-without-building -xctestrun "$products"/Proof_*.xctestrun -destination "platform=iOS Simulator,id=$id" -parallel-testing-enabled NO "-only-testing:Journeys/$1" >"$temp/$2.log" 2>&1 || { tail -n 55 "$temp/$2.log"; return 1; }
  grep -E 'Test Case .*passed|iPhone roundtrip' "$temp/$2.log"
}
phone_round() {
  local app=$1 r=$2 dir="$temp/ios-$1-$2" probe="$OUT/ios-$1-$2.txt"
  # Match apple/bench.sh exactly. Every trial starts from a fresh draft.
  mkdir -p "$dir/documents"
  awk 'BEGIN {printf "# Benchmark\n\n"; for(p=0;p<100;p++){for(w=0;w<50;w++) printf "%s ",(w%9==4?"**river**":"light"); printf "\n\n"}}' >"$dir/documents/bench.md"
  export TEST_RUNNER_INKLING_BENCH_DATA="$dir" TEST_RUNNER_INKLING_PROBE_OUT="$probe"
  if [[ "$app" == swift ]]; then
    timeout 360 xcodebuild test-without-building "${swift[@]}" -only-testing:InklingPhoneSnapshots/PhoneSnapshots/testTypingBenchmark5000Words >"$temp/swift-$r.log" 2>&1 || {
      status=$?; tail -40 "$temp/swift-$r.log"
    }
  else
    run_phone PhoneSnapshots/testTypingBenchmark5000Words "phone-$r" || status=$?
  fi
  sort -n "$probe" | awk -v app="$app" -v n="$r" '{t[NR]=$1} END { print "iPhone",app,n,"samples",NR,"median",t[int((NR+1)/2)],"worst",t[NR],"us"; if(NR==0)exit 1 }' || status=$?
}
for r in 1 2 3; do
  uptime
  if (( r % 2 )); then phone_round swift "$r"; phone_round blood "$r"; else phone_round blood "$r"; phone_round swift "$r"; fi
done
unset TEST_RUNNER_INKLING_BENCH_DATA TEST_RUNNER_INKLING_PROBE_OUT
run_phone WriterFiles/testRoundTrip bytes || status=$?
run_phone WriterFiles/testLifecycle lifecycle || status=$?
grep 'marked .* pending' "$temp/lifecycle.log" || true
run_phone WriterFiles/testClearDraftSearch search || status=$?
if [[ ${1:-} == verify ]]; then
  export TEST_RUNNER_INKLING_SNAP_DATA="$(mktemp -d)" TEST_RUNNER_INKLING_DEMO="$PWD/apple/Demo"
  export TEST_RUNNER_INKLING_FIXTURES="$INKLING_FIXTURES"
  xcrun simctl status_bar "$id" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3
  # Capture the shipping and ported Ask panel under the identical
  # Accessibility Medium launch argument in the unchanged journey.
  TEST_RUNNER_INKLING_SNAP_DATA="$(mktemp -d)" timeout 240 xcodebuild test-without-building "${swift[@]}" -resultBundlePath "$temp/swift-large.xcresult" \
    -only-testing:InklingPhoneSnapshots/PhoneSnapshots/testReadingControlsAtLargeType >"$temp/swift-large.log" 2>&1 || {
      status=$?; tail -24 "$temp/swift-large.log"
    }
  grep -E 'Test Case .*passed' "$temp/swift-large.log" || true
  xcrun xcresulttool export attachments --path "$temp/swift-large.xcresult" --output-path "$OUT/swift-large" || status=$?
  only=()
  for name in testReadingControlsAtLargeType testWritingPage testAskAnswersWithACitationAcrossTabs testRetryUnreadableDraft testCaretKeepsOneSizeOnANewLine testSwipeAPageBackAndTurnItRound; do
    only+=("-only-testing:Journeys/PhoneSnapshots/$name")
  done
  timeout 1020 xcodebuild test-without-building -xctestrun "$products"/Proof_*.xctestrun -destination "platform=iOS Simulator,id=$id" -parallel-testing-enabled NO -resultBundlePath "$temp/journeys.xcresult" "${only[@]}" >"$temp/journeys.log" 2>&1 || status=$?
  grep -E 'Test Case |error:|Failure|Executed |failed \(' "$temp/journeys.log" | cut -c1-220 || true
  mkdir -p "$OUT/iphone"
  cp "$temp/journeys.log" "$OUT/iphone/"
  xcrun xcresulttool export attachments --path "$temp/journeys.xcresult" --output-path "$OUT/iphone/shots" || status=$?
fi
exit "$status"
