#!/bin/bash
# Each model calculation comes directly from the checked-in Swift methods.
set -euo pipefail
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
var seed: UInt64 = 42
func sample(_ n: Int) -> Int {
    seed = seed &* 6364136223846793005 &+ 1
    return Int((seed >> 10) % UInt64(n))
}
var mismatches = 0, cases = 0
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
for path in CommandLine.arguments.dropFirst() {
    let text = try String(contentsOfFile: path, encoding: .utf8)
    for f in [0.0,0.01,0.25,0.5,0.98,1.0] {
        compare(NSRange(location: 0,length: text.utf16.count),f,3600*f)
    }
}
for _ in 0..<10000 {
    compare(NSRange(location: sample(1000000),length: sample(1000000)),Double(sample(65537))/65536,Double(sample(864000))/10)
}
print("Reader comparisons \(cases), mismatches \(mismatches)")
exit(mismatches == 0 ? 0 : 1)
SWIFT
} > "$dir/main.swift"
swiftc "$dir/main.swift" -L"$dir" -lreader -Xlinker -rpath -Xlinker "$dir" -o "$dir/compare"
timeout 30 "$dir/compare" ../apple/Demo/*.html
