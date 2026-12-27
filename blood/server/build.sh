#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
export BLOOD_WASM_LD="${BLOOD_WASM_LD:-$(ls "$HOME"/.rustup/toolchains/1.99.1-*/lib/rustlib/*/bin/gcc-ld/wasm-ld | head -1)}"
feeds=${INKLING_FEEDS:-"$PWD/feeds"}
html_pkg=${INKLING_HTML:-"$PWD/html"}
host_pkg=${INKLING_HOST:-"$PWD/host"}
out="$PWD/server/worker.wasm"
if [ -f "$feeds/xml.blood" ]; then
  # Compile against the sibling parser when available, without modifying
  # either package manifest or adding a dependency to the shipping workspace.
  tmp=$(mktemp -d "$PWD/server/.bridge.XXXXXX")
  trap 'rm -rf "$tmp"' EXIT
  mkdir "$tmp/server" "$tmp/feeds" "$tmp/html" "$tmp/host"
  cp "$host_pkg"/*.blood "$tmp/host/"
  cp "$feeds"/*.blood "$tmp/feeds/"
  cp "$html_pkg"/*.blood "$tmp/html/"
  cp server/*.blood "$tmp/server/"
  cp server/feed-adapter.in "$tmp/server/adapter.blood"
  if [ -f "$feeds/mime.blood" ]; then cat server/mail-adapter.in >> "$tmp/server/adapter.blood"; fi
  sed 's/members: \[.*\]/members: ["host","server","feeds","html"]/' workspace.blood > "$tmp/workspace.blood"
  cat > "$tmp/server/package.blood" <<'EOF'
Package {
    name: "server"
    version: "0.1.0"
    deps: [Dep { name: "feeds" }]
    ffi: Ffi {
        symbols: ["ink_step", "ink_mail", "ink_feed", "ink_verify", "ink_decode_charset"]
        common: Link { ld_flags: ["--allow-undefined"] }
    }
}
EOF
  cd "$tmp"
  # Each build has a new folder, whose store Blood would otherwise keep in ~/.cache for good.
  export BLOOD_DB="$tmp/.blood"
fi
blood build server --target wasm32-unknown-unknown --emit cdylib -o "$out"
