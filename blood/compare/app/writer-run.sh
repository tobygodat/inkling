#!/bin/bash
# Public fixtures only. Use from the checkout root on the writer runner.
set -euo pipefail
: "${OUT:?}" "${RUNNER_TEMP:?}"
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$HOME/.blood/bin:$PATH"
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_DATA_DIR="$(mktemp -d)"
export INKLING_WRITER_TRACE="$RUNNER_TEMP/writer.json" INKLING_WRITER_PROOF=1
export INKLING_FIXTURES="$PWD/target/fixtures" INKLING_DEMO=bundled
status=0
mac() {
  (cd blood; blood pkg fetch && timeout 480 compare/app/writer.sh) || status=$?
  # Both launches use this one build. Without it there is nothing to launch.
  local app
  if app=$(blood/compare/app/mac-build.sh); then
    timeout 75 python3 -B blood/compare/app/mac_proof.py "$app" || { status=$?; echo "Mac writer failed $status"; }
    INKLING_MAC_APP="$app" timeout 125 python3 -B blood/compare/app/writer-exits.py || status=$?
  else
    status=1
  fi
  mkdir -p "$OUT/mac"
  for f in "$INKLING_DATA_DIR"/*.png "$INKLING_DATA_DIR"/{trace,undo,mac-typing,context,exits}.txt; do
    if [[ -e $f ]]; then cp "$f" "$OUT/mac/"; fi
  done
  if [[ -e "$OUT/mac/mac-typing.txt" ]]; then sort -n "$OUT/mac/mac-typing.txt" | awk '{t[NR]=$1} END {print "Mac typing samples",NR,"median",t[26],"worst",t[NR],"us"}'; fi
  if [[ -e "$OUT/mac/trace.txt" ]]; then cat "$OUT/mac/trace.txt"; echo; fi
}
if [[ ${1:-} == mac ]]; then mac; exit "$status"; fi
if [[ ${1:-} == quick ]]; then export INKLING_WRITER_QUICK=1; mac; exit "$status"; fi
# Keep the shared proof harness and every published journey untouched.
export INKLING_CORE_TARGETS="aarch64-apple-darwin aarch64-apple-ios-sim" PROFILE=ci
if [[ ${1:-} != phone ]]; then
timeout 180 rustup toolchain install
timeout 1100 apple/core.sh
mkdir -p target/fixtures
MACOSX_DEPLOYMENT_TARGET=26.0 timeout 420 cargo run -q -p inkling-books --profile ci \
  --target aarch64-apple-darwin --example walden -- target/fixtures/walden.epub
timeout 420 books/fetch-fixtures.sh
(cd blood; blood pkg fetch && blood check && blood test && blood lint) || status=$?
# First-boot migration can starve swiftc until the trace generator times out.
# Compile and replay the trace before starting CoreSimulator.
mac
fi
export INKLING_RUNTIME=${INKLING_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-26-5}
id=$(xcrun simctl create "Inkling-${GITHUB_RUN_ID}" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$INKLING_RUNTIME")
trap 'xcrun simctl delete "$id"' EXIT
export INKLING_PROOF_DEVICE="$id"
timeout 120 xcrun simctl boot "$id"
export INKLING_SNAP_OUT="$RUNNER_TEMP/swift"
if [[ ${1:-} != verify && ${1:-} != phone ]]; then
timeout 450 apple/snap.sh mac 'everyScreenInLightAndDark()' 'theAskBarFoldsWhileThePageScrollsOn()' 'typingStaysSmoothIn5000WordDraft()' 'writingLiveMarkdownDocumentsAndInlineReview()' 'theAskBarAnswersFromTheLibraryAndKeepsOneConversation()' || status=$?
mkdir -p "$OUT/swift"
for file in "$INKLING_SNAP_OUT"/mac/{light,dark}-{writing,writing-review,ask-bar,ask-folded,ask-open,ask-add,ask-answer}.png; do
  if [[ -e $file ]]; then cp "$file" "$OUT/swift/"; fi
done
fi
export TEST_RUNNER_INKLING_BENCH_DATA="$RUNNER_TEMP/bench" TEST_RUNNER_INKLING_PROBE_OUT="$RUNNER_TEMP/probe"
mkdir -p "$RUNNER_TEMP/bench/documents"
awk 'BEGIN {print "# Benchmark\n"; for(p=0;p<100;p++){for(w=0;w<50;w++) printf "%s ",(w%9==4?"**river**":"light"); print "\n"}}' > "$RUNNER_TEMP/bench/documents/bench.md"
tests=(testWritingPage testAskAnswersWithACitationAcrossTabs testRetryUnreadableDraft testCaretKeepsOneSizeOnANewLine testTypingBenchmark5000Words testSwipeAPageBackAndTurnItRound)
export INKLING_REFERENCE="$RUNNER_TEMP/shipping"
mkdir -p "$INKLING_REFERENCE/Snapshots"
cp -R apple/Snapshots/Phone "$INKLING_REFERENCE/Snapshots/"
cp blood/compare/app/WriterFiles.swift "$INKLING_REFERENCE/Snapshots/Phone/"
timeout 1200 blood/app/snap.sh iphone "${tests[@]/#/PhoneSnapshots/}" WriterFiles/testRoundTrip WriterFiles/testLifecycle WriterFiles/testClearDraftSearch || status=$?
if [[ -e "$RUNNER_TEMP/probe" ]]; then cp "$RUNNER_TEMP/probe" "$OUT/iphone/typing.txt"; fi
if [[ ${1:-} == verify || ${1:-} == phone ]]; then exit "$status"; fi
# The reference gets its own demo folder and product, on the same disposable device.
timeout 800 apple/snap.sh iphone "$id" testWritingPage testAskAnswersWithACitationAcrossTabs testRetryUnreadableDraft || status=$?
if [[ -d "$INKLING_SNAP_OUT/iphone" ]]; then ditto "$INKLING_SNAP_OUT/iphone" "$OUT/reference"; fi
exit "$status"
