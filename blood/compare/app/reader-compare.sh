#!/bin/bash
# Each model calculation comes directly from the checked-in Swift methods.
set -euo pipefail
seed=42
if [[ ${1:-} == --seed && -n ${2:-} ]]; then
  seed=$2
  shift 2
elif [[ ${1:-} =~ ^[0-9]+$ ]]; then
  seed=$1
  shift
fi
cd "$(dirname "$0")/../.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_DATA_DIR="$dir"
ext=so
if [[ $(uname) == Darwin ]]; then ext=dylib; fi
blood build travelproof --release --emit cdylib -o "$dir/libreader.$ext"
{
echo 'import Foundation'
sed -n '/^func readingDuration(/,/^}/p' ../apple/Inkling/Views/ReadingActivity.swift
echo 'struct Model { struct Rendered { var chapters: [NSRange] }; let rendered: Rendered'
sed -n '/^    private static func progress(/,/^    }/p; /^    func character(/,/^    }/p' ../apple/Inkling/Reader/ReaderModel.swift | sed 's/private static/static/'
echo '}'
cat <<'SWIFT'
@_silgen_name("ink_reader_offset") func offset(_ start: Int, _ length: Int, _ f: Double) -> Int
@_silgen_name("ink_reader_progress") func progress(_ chapter: Int, _ count: Int, _ f: Double) -> Double
@_silgen_name("ink_reader_duration") func duration(_ seconds: Double) -> UInt64
@_silgen_name("ink_reader_landing_offset") func landingOffset(_ y: Double, _ height: Double, _ viewport: Double) -> Double
@_silgen_name("ink_reader_landing_end") func landingEnd(_ y: Double, _ height: Double, _ viewport: Double) -> UInt64
var seed: UInt64 = UInt64(CommandLine.arguments[1])!
func sample(_ n: Int) -> Int {
    seed = seed &* 6364136223846793005 &+ 1
    return Int((seed >> 10) % UInt64(n))
}
func swiftLanding(_ y: Double, _ height: Double, _ viewport: Double) -> (Double, Bool) {
    let most = max(height - viewport, 0)
    let clamped = min(max(y, 0), most)
    return (clamped, clamped > 0 && clamped + viewport >= height - 2)
}
var mismatches = 0, cases = 0
func compareLanding(_ y: Double, _ height: Double, _ viewport: Double) {
    let (wantOffset, wantEnd) = swiftLanding(y, height, viewport)
    let gotOffset = landingOffset(y, height, viewport)
    let gotEnd = landingEnd(y, height, viewport) != 0
    if abs(gotOffset - wantOffset) > 1e-9 || gotEnd != wantEnd { mismatches += 1 }
    cases += 1
}
func compare(_ range: NSRange, _ fraction: Double, _ seconds: Double) {
    let m = Model(rendered: .init(chapters: [range]))
    let count = sample(1024)+1, chapter = sample(count)
    let f = Double(Float(fraction))
    let hash = readingDuration(seconds).utf8.reduce(UInt64(0)) { ($0*257 + UInt64($1)) % 4294967291 }
    if duration(seconds) != hash { mismatches += 1 }
    if m.character(chapter: 0, fraction: f) != offset(range.location,range.length,f) { mismatches += 1 }
    if Model.progress(chapter: chapter,chapters: count,fraction: f) != progress(chapter,count,f) { mismatches += 1 }
    cases += 3
}
for (y, h, vp) in [
    (1250.0, 1500.0, 600.0), (750.0, 1500.0, 600.0), (10.0, 500.0, 600.0),
    (0.0, 601.0, 600.0), (0.5, 601.0, 600.0), (-20.0, 1500.0, 600.0),
    (897.9, 1500.0, 600.0), (898.0, 1500.0, 600.0), (898.1, 1500.0, 600.0),
    (900.0, 1500.0, 600.0), (0.0, 0.0, 600.0), (50.0, 600.0, 600.0),
] {
    compareLanding(y, h, vp)
}
for path in CommandLine.arguments.dropFirst(2) {
    let text = try String(contentsOfFile: path, encoding: .utf8)
    for f in [0.0,0.01,0.25,0.5,0.98,1.0] {
        compare(NSRange(location: 0,length: text.utf16.count),f,3600*f)
    }
}
for _ in 0..<10000 {
    compare(NSRange(location: sample(1000000),length: sample(1000000)),Double(sample(65537))/65536,Double(sample(864000))/10)
    let viewport = Double(sample(1200) + 200)
    let height = Double(sample(50000)) / 10.0
    let y = Double(sample(60000)) / 10.0 - 500.0
    compareLanding(y, height, viewport)
}
print("Reader comparisons \(cases), mismatches \(mismatches) (seed \(CommandLine.arguments[1]))")
exit(mismatches == 0 ? 0 : 1)
SWIFT
} > "$dir/main.swift"
swiftc "$dir/main.swift" -L"$dir" -lreader -Xlinker -rpath -Xlinker "$dir" -o "$dir/compare"
timeout 30 "$dir/compare" "$seed" ../apple/Demo/*.html
