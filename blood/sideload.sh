#!/bin/bash
# Builds the port as "Inkling Blood" (com.tobygodat.inkling.blood) for a registered iPhone, signed for
# development, beside the current Inkling: its own data and sign-in, and signed out until told
# otherwise. Writes out/device/InklingBlood.ipa. Runs on Linux with omarchy-apple-dev and rcodesign.
#
#   ./sideload.sh
#   ./sideload.sh --share [profile-directory]    see ship/README.md
#
# The first run on a machine needs the profile, which needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH:
#   ~/pymobile3-venv/bin/python ~/.local/share/omarchy-apple-dev/tools/provision-dev.py --bundle-id com.tobygodat.inkling.blood
set -euo pipefail
cd "$(dirname "$0")"
id=com.tobygodat.inkling.blood
mode=plain
if [[ ${1:-} == --share ]]; then mode=share; shift; fi
dev=${1:-$HOME/.config/omarchy-apple-dev/development}
[[ -f $dev/$id.mobileprovision ]] || { echo "no profile for $id in $dev; see the top of this script" >&2; exit 1; }
export INKLING_SHARE=NO
if [[ $mode == share ]]; then export INKLING_SHARE=YES; fi
INKLING_BUILD=$(date -u +%Y%m%d.%H%M) INKLING_BUNDLE_ID=$id INKLING_DISPLAY_NAME="Inkling Blood" INKLING_DATA_FOLDER="Inkling Blood" ./build.sh device
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/Payload"
cp -a out/device/Inkling.app "$work/Payload/"
app=$work/Payload/Inkling.app
python3 ship/phone.py prepare "$mode" "$work" --profiles "$dev"
args=(--entitlements-xml-file "$work/$id.plist")
if [[ $mode == share ]]; then
  args+=(--entitlements-xml-file "PlugIns/InklingShare.appex:$work/$id.share.plist")
fi
rcodesign sign --pem-file "$dev/key.pem" --certificate-der-file "$dev/cert.der" \
  --timestamp-url none --team-name Q6NAWA42Y2 "${args[@]}" "$app"
ipa=$PWD/out/device/InklingBlood.ipa
(cd "$work" && zip -qry "$work/InklingBlood.ipa" Payload)
python3 ship/phone.py ipa "$mode" "$work/InklingBlood.ipa"
mv "$work/InklingBlood.ipa" "$ipa"
echo "$ipa"
