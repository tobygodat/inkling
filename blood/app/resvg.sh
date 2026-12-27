#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="/opt/homebrew/opt/rustup/bin:$PATH"
case "$1" in
  mac) target="$(rustc -vV | sed -n 's/^host: //p')" ;;
  sim) target=aarch64-apple-ios-sim ;;
  device) target=aarch64-apple-ios ;;
  *) exit 2 ;;
esac
version=0.51.0
hash=ea1217acbbc07a5260ebf824503cb75d4080493485235cbe67f97e7921b076ba
dest="$PWD/out/resvg/$1"
if [[ -f "$dest/libresvg.a" && -f "$dest/$hash" ]]; then exit 0; fi
mkdir -p "$dest"
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
cd "$temp"
curl -fsSL --retry 3 "https://codeload.github.com/linebender/resvg/tar.gz/refs/tags/v$version" -o source.tar.gz
echo "$hash  source.tar.gz" | shasum -a 256 -c -
tar xzf source.tar.gz --strip-components=1
if [[ ${GITHUB_ACTIONS:-} == true && $1 != mac ]]; then rustup target add "$target"; fi
cargo rustc --locked --manifest-path crates/c-api/Cargo.toml --release --no-default-features \
  --features system-fonts --crate-type staticlib --target "$target" --target-dir "$temp/target"
cp LICENSE-MIT "$dest/resvg-license.txt"
mv "target/$target/release/libresvg.a" "$dest/"
touch "$dest/$hash"
