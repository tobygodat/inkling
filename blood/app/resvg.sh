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
guard="$PWD/resvg-guard.rs"
version=0.51.0
hash=ea1217acbbc07a5260ebf824503cb75d4080493485235cbe67f97e7921b076ba
dest="$PWD/out/resvg/$1"
built="$hash-4-$(shasum -a 256 < "$guard" | cut -c1-16)"
if [[ -f "$dest/libresvg.a" && -f "$dest/$built" ]]; then exit 0; fi
mkdir -p "$dest"
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
cd "$temp"
curl -fsSL --retry 3 "https://codeload.github.com/linebender/resvg/tar.gz/refs/tags/v$version" -o source.tar.gz
echo "$hash  source.tar.gz" | shasum -a 256 -c -
tar xzf source.tar.gz --strip-components=1
cp "$guard" crates/c-api/guard.rs
echo "mod guard;" >> crates/c-api/lib.rs
if [[ ${GITHUB_ACTIONS:-} == true && $1 != mac ]]; then rustup target add "$target"; fi
cargo rustc --locked --manifest-path crates/c-api/Cargo.toml --release --no-default-features \
  --features system-fonts,raster-images --crate-type staticlib --target "$target" --target-dir "$temp/target"
cp LICENSE-MIT "$dest/resvg-license.txt"
# An Apple binary can name three exception handlers. Blood, Objective-C and C++ need theirs to catch
# anything. A drawing that panics is stopped before it unwinds (`resvg-guard.rs`), so Rust gives its up.
rust=$(rustc --print sysroot)
export DYLD_LIBRARY_PATH="$rust/lib" LD_LIBRARY_PATH="$rust/lib"
"$rust/lib/rustlib/$(rustc -vV | sed -n 's/^host: //p')/bin/rust-objcopy" --remove-section __LD,__compact_unwind \
  --remove-section __TEXT,__eh_frame "target/$target/release/libresvg.a"
mv "target/$target/release/libresvg.a" "$dest/"
touch "$dest/$built"
