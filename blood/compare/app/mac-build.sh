#!/bin/bash
# Builds the Mac app for a proof, under an ID no installed app has, and prints where it is. It stays out
# of out/mac, and a failed build leaves nothing to launch. Launch it with mac_proof.py.
set -euo pipefail
cd "$(dirname "$0")/../.."
export INKLING_BUNDLE_ID=${INKLING_BUNDLE_ID:-com.tobygodat.inkling.writerproof}
[[ $INKLING_BUNDLE_ID =~ ^com\.tobygodat\.inkling\.[a-z0-9]*proof$ ]] || { echo "$INKLING_BUNDLE_ID is not a proof's bundle ID" >&2; exit 2; }
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_DATA_FOLDER="Inkling Proof" INKLING_MAC_OUT="$PWD/out/mac-proof"
app=$INKLING_MAC_OUT/Inkling.app
rm -rf "$app"
if ! { blood pkg fetch && timeout 300 ./build.sh mac; } >&2; then
  rm -rf "$app"
  echo "The Mac proof build failed" >&2
  exit 1
fi
echo "$app"
