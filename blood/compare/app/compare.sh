#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_DATA_DIR="$(mktemp -d)"
dir=$INKLING_DATA_DIR
"$HOME/.blood/bin/blood" build travelproof --emit cdylib -o "$dir/libtravel.dylib"
git show origin/t3/TOB-653-line-header:apple/Inkling/Views/PageStage.swift > "$dir/stage"
{
cat <<'SWIFT'
import Foundation
@_silgen_name("ink_drag") func drag(_ start: Double, _ dx: Double, _ w: Double) -> Double
@_silgen_name("ink_release") func release(_ page: Double, _ speed: Double, _ w: Double, _ ended: UInt8) -> Double
var mismatches = 0
var seed: UInt64 = 20261222
func random() -> Double {
    seed = seed &* 6364136223846793005 &+ 1
    return Double(seed >> 11) / 9007199254740992
}
for i in 0..<10000 {
    let w = [320.0, 375, 390, 402, 430][i % 5]
    let grabbed = random(), dx = (random() - 0.5) * 2 * w
    let speed = (random() - 0.5) * 4000
    let ended = i % 3 != 0
SWIFT
sed -n '/let width = view.bounds.width \* 0.92/p; /travel.place(at: grabbed -/p; /let gone = (1 - travel/p; /let back = pan.state/p' "$dir/stage" |
sed 's/view.bounds.width/w/g; s/travel.place(at: /let page = min(1.0, max(0.0, /; s/pan.translation(in: view).x \* backwards/dx/; s/, in: slot)/))/; s/travel\[slot\].page/page/; s/pan.state == .ended/ended/'
cat <<'SWIFT'
    if drag(grabbed, dx, w) != page || release(page, speed, w, ended ? 1 : 0) != (back ? 0.0 : 1.0) { mismatches += 1 }
}
print("10000 drag/release comparisons, \(mismatches) mismatches")
exit(mismatches == 0 ? 0 : 1)
SWIFT
} > "$dir/main.swift"
swiftc "$dir/main.swift" "$dir/libtravel.dylib" -Xlinker -rpath -Xlinker "$dir" -o "$dir/check"
timeout 20 "$dir/check"
