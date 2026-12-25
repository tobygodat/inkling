#!/bin/bash
# Settings and shared links written by each app and read by the other. Nothing here touches a real
# app's defaults, App Group or Keychain. See README.md.
set -euo pipefail
cd "$(dirname "$0")/../../.."
export PATH="$HOME/.blood/bin:$PATH" INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1
work=$(mktemp -d)
name=inkling-names-$$
trap 'rm -rf "$work"; defaults delete "$name" >/dev/null 2>&1 || true; rm -f "$HOME/Library/Preferences/$name.plist"' EXIT
export INKLING_DATA_DIR="$work/data"
./speech/ort.sh mac
blood build names --emit cdylib -o "$work/libnames.dylib"
app=../apple/Inkling
{
  echo 'import CryptoKit'; echo 'import Foundation'; echo 'import SwiftUI'
  cat $app/Model/Section.swift
  sed -n '/^enum ReaderControls/,/^}/p' $app/Model/ScrollIntent.swift
  sed -n '/^enum ReaderMargin/,/^}/p; /^enum Appearance/,/^}/p' $app/Views/AppearancePanel.swift
  sed -n '/^public enum NarrationVoice/,/^}/p' ../apple/InklingCore/Sources/InklingCore/NarrationEngine.swift
  echo 'enum Pins {'
  sed -n '/static let pinnedDefaultsKey/p; /static let maxPinnedShortcuts/p; /static func loadPinnedShortcuts/,/^    }/p' $app/Model/Navigator.swift | sed 's/private //'
  echo '}'
  sed '/^import/d' ../apple/InklingCore/Sources/InklingCore/SharedArticle.swift
  cat compare/migrate/names/names.swift
} >"$work/main.swift"
swiftc -O -Xlinker -rpath -Xlinker "$work" "$work/main.swift" "$work/libnames.dylib" -o "$work/$name"
"$work/$name"
