#!/bin/bash
# Archives the native SwiftUI iPhone app from apple/ as Inkling Dev (com.tobygodat.inkling.dev)
# in Release for a real iPhone, signs it for development with the "Inkling Dev Development"
# profile (team Q6NAWA42Y2, the registered iPhones), uploads it to inkling-server and prints the
# install link, good for 24 hours.
# Usage: apple/ota.sh [build number]
# The build number defaults to the UTC time, as in ios/testflight.sh. Signing is manual, so no
# Xcode account is needed: the profile must be installed and the Apple Development identity in the
# login Keychain. The upload token is read from the login Keychain (service inkling-ota, account
# upload-token) and goes to curl on stdin, so it is never in a file, an argument or the log.
# INKLING_SERVER overrides the Worker's address. INKLING_OTA_TOKEN replaces the Keychain token, for a
# local Worker only: the verify-inkling skill's throwaway one.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(pwd)"
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"
build="${1:-$(date -u +%Y%m%d.%H%M)}"
server="${INKLING_SERVER:-https://inkling-server.tobygodat.workers.dev}"
work="$root/target/apple-ota"
archive="$work/Inkling-ota.xcarchive"
export_dir="$work/export"
derived="$work/xcode"
bundle_id="com.tobygodat.inkling.dev"
display_name="Inkling Dev"
profile="Inkling Dev Development"
share_profile="Inkling Dev Share Development"

token() { if [ -n "${INKLING_OTA_TOKEN:-}" ]; then echo "$INKLING_OTA_TOKEN"; else security find-generic-password -s inkling-ota -a upload-token -w; fi; }
[ -n "${INKLING_OTA_TOKEN:-}" ] || security find-generic-password -s inkling-ota -a upload-token >/dev/null 2>&1 \
  || { echo "error: no upload-token in the login Keychain under inkling-ota; see ios/README.md" >&2; exit 1; }

# Own bundle ID and display name so OTA installs sit beside TestFlight (com.tobygodat.inkling),
# passed as overrides so apple/project.yml keeps com.tobygodat.inkling.native.
apple/core.sh
xcodegen generate --spec apple/project.yml --project apple --quiet
rm -rf "$archive" "$export_dir"
mkdir -p "$export_dir"
xcodebuild -project apple/Inkling.xcodeproj -scheme Inkling -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$archive" -derivedDataPath "$derived" \
  CURRENT_PROJECT_VERSION="$build" \
  INKLING_BUNDLE_ID="$bundle_id" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Apple Development" \
  INKLING_APP_PROFILE="$profile" INKLING_SHARE_PROFILE="$share_profile" \
  INKLING_DISPLAY_NAME="$display_name" \
  ENABLE_HARDENED_RUNTIME=NO \
  -quiet archive

cat >"$export_dir/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>debugging</string>
  <key>destination</key><string>export</string>
  <key>teamID</key><string>Q6NAWA42Y2</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Apple Development</string>
  <key>provisioningProfiles</key>
  <dict>
    <key>$bundle_id</key><string>$profile</string>
    <key>$bundle_id.share</key><string>$share_profile</string>
  </dict>
  <key>thinning</key><string>&lt;none&gt;</string>
</dict>
</plist>
EOF
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$export_dir/ExportOptions.plist" \
  -exportPath "$export_dir"

unzip -q -o "$export_dir/Inkling.ipa" -d "$export_dir/unzipped"
apple/share-signing.sh verify "$export_dir/unzipped/Payload/Inkling.app" "$bundle_id"

version="$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleShortVersionString' "$archive/Info.plist")"
response="$(token \
  | sed 's/^/Authorization: Bearer /' \
  | curl --silent --show-error --fail-with-body -H @- -H 'content-type: application/octet-stream' \
    --data-binary @"$export_dir/Inkling.ipa" "$server/builds?version=$version&build=$build")" \
  || { echo "error: the upload was refused: $response" >&2; exit 1; }
echo "uploaded $display_name $version ($build). Open this on the iPhone within 24 hours:"
plutil -extract url raw -o - - <<<"$response"
