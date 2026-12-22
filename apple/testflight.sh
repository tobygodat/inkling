#!/bin/bash
# Archives the native SwiftUI iPhone app from apple/ as Inkling (com.tobygodat.inkling, the App Store
# Connect app the GPUI app ios/ used to ship to) in Release for a real iPhone, signs it for the App Store (team Q6NAWA42Y2) and uploads it to
# TestFlight. The TestFlight workflow (.github/workflows/testflight.yml) runs it on a GitHub macOS
# runner, so a build reaches the iPhone with the Mac closed.
#
#   apple/testflight.sh [build number]    archive, sign, upload
#   apple/testflight.sh --archive-only    archive unsigned and stop; needs no key
#
# The build number defaults to the UTC time, as in ios/testflight.sh, so each upload is higher than
# the last. The App Store Connect API key comes from the environment: APP_STORE_CONNECT_KEY_ID,
# APP_STORE_CONNECT_ISSUER_ID and APP_STORE_CONNECT_KEY: the .p8 file's text, the same file in base64
# (as the Keychain keeps it for ios/testflight.sh), or only the base64 between its BEGIN and END
# lines, spaces and line breaks allowed. It must have the
# Admin role, because only Admin keys may use the cloud-managed distribution certificate; any other
# role fails with "Cloud signing permission error". The key is written to a private temp folder for
# the run and deleted after.
#
# The archive is unsigned and only the export signs, in the cloud. An archive signed on a fresh
# runner would mint a new Apple Development certificate on every run, each orphaned when the runner
# goes, until the team hits Apple's limit. Before export a local ad-hoc signature carries the
# App Group into Xcode's signing request for both bundles. Check the exported IPA before upload.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(pwd)"
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"

archive_only=0
if [ "${1:-}" = --archive-only ]; then archive_only=1; shift; fi
build="${1:-$(date -u +%Y%m%d.%H%M)}"
work="$root/target/apple-testflight"
archive="$work/Inkling.xcarchive"
export_dir="$work/export"
team="Q6NAWA42Y2"
bundle_id="com.tobygodat.inkling"
display_name="Inkling"

if [ "$archive_only" = 0 ]; then
  for name in APP_STORE_CONNECT_KEY_ID APP_STORE_CONNECT_ISSUER_ID APP_STORE_CONNECT_KEY; do
    [ -n "${!name:-}" ] || { echo "error: $name is not set; see ios/README.md, TestFlight from the cloud" >&2; exit 1; }
  done
  # The key is rebuilt as a clean PEM from whatever form the secret holds, and checked before the
  # half hour of building: a password manager may keep it with literal \n, quotes, or its line
  # breaks turned into spaces.
  key_dir="$(mktemp -d -t inkling-asc.XXXXXX)"
  # Only the script's own exit removes it, never a subshell's.
  trap 'if [ "$BASH_SUBSHELL" = 0 ]; then rm -rf "$key_dir"; fi' EXIT
  key_file="$key_dir/AuthKey_$APP_STORE_CONNECT_KEY_ID.p8"
  key_body() {
    local text
    text="${1//\\n/$'\n'}"
    text="$(tr -d '"\r' <<<"$text")"
    if grep -q 'BEGIN PRIVATE KEY' <<<"$text"; then
      sed -e 's/.*-----BEGIN PRIVATE KEY-----//' -e 's/-----END PRIVATE KEY-----.*//' <<<"$(tr '\n' ' ' <<<"$text")" | tr -d ' \t'
    else
      local compact decoded
      compact="$(tr -d ' \t\n' <<<"$text")"
      decoded="$(base64 -d <<<"$compact" 2>/dev/null | tr -d '\0' || true)"
      if grep -q 'BEGIN PRIVATE KEY' <<<"$decoded"; then key_body "$decoded"; else echo "$compact"; fi
    fi
  }
  body="$(key_body "$APP_STORE_CONNECT_KEY")"
  (umask 077 && printf -- '-----BEGIN PRIVATE KEY-----\n%s\n-----END PRIVATE KEY-----\n' "$(fold -w 64 <<<"$body")" >"$key_file")
  if ! openssl pkey -in "$key_file" -noout 2>/dev/null; then
    echo "error: APP_STORE_CONNECT_KEY is not a private key. Its key body is ${#body} characters; an App Store Connect .p8's is about 200, starting MIG." >&2
    exit 1
  fi
  unset body
fi

# Passed as overrides so apple/project.yml keeps com.tobygodat.inkling.native.
# An iPhone archive needs only the iPhone slice. The TestFlight workflow builds InklingCore itself,
# or restores it from its cache when the Rust is unchanged, and sets INKLING_CORE_READY.
[ "${INKLING_CORE_READY:-}" = true ] || INKLING_CORE_TARGETS="aarch64-apple-darwin aarch64-apple-ios" apple/core.sh
xcodegen generate --spec apple/project.yml --project apple --quiet
rm -rf "$archive" "$export_dir"
mkdir -p "$export_dir"
xcodebuild -project apple/Inkling.xcodeproj -scheme Inkling -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$archive" -derivedDataPath "$work/xcode" \
  CURRENT_PROJECT_VERSION="$build" \
  INKLING_BUNDLE_ID="$bundle_id" \
  INKLING_DISPLAY_NAME="$display_name" \
  ENABLE_HARDENED_RUNTIME=NO \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  -quiet archive

version="$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleShortVersionString' "$archive/Info.plist")"
app="$archive/Products/Applications/Inkling.app"
# App Store Connect refuses an iPhone app without its icon (ITMS-90713), and a build without an
# answer on encryption waits in TestFlight for a click.
for entry in CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName ITSAppUsesNonExemptEncryption; do
  if ! /usr/libexec/PlistBuddy -c "Print :$entry" "$app/Info.plist" >/dev/null; then
    echo "error: the archived Info.plist has no $entry. The app holds:" >&2
    ls "$app" >&2
    exit 1
  fi
done
if [ "$archive_only" = 1 ]; then
  echo "archived $display_name $version ($build) unsigned in $archive"
  exit 0
fi

apple/share-signing.sh prepare "$app" "$bundle_id"

cat >"$export_dir/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>export</string>
  <key>teamID</key><string>$team</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>uploadSymbols</key><true/>
</dict>
</plist>
EOF
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$export_dir/ExportOptions.plist" \
  -exportPath "$export_dir" -allowProvisioningUpdates \
  -authenticationKeyPath "$key_file" -authenticationKeyID "$APP_STORE_CONNECT_KEY_ID" \
  -authenticationKeyIssuerID "$APP_STORE_CONNECT_ISSUER_ID"

# The export must have signed it for this app on this team, for TestFlight.
unzip -q -o "$export_dir/Inkling.ipa" -d "$export_dir/unzipped"
apple/share-signing.sh verify "$export_dir/unzipped/Payload/Inkling.app" "$bundle_id"
entitlements="$(codesign -d --entitlements - --xml "$export_dir/unzipped/Payload/Inkling.app" 2>/dev/null)"
for expected in "$team.$bundle_id" beta-reports-active; do
  grep -q "$expected" <<<"$entitlements" \
    || { echo "error: the exported app is not signed for TestFlight: no $expected in its entitlements" >&2; exit 1; }
done

xcrun altool --upload-app -f "$export_dir/Inkling.ipa" -t ios --apiKey "$APP_STORE_CONNECT_KEY_ID" \
  --apiIssuer "$APP_STORE_CONNECT_ISSUER_ID" --p8-file-path "$key_file"
echo "uploaded $display_name $version ($build) to TestFlight. It reaches the iPhone once App Store Connect has processed it."
