#!/bin/bash
# Puts the newest build that passed CI on blood-main onto this Mac and Toby's iPhone, as "Inkling Blood"
# (com.tobygodat.inkling.blood) with its own library and sign-in, beside the current Inkling.
#
#   ~/.local/share/inkling-blood/update.sh        what launchd runs, see install.sh
#
# CI compiles both apps without a signature. This signs them with the identities in the login Keychain,
# so no key leaves the Mac. The Mac app is replaced only while it is closed, and never opened. The iPhone
# build goes on a page that only the tailnet can reach, because iOS always asks before it installs one.
set -euo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
repo=tobygodat/inkling
id=com.tobygodat.inkling.blood
name="Inkling Blood"
shown="inkling blood"
team=Q6NAWA42Y2
state=${INKLING_SHIP_STATE:-$HOME/.local/share/inkling-blood}
apps=${INKLING_SHIP_APPS:-/Applications}
site=$state/site
mkdir -p "$state" "$site"
if [[ -z ${INKLING_SHIP_LOCKED:-} ]]; then
  INKLING_SHIP_LOCKED=1 exec lockf -s -t 0 "$state/lock" "$0" "$@"
fi

# Pushes only: a pull request's build never reaches a device.
read -r run commit < <(gh run list -R $repo --workflow blood.yml --branch blood-main --event push --status success \
  --limit 1 --json databaseId,headSha --jq '.[0] // empty | "\(.databaseId) \(.headSha)"') || exit 0
newer() { [[ $run -gt $(cat "$state/$1" 2>/dev/null || echo 0) ]]; }
running() { pgrep -f "^$apps/$name.app/Contents/MacOS/" >/dev/null; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# take <artifact>: leaves its app in $work/<artifact>/Inkling.app
take() {
  gh run download "$run" -R $repo -n "$1" -D "$work/$1.zip"
  ditto -x -k "$work/$1.zip/$1.zip" "$work/$1"
  [[ $(plutil -extract "$2" raw "$3") == "$id" ]] || { echo "$1 of run $run isn't $id" >&2; exit 1; }
}

if newer mac && ! running; then
  app=$work/blood-mac-app/Inkling.app
  take blood-mac-app CFBundleIdentifier "$app/Contents/Info.plist"
  plutil -replace CFBundleName -string "$name" "$app/Contents/Info.plist"
  codesign --force --options runtime --timestamp --sign "Developer ID Application: Toby Godat ($team)" "$app"
  codesign --verify --strict --deep "$app"
  installed="$apps/$name.app"
  rm -rf "$installed.new"
  ditto "$app" "$installed.new"
  # Opened while this was signing: leave it, and try again next time.
  if running; then
    rm -rf "$installed.new"
  else
    # The replaced build stays in $state, to go back to.
    rm -rf "$state/previous.app"
    [[ ! -e $installed ]] || mv "$installed" "$state/previous.app"
    mv "$installed.new" "$installed"
    echo "$run" > "$state/mac"
    echo "$(date '+%F %T') Mac: ${commit:0:7}, build $(plutil -extract CFBundleVersion raw "$installed/Contents/Info.plist")"
  fi
fi

mode=${1:-plain}
if newer phone || [[ $mode != "$(cat "$state/phone-mode" 2>/dev/null || echo plain)" ]]; then
  checker="$(dirname "$0")/phone.py"
  case $mode in
    plain) artifact=blood-phone-app; profiles=() ;;
    share) artifact=blood-phone-share; profiles=(--profiles "$state/profiles") ;;
    *) exit 2 ;;
  esac
  mkdir "$work/Payload"
  app=$work/Payload/Inkling.app
  take "$artifact" CFBundleIdentifier "$work/$artifact/Inkling.app/Info.plist"
  python3 "$checker" zip "$mode" "$work/$artifact.zip/$artifact.zip"
  mv "$work/$artifact/Inkling.app" "$app"
  identity=$(python3 "$checker" prepare "$mode" "$work" ${profiles[@]+"${profiles[@]}"})
  sign() {
    codesign --force --sign "$identity" --timestamp=none --generate-entitlement-der \
      --entitlements "$work/$1.plist" "$2"
  }
  if [[ $mode == share ]]; then sign "$id.share" "$app/PlugIns/InklingShare.appex"; fi
  sign "$id" "$app"
  codesign --verify --strict --deep "$app"
  build=$(plutil -extract CFBundleVersion raw "$app/Info.plist")
  version=$(plutil -extract CFBundleShortVersionString raw "$app/Info.plist")
  origin="https://$(tailscale status --json | plutil -extract Self.DNSName raw - | sed 's/\.$//'):${INKLING_SHIP_PORT:-10443}"
  (cd "$work" && zip -qry "$work/$build.ipa" Payload)
  python3 "$checker" ipa "$mode" "$work/$build.ipa"
  mv "$work/$build.ipa" "$site/$build.ipa"
  # The build's own icon, for the page and for the home screen while iOS downloads.
  cp "$app/Inkling76x76@2x~ipad.png" "$site/$build.png"
  # Named .xml so the page server sends a type iOS takes.
  cat > "$site/$build.xml" <<X
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>items</key><array><dict>
<key>assets</key><array><dict><key>kind</key><string>software-package</string><key>url</key><string>$origin/$build.ipa</string></dict><dict><key>kind</key><string>display-image</string><key>url</key><string>$origin/$build.png</string></dict></array>
<key>metadata</key><dict><key>bundle-identifier</key><string>$id</string><key>bundle-version</key><string>$version</string><key>kind</key><string>software</string><key>title</key><string>$shown</string></dict>
</dict></array></dict></plist>
X
  # Last, and in one move, so the page never names a build that isn't there yet.
  cat > "$site/index.new" <<X
<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>$shown</title><link rel="icon" href="$build.png"><link rel="apple-touch-icon" href="$build.png">
<style>:root{color-scheme:light dark}body{font:17px -apple-system,sans-serif;margin:0;min-height:100svh;display:grid;place-content:center;justify-items:center;gap:1.25rem}img{width:76px;border-radius:17px;box-shadow:0 0 0 .5px #0002,0 2px 10px #0002}h1{font:600 28px ui-serif,serif;margin:0}p{margin:0;opacity:.6;font-size:15px}a{font-weight:600;padding:.8rem 2rem;border-radius:999px;background:CanvasText;color:Canvas;text-decoration:none}</style>
<img src="$build.png" alt=""><h1>$shown</h1><a href="itms-services://?action=download-manifest&amp;url=$origin/$build.xml">Install</a><p>$build · ${commit:0:7}</p></html>
X
  mv "$site/index.new" "$site/index.html"
  find "$site" -type f ! -name index.html ! -name "$build.*" -delete
  echo "$mode" > "$state/phone-mode"
  echo "$run" > "$state/phone"
  echo "$(date '+%F %T') iPhone: ${commit:0:7}, build $build, at $origin"
fi
