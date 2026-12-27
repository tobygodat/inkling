#!/bin/bash
set -euo pipefail
sdk=$1
triple=$2
out=$3
app=$4
version=2.5.0
hash=4e6cd7a8bb44ee0320300c7870a43ed6439500da4b8aeccaf418dc5725fc7df9
dest="$out/math-$hash"
if [[ ! -f "$dest/math.a" ]]; then
  temp=$(mktemp -d)
  trap 'rm -rf "$temp"' EXIT
  cd "$temp"
  curl -fsSL --retry 3 "https://codeload.github.com/kostub/iosMath/tar.gz/refs/tags/$version" -o source.tar.gz
  echo "$hash  source.tar.gz" | shasum -a 256 -c -
  tar -xzf source.tar.gz --strip-components=1
  xcrun --sdk "$sdk" clang -target "$triple" -Os -fobjc-arc -fmodules -fmodule-name=iosMath \
    -IiosMath -IiosMath/lib -IiosMath/render -IiosMath/render/internal -c \
    iosMath/lib/*.m iosMath/render/MTFont*.m iosMath/render/MTMathListDisplay.m \
    iosMath/render/UIColor+HexString.m iosMath/render/internal/*.m
  xcrun libtool -static -o math.a ./*.o
  mkdir -p "$dest"
  cp LICENSE "$dest/iosMath-license.txt"
  cp iosMath/fonts/{latinmodern-math.otf,latinmodern-math.plist,GUST-FONT-LICENSE.txt} "$dest/"
  mv math.a "$dest/"
fi
cp "$dest"/*.txt "$app/"
cp "$dest"/latinmodern-math.* "$app/fonts/"
cp "$dest/math.a" "$out/math.a"
