#!/bin/bash
# The app and its embedded extension must agree on their App Group. The
# unsigned CI archive needs entitlement templates before Xcode's cloud export.
set -euo pipefail
action="${1:?prepare or verify}"
app="${2:?path to Inkling.app}"
bundle="${3:?app bundle ID}"
group="group.$bundle"
team="Q6NAWA42Y2"
case "$action" in
  prepare|verify) ;;
  *) echo "expected prepare or verify" >&2; exit 2 ;;
esac

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
# Nested code is always signed first.
for suffix in .share ""; do
  product="$app"
  if [ -n "$suffix" ]; then product="$app/PlugIns/InklingShare.appex"; fi
  identifier="$bundle$suffix"
  if [ "$(plutil -extract CFBundleIdentifier raw "$product/Info.plist")" != "$identifier" ] ||
     [ "$(plutil -extract InklingAppGroup raw "$product/Info.plist")" != "$group" ]; then
    echo "error: wrong bundle ID or App Group for $identifier" >&2; exit 1
  fi
  if [ "$action" = prepare ]; then
    # This ad-hoc signature carries the capability to -exportArchive without
    # creating a development identity on the runner. It cannot install on a phone.
    sed "s/\\\$(INKLING_BUNDLE_ID)/$bundle/g" "$(dirname "$0")/Inkling.entitlements" > "$work/request.plist"
    /usr/libexec/PlistBuddy -c "Add :application-identifier string $team.$identifier" \
      -c "Add :com.apple.developer.team-identifier string $team" "$work/request.plist"
    codesign --force --sign - --timestamp=none --generate-entitlement-der --entitlements "$work/request.plist" "$product"
  fi
  codesign -d --entitlements - --xml "$product" > "$work/signed.plist" 2>/dev/null
  if [ "$(/usr/libexec/PlistBuddy -c 'Print :application-identifier' "$work/signed.plist")" != "$team.$identifier" ] ||
     [ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.application-groups:0' "$work/signed.plist")" != "$group" ]; then
    echo "error: $identifier is missing its signed identity or $group" >&2; exit 1
  fi
done
