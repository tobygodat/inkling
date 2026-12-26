#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.blood/bin:$PATH"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export INKLING_FAKE_AI=1 INKLING_DATA_DIR="$work/data" INKLING_BUNDLE_ID=com.tobygodat.inkling.bloodproof
mkdir "$work"/{data,swift,test}
git archive "${1:-origin/main}" | tar -x -C "$work/swift"
(
  cd blood
  blood pkg fetch
  INKLING_DATA_FOLDER=Inkling INKLING_SHARE=YES INKLING_BUILD=2 INKLING_SNAPSHOTS=NO ./build.sh sim
)
entitlements="$PWD/blood/out/sim/Inkling.entitlements"
(
  cd "$work/swift"
  PROFILE=ci INKLING_CORE_TARGETS='aarch64-apple-darwin aarch64-apple-ios-sim' apple/core.sh
  xcodegen generate --spec apple/project.yml --project apple --quiet
  xcodebuild -project apple/Inkling.xcodeproj -scheme Inkling -configuration Release \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/build" \
    INKLING_BUNDLE_ID="$INKLING_BUNDLE_ID" DEVELOPMENT_TEAM= CODE_SIGNING_ALLOWED=NO \
    "OTHER_LDFLAGS=\$(inherited) -Wl,-sectcreate,__TEXT,__entitlements,$entitlements" -quiet build
)
cp blood/ship/iphone/{project.yml,Handoff.swift} "$work/test/"
(
  cd "$work/test"
  xcodegen generate --quiet
  xcodebuild build-for-testing -project Handoff.xcodeproj -scheme Handoff \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath build ARCHS=arm64 -quiet
)
python3 -Bu blood/ship/iphone/rehearse.py "$work"
