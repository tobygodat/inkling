#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.blood/bin:$PATH"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export INKLING_FAKE_AI=1 INKLING_DATA_DIR="$work/data" INKLING_SNAPSHOTS=YES
mkdir "$INKLING_DATA_DIR"
(
  cd "${1:-.}"
  PROFILE=ci INKLING_CORE_TARGETS=aarch64-apple-darwin apple/core.sh
  cargo build --profile ci --target aarch64-apple-darwin -p inkling-mcp
  cp target/aarch64-apple-darwin/ci/inkling-mcp "$work/"
  xcodegen generate --spec apple/project.yml --project apple --quiet
  xcodebuild -project apple/Inkling.xcodeproj -scheme Inkling -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$work/build" CODE_SIGNING_ALLOWED=NO -quiet build
  app="$work/Inkling.app"
  mv "$work/build/Build/Products/Release/Inkling.app" "$app"
  cp icon/Inkling.icns "$app/Contents/Resources/"
  plutil -replace CFBundleIconFile -string Inkling "$app/Contents/Info.plist"
  codesign --force --options runtime --timestamp=none --sign - "$app"
)
INKLING_TRIAL_TEST="$work" python3 -Bu blood/ship/test_trial.py
