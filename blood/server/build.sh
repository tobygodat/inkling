#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
export BLOOD_WASM_LD="${BLOOD_WASM_LD:-$HOME/.rustup/toolchains/1.99.1-aarch64-apple-darwin/lib/rustlib/aarch64-apple-darwin/bin/gcc-ld/wasm-ld}"
feeds=${INKLING_FEEDS:-"$PWD/feeds"}
out="$PWD/server/worker.wasm"
if [ -f "$feeds/xml.blood" ]; then
  # Compile against the sibling parser when available, without modifying
  # either package manifest or adding a dependency to the shipping workspace.
  tmp=$(mktemp -d "$PWD/server/.bridge.XXXXXX")
  trap 'rm -rf "$tmp"' EXIT
  mkdir "$tmp/server" "$tmp/feeds"
  cp "$feeds"/*.blood "$tmp/feeds/"
  cp server/*.blood "$tmp/server/"
  cp server/feed-adapter.in "$tmp/server/adapter.blood"
  if [ -f "$feeds/mime.blood" ]; then cat server/mail-adapter.in >> "$tmp/server/adapter.blood"; fi
  echo 'Workspace { members: ["server","feeds"] }' > "$tmp/workspace.blood"
  sed -i '' 's/ffi: Ffi/deps: [Dep { name: "feeds" }], ffi: Ffi/' "$tmp/server/package.blood"
  cd "$tmp"
fi
blood build server --target wasm32-unknown-unknown --emit cdylib -o "$out"
