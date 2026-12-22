#!/bin/bash
# Builds the native app for the Mac in Release, signs it with the Developer ID identity and installs
# it in /Applications as Inkling.app. It never opens the app.
#
#   apple/install.sh [destination folder]
#
# The build number is the UTC time, as in apple/ota.sh and apple/testflight.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(pwd)"
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"
dest="${1:-/Applications}"
identity="Developer ID Application: Toby Godat (Q6NAWA42Y2)"
build="$(date -u +%Y%m%d.%H%M)"
derived="$root/target/apple-install"
app="$derived/Build/Products/Release/Inkling.app"

INKLING_CORE_TARGETS=aarch64-apple-darwin apple/core.sh
xcodegen generate --spec apple/project.yml --project apple --quiet
rm -rf "$app"
xcodebuild -project apple/Inkling.xcodeproj -scheme Inkling -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$derived" \
  CURRENT_PROJECT_VERSION="$build" CODE_SIGNING_ALLOWED=NO -quiet build

# The asset catalog holds only the iPhone's icon, so the Mac's goes in before signing.
cp icon/Inkling.icns "$app/Contents/Resources/Inkling.icns"
plutil -replace CFBundleIconFile -string Inkling "$app/Contents/Info.plist"
codesign --force --options runtime --timestamp --sign "$identity" "$app"
codesign --verify --strict --deep "$app"

# Staged, so the running app's bundle is never half-copied and is missing only between the two
# renames. A crash leaves at most a .new or .old, which the next run removes first.
installed="$dest/Inkling.app"
rm -rf "$installed.new" "$installed.old"
ditto "$app" "$installed.new"
[ ! -e "$installed" ] || mv "$installed" "$installed.old"
mv "$installed.new" "$installed"
rm -rf "$installed.old"
echo "installed $installed $(plutil -extract CFBundleShortVersionString raw "$installed/Contents/Info.plist") ($build)"
