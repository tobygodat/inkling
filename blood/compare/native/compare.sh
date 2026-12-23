#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
export PATH="$HOME/.blood/bin:$PATH"
mkdir -p out/parity
blood build parity --emit cdylib -o out/parity/libparity.dylib
{
  echo 'import Foundation'
  sed -n '/^import QuartzCore/,/^final class InkMask/{ /^final class InkMask/!p; }' ../apple/Inkling/Design/InkBlot.swift
  cat compare/native/compare.swift
} >out/parity/main.swift
swiftc -O -Xlinker -rpath -Xlinker @executable_path out/parity/main.swift out/parity/libparity.dylib -o out/parity/compare
out/parity/compare
