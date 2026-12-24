#!/bin/bash
# From the repository root, on the disposable macOS runner only.
set -euo pipefail
: "${OUT:?set by mac-run.sh}"
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$HOME/.blood/bin:$PATH"
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_DATA_DIR="$(mktemp -d)"
export INKLING_CORE_TARGETS="aarch64-apple-darwin aarch64-apple-ios-sim"
if [[ ${INKLING_MAC_LISTS:-} == 1 ]]; then export INKLING_CORE_TARGETS=aarch64-apple-darwin; fi
export PROFILE=ci
timeout 180 rustup toolchain install
timeout 1100 apple/core.sh
# Use the exact profile and target of the Mac slice instead of rebuilding
# Rust dependencies for the default profile on the cold hosted machine.
mkdir -p target/fixtures
MACOSX_DEPLOYMENT_TARGET=26.0 timeout 420 cargo run -q -p inkling-books --profile ci \
  --target aarch64-apple-darwin --example walden -- target/fixtures/walden.epub
timeout 420 books/fetch-fixtures.sh
if [[ ${INKLING_MAC_LISTS:-} == 1 ]]; then
  status=0
  INKLING_SNAP_OUT="$RUNNER_TEMP/swift" timeout 420 apple/snap.sh mac \
    'everyScreenInLightAndDark()' 'signInSyncInboxFeedsAndReadwise()' || status=$?
  mkdir -p "$OUT/swift"
  for file in "$RUNNER_TEMP/swift/mac/"*.png; do
    if [[ -e $file ]]; then ditto "$file" "$OUT/swift/${file##*/}"; fi
  done
  INKLING_PROVE_ACCOUNT=1 timeout 240 blood/app/snap.sh mac || status=$?
  exit "$status"
fi
# First boot migrates the runtime. Overlap it with the reference build.
export INKLING_RUNTIME=${INKLING_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-26-5}
id=$(xcrun simctl create "Inkling-${GITHUB_RUN_ID}" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$INKLING_RUNTIME")
trap 'xcrun simctl delete "$id"' EXIT
export INKLING_PROOF_DEVICE="$id"
timeout 120 xcrun simctl boot "$id"
if [[ $# -gt 0 && ${INKLING_PHONE_SETTINGS:-} != 1 ]]; then
  if [[ ${INKLING_PROVE_ACCOUNT:-} == 1 ]]; then
    status=0
    blood/app/snap.sh mac || status=$?
    echo "Mac account proof exited $status"
    blood/app/snap.sh iphone "$@" || status=$?
    exit "$status"
  fi
  cd blood
  app/snap.sh iphone "$@"
  exit
fi
status=0
if [[ ${INKLING_PHONE_SETTINGS:-} != 1 ]]; then
  INKLING_SNAP_OUT="$RUNNER_TEMP/swift" timeout 420 apple/snap.sh mac 'everyScreenInLightAndDark()' || status=$?
  mkdir -p "$OUT/swift"
  for file in "$RUNNER_TEMP/swift/mac/"{light,dark}-inbox.png target/apple/mac.xcresult; do
    if [[ -e $file ]]; then ditto "$file" "$OUT/swift/${file##*/}"; fi
  done
fi
if [[ ${INKLING_PHONE_SETTINGS:-} == 1 ]]; then
  timeout 90 xcodegen generate --spec apple/project.yml --project apple --quiet
fi
# Proof provides both sets of UI tests. The reference needs only the app.
if timeout 650 xcodebuild build -project apple/Inkling.xcodeproj -scheme Inkling -configuration Debug ARCHS=arm64 \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath target/apple \
  INKLING_BUNDLE_ID=com.tobygodat.inkling.bloodproof CODE_SIGNING_ALLOWED=NO -quiet; then
  export INKLING_SWIFT_APP="$PWD/target/apple/Build/Products/Debug-iphonesimulator/Inkling.app"
else
  status=$?
  echo "Swift reference build failed ($status). Continuing with Blood only."
fi
cd blood
blood pkg fetch
if [[ ${INKLING_PHONE_SETTINGS:-} == 1 ]]; then
  app/snap.sh iphone ShellPictures SettingsPictures "$@" || status=$?
  exit "$status"
fi
app/snap.sh mac || status=$?
app/snap.sh iphone ShellPictures FoundationJourney \
  PhoneSnapshots/testSlideAlongAndNarrowTheInbox \
  PhoneSnapshots/testSwipeAPageBackAndTurnItRound \
  PhoneSnapshots/testOneLineForTabsReadingAndAsk \
  PhoneSnapshots/testAMissingIconComesByItself || status=$?
exit "$status"
