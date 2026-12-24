#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_DATA_DIR="$(mktemp -d)"
dir=$INKLING_DATA_DIR
trap 'rm -rf "$dir"' EXIT
export INKLING_DEMO="$dir/resources"
mkdir "$INKLING_DEMO"
cp ../apple/Demo/{demo.json,*.html,pictures/*} "$INKLING_DEMO/"
sed -n '/case "\/guide":/,/<\/article><\/body><\/html>/p' ../apple/Snapshots/Phone/SharedPageServer.swift | tail -n +3 > "$INKLING_DEMO/guide.html"
"$HOME/.blood/bin/blood" build travelproof --emit cdylib -o "$dir/libtravel.dylib"
cat ../apple/Inkling/Views/PageStage.swift > "$dir/stage"
{
cat ../apple/Inkling/Design/Motion.swift
sed '/^\/\/\/ Decide the axis/,$d' ../apple/Inkling/Model/TabScrub.swift
sed '/^#if os(iOS)/,$d' ../apple/Inkling/Model/ScrollIntent.swift
cat <<'SWIFT'
@_silgen_name("ink_seed") func seedFiles() -> UInt8
precondition(seedFiles() == 0)
@_silgen_name("ink_artwork") func checkArtwork() -> UInt8
let artworkResult = checkArtwork()
print("SharedPageServer artwork restore, status \(artworkResult)")
if artworkResult != 0 { exit(1) }
@_silgen_name("ink_center") func center(_ width: Double, _ slots: UInt64, _ index: UInt64) -> Double
@_silgen_name("ink_fold") func fold(_ distance: inout Double, _ delta: Double, _ hidden: UInt8) -> UInt8
@_silgen_name("ink_page") func advance(_ at: Double, _ velocity: inout Double, _ goal: Double, _ dt: Double) -> Double
@_silgen_name("ink_drag") func drag(_ start: Double, _ dx: Double, _ w: Double) -> Double
@_silgen_name("ink_release") func release(_ page: Double, _ speed: Double, _ w: Double, _ ended: UInt8) -> Double
var mismatches = 0
var seed: UInt64 = 20261222
func sampleUnit() -> Double {
    seed = seed &* 6364136223846793005 &+ 1
    return Double(seed >> 11) / 9007199254740992
}
for i in 0..<10000 {
    let w = [320.0, 375, 390, 402, 430][i % 5]
    let grabbed = sampleUnit(), dx = (sampleUnit() - 0.5) * 2 * w
    let speed = (sampleUnit() - 0.5) * 4000
    let ended = i % 3 != 0
SWIFT
sed -n '/let width = view.bounds.width \* 0.92/p; /travel.place(at: grabbed -/p; /let gone = (1 - travel/p; /let back = pan.state/p' "$dir/stage" |
sed 's/view.bounds.width/w/g; s/travel.place(at: /let page = min(1.0, max(0.0, /; s/pan.translation(in: view).x \* backwards/dx/; s/, in: slot)/))/; s/travel\[slot\].page/page/; s/pan.state == .ended/ended/'
cat <<'SWIFT'
    if drag(grabbed, dx, w) != page || release(page, speed, w, ended ? 1 : 0) != (back ? 0.0 : 1.0) { mismatches += 1 }
}
print("10000 drag/release comparisons, \(mismatches) mismatches")
var steps = 0
for i in 0..<10000 {
    var t = sampleUnit(), v = 10 * (sampleUnit()-0.5), actualV = v
    let goal = Double(i % 2), dt = 1 / [30.0,60.0,120.0][i % 3]
    let actual = advance(t, &actualV, goal, dt)
    InklingMotion.pageSpring.update(value: &t, velocity: &v, target: goal, deltaTime: dt)
    if abs(actual - t) > 1e-9 || abs(actualV - v) > 1e-9 { steps += 1 }
}
print("10000 page spring steps, \(steps) mismatches")
var centers = 0, folds = 0, distance = 0.0, folded = false
var intent = ScrollIntent()
for i in 0..<10000 {
    let width = 320 + sampleUnit() * 500
    let count = 3 + i % 4, index = (i / 4) % count
    let row = TabRow(width: min(width, 480) - 24, count: count)
    let actual = center(width, UInt64(count+1), UInt64(index < 3 ? index : index+1))
    if abs(actual - (row.middle(index) + (width-row.width)/2)) > 1e-9 { centers += 1 }
    let delta = (sampleUnit()-0.5)*80
    let hidden = fold(&distance, delta, folded ? 1 : 0) != 0
    folded = intent.hidden(after: delta, currently: folded)
    if hidden != folded { folds += 1 }
}
print("10000 dock centers, \(centers) mismatches. 10000 scroll steps, \(folds) mismatches")
exit(mismatches + steps + centers + folds == 0 ? 0 : 1)
SWIFT
} > "$dir/main.swift"
swiftc "$dir/main.swift" "$dir/libtravel.dylib" -Xlinker -rpath -Xlinker "$dir" -o "$dir/check"
perl -e 'alarm 20; exec @ARGV or die $!' "$dir/check"
python3 - "$dir" <<'PY'
import json, pathlib, re, sys, textwrap
folder = pathlib.Path(sys.argv[1])
swift = pathlib.Path("../apple/Inkling/Model/Demo.swift").read_text()
docs = re.findall(r'"([^"]+)",\s*(?:0|day(?: \* 4)?),\s*"""\n(.*?)\n +"""', swift, re.S)
assert len(docs) == 3
bad = sum((folder / "documents" / (key + ".md")).read_text() != textwrap.dedent(body) for key, body in docs)
articles = json.loads((folder / "resources/demo.json").read_text())["articles"]
lib = folder / "library"
items = json.loads((lib / "library.json").read_text())["books"]
assert len(items) == len(articles) == 4
for item, reference in zip(items, articles):
    book = json.loads((lib / "books" / (item["id"] + ".json")).read_text())
    bad += not (book["source"]["url"] == reference["url"]
                and item["position"]["fraction"] == reference.get("fraction", 0)
                and bool(item["archived"]) == reference.get("archived", False)
                and item["words"] > 0 and (lib / item["icon"]).is_file())
print(f"{len(articles)} article records and {len(docs)} complete drafts, {bad} mismatches")
sys.exit(bool(bad))
PY
