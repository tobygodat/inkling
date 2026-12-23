#!/bin/bash
# Builds the port as "Inkling Blood" (com.tobygodat.inkling.blood) for a registered iPhone, signed for
# development, beside the current Inkling: its own data and sign-in, and signed out until told
# otherwise. Writes out/device/InklingBlood.ipa. Runs on Linux with omarchy-apple-dev and rcodesign.
#
#   ./sideload.sh
#
# The first run on a machine needs the profile, which needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH:
#   ~/pymobile3-venv/bin/python ~/.local/share/omarchy-apple-dev/tools/provision-dev.py --bundle-id com.tobygodat.inkling.blood
set -euo pipefail
cd "$(dirname "$0")"
id=com.tobygodat.inkling.blood
dev=${1:-$HOME/.config/omarchy-apple-dev/development}
[[ -f $dev/$id.mobileprovision ]] || { echo "no profile for $id in $dev; see the top of this script" >&2; exit 1; }
# The share extension needs an App Group this ID doesn't have.
INKLING_BUILD=$(date -u +%Y%m%d.%H%M) INKLING_SHARE=NO INKLING_BUNDLE_ID=$id INKLING_DISPLAY_NAME="Inkling Blood" ./build.sh device
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/Payload"
cp -a out/device/Inkling.app "$work/Payload/"
app=$work/Payload/Inkling.app
cp "$dev/$id.mobileprovision" "$app/embedded.mobileprovision"
# The profile also allows every Keychain group of the team. Leaving that out keeps this app to its own
# items, so it can never see the current app's sign-in.
python3 - "$app/embedded.mobileprovision" "$work/entitlements.plist" <<'P'
import plistlib, sys
raw = open(sys.argv[1], "rb").read()
all = plistlib.loads(raw[raw.index(b"<?xml"):raw.rindex(b"</plist>") + 8])["Entitlements"]
with open(sys.argv[2], "wb") as f:
    plistlib.dump({k: all[k] for k in ("application-identifier", "com.apple.developer.team-identifier", "get-task-allow")}, f)
P
rcodesign sign --pem-file "$dev/key.pem" --certificate-der-file "$dev/cert.der" --team-name Q6NAWA42Y2 \
  --entitlements-xml-file "$work/entitlements.plist" "$app"
ipa=$PWD/out/device/InklingBlood.ipa
rm -f "$ipa"
(cd "$work" && zip -qry "$ipa" Payload)
echo "$ipa"
