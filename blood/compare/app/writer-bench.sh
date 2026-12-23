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
timeout 180 rustup toolchain install
timeout 1000 apple/core.sh
mkdir -p target/fixtures
MACOSX_DEPLOYMENT_TARGET=26.0 timeout 420 cargo run -q -p inkling-books --profile ci --target aarch64-apple-darwin --example walden -- target/fixtures/walden.epub
timeout 420 books/fetch-fixtures.sh
(cd blood; blood pkg fetch && ./build.sh mac)
id=$(xcrun simctl create "Inkling-${GITHUB_RUN_ID}" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro com.apple.CoreSimulator.SimRuntime.iOS-26-5)
trap 'xcrun simctl delete "$id"' EXIT
timeout 120 xcrun simctl boot "$id"
timeout 480 xcrun simctl bootstatus "$id"
for domain in com.apple.Preferences com.apple.keyboard.preferences; do
  xcrun simctl spawn "$id" defaults write "$domain" DidShowContinuousPathIntroduction -bool true
done
status=0
timeout 1200 apple/bench.sh "$id" 3 | tee "$OUT/bench.txt" || status=$?
export INKLING_BUNDLE_ID=com.tobygodat.inkling.bloodproof
(cd blood; ./build.sh sim)
cp blood/compare/app/{project.yml,FoundationJourney.swift} "$temp/"
cp -R apple/Snapshots/Phone "$temp/"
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
for r in 1 2 3; do
  dir="$temp/ios-$r"
  mkdir -p "$dir/documents"
  awk 'BEGIN {printf "# Benchmark\n\n"; for(p=0;p<100;p++){for(w=0;w<50;w++) printf "%s ",(w%9==4?"**river**":"light"); printf "\n\n"}}' >"$dir/documents/bench.md"
  export TEST_RUNNER_INKLING_BENCH_DATA="$dir" TEST_RUNNER_INKLING_PROBE_OUT="$OUT/ios-$r.txt"
  run_phone PhoneSnapshots/testTypingBenchmark5000Words "phone-$r" || status=$?
done
unset TEST_RUNNER_INKLING_BENCH_DATA TEST_RUNNER_INKLING_PROBE_OUT
run_phone WriterFiles/testRoundTrip bytes || status=$?
run_phone WriterFiles/testLifecycle lifecycle || status=$?
grep 'marked .* pending' "$temp/lifecycle.log" || true
for r in 1 2 3; do
  export INKLING_DATA_DIR="$(mktemp -d)"
  INKLING_DEMO=bundled INKLING_WRITER_PROOF=1 INKLING_WRITER_BENCH=1 timeout 80 blood/out/mac/Inkling.app/Contents/MacOS/Inkling || status=$?
  cp "$INKLING_DATA_DIR/mac-typing.txt" "$OUT/mac-$r.txt" || status=$?
done
for f in "$OUT"/{mac,ios}-*.txt; do
  echo "$f"
  sort -n "$f" | awk '{t[NR]=$1} END{print "samples",NR,"median",t[int((NR+1)/2)],"worst",t[NR],"us"}'
done
if [[ ${1:-} == verify ]]; then
  export TEST_RUNNER_INKLING_SNAP_DATA="$(mktemp -d)" TEST_RUNNER_INKLING_DEMO="$PWD/apple/Demo"
  export TEST_RUNNER_INKLING_FIXTURES="$INKLING_FIXTURES"
  xcrun simctl status_bar "$id" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3
  only=()
  for name in testWritingPage testAskAnswersWithACitationAcrossTabs testRetryUnreadableDraft testCaretKeepsOneSizeOnANewLine testSwipeAPageBackAndTurnItRound; do
    only+=("-only-testing:Journeys/PhoneSnapshots/$name")
  done
  timeout 780 xcodebuild test-without-building -xctestrun "$products"/Proof_*.xctestrun -destination "platform=iOS Simulator,id=$id" -parallel-testing-enabled NO -resultBundlePath "$temp/journeys.xcresult" "${only[@]}" >"$temp/journeys.log" 2>&1 || status=$?
  grep -E 'Test Case |error:|Failure|Executed |failed \(' "$temp/journeys.log" | cut -c1-220 || true
  mkdir -p "$OUT/iphone"
  cp "$temp/journeys.log" "$OUT/iphone/"
  xcrun xcresulttool export attachments --path "$temp/journeys.xcresult" --output-path "$OUT/iphone/shots" || status=$?
  timeout 540 blood/compare/app/writer-run.sh mac || status=$?
  (cd blood; blood check && blood test && blood lint) || status=$?
fi
exit "$status"
