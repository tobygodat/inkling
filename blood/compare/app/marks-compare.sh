#!/bin/bash
# Random comparison of highlight rules between the checked-in Swift methods
# (Rendered.swift, ReaderModel.swift, Shelf.swift) and Blood (reader_marks.blood).
# Usage: blood/compare/app/marks-compare.sh [SEED] [SEQUENCES]
set -euo pipefail
seed=${1:-42}
sequences=${2:-10000}
cd "$(dirname "$0")/../.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_DATA_DIR="$dir"
ext=so
if [[ $(uname) == Darwin ]]; then ext=dylib; fi
blood build travelproof --release --emit cdylib -o "$dir/libreader.$ext"

python3 - "$dir/main.swift" <<'PY'
import sys
from pathlib import Path

rendered = Path("../apple/Inkling/Reader/Rendered.swift").read_text()
model = Path("../apple/Inkling/Reader/ReaderModel.swift").read_text()
shelf = Path("../apple/Inkling/Model/Shelf.swift").read_text()

def grab(src, start_marker, end_marker):
    a = src.index(start_marker)
    b = src.index(end_marker, a)
    return src[a:b]

# Extract verbatim Swift highlight logic from the checked-in files.
run_struct = grab(rendered, "    struct Run {", "    func chapter(at character: Int)")
rendered_methods = grab(rendered, "    func chapter(at character: Int)", "    /// Fast-path palette swap")

model_range = grab(model, "    private func range(of passage: Passage)", "    /// The reader's place")
model_char = grab(model, "    func character(chapter: Int, fraction: Double)", "    /// The highlight that covers")
model_marks = grab(model, "    /// The highlight that covers", "    #if os(macOS)")

shelf_marks = grab(shelf, "    /// Keeps `passage` among", "    /// Keeps an item's highlights")

# Adapt only the timestamp source in ReaderModel.highlight so Swift and Blood share the same `made`
# counter (exact same algorithm, deterministic `made` instead of wall clock).
model_marks = model_marks.replace(
    "let made = UInt64(Date().timeIntervalSince1970 * 1000)",
    "let made = nextMade",
)

out = f"""import Foundation

struct Passage: Hashable, Codable {{
    var chapter: UInt32
    var start: UInt64
    var end: UInt64
    var words: String
    var made: UInt64
}}

struct MovedPosition {{
    var chapter: UInt32
    var fraction: Float
}}

struct TextBox {{
    let string: String
}}

struct Rendered {{
    let text: TextBox
    let chapters: [NSRange]
    let runs: [Run]
{run_struct}
{rendered_methods}
}}

final class FakeLibrary {{
    var moved: [MovedPosition] = []
    func movedChapter(id: String, chapter: UInt32) -> MovedPosition? {{
        let idx = Int(chapter)
        return idx < moved.count ? moved[idx] : nil
    }}
}}

struct FakeItem {{ let id = "book" }}

final class Shelf {{
    let library = FakeLibrary()
    private var stored: [Passage] = []
    var lastChanged = false
    func highlights(_ id: String) -> [Passage] {{ stored }}
    func setHighlights(_ id: String, _ all: [Passage]) {{
        stored = all
        lastChanged = true
    }}
{shelf_marks}
    func reset(_ list: [Passage], moved: [MovedPosition]) {{
        stored = list
        library.moved = moved
        lastChanged = false
    }}
}}

final class ReaderModel {{
    let item = FakeItem()
    var rendered: Rendered
    let shelf: Shelf
    var selection = NSRange()
    var nextMade: UInt64 = 1
    var highlights: [Passage] {{ shelf.highlights(item.id) }}
    private var ranges: [Passage: NSRange?] = [:]

    init(rendered: Rendered, shelf: Shelf) {{
        self.rendered = rendered
        self.shelf = shelf
    }}
{model_range}
{model_char}
{model_marks}
}}

@_silgen_name("ink_marks_render")
func ink_marks_render(_ req: UnsafePointer<UInt8>, _ reqLen: UInt64, _ out: UnsafeMutablePointer<UInt8>, _ outLen: UInt64) -> Int64
@_silgen_name("ink_marks_replay")
func ink_marks_replay(_ req: UnsafePointer<UInt8>, _ reqLen: UInt64, _ out: UnsafeMutablePointer<UInt8>, _ outLen: UInt64) -> Int64

var rngState: UInt64 = 42
func nextRand() -> UInt64 {{
    rngState = rngState &* 6364136223846793005 &+ 1442695040888963407
    return rngState
}}
func randInt(_ n: Int) -> Int {{
    precondition(n > 0)
    return Int((nextRand() >> 16) % UInt64(n))
}}

let vocab: [String] = [
    "echo", "tree", "shore", "light", "echo", "tree",
    "🌳", "🌊", "👨‍👩‍👧‍👦", "🇺🇸", "✨",
    "cafe\\u{{0301}}", "na\\u{{0308}}ive", "a\\u{{0302}}\\u{{0323}}",
    "日本語", "漢字", "海辺", "東京", "日本語",
    "**echo**", "*tree*", "`code`", "note[^1]",
]

func randomChapter() -> String {{
    let paras = 1 + randInt(3)
    var blocks: [String] = []
    if randInt(3) == 0 {{
        blocks.append("# " + vocab[randInt(vocab.count)] + " " + vocab[randInt(vocab.count)])
    }}
    var usedNote = false
    for _ in 0..<paras {{
        let words = 4 + randInt(10)
        var parts: [String] = []
        for _ in 0..<words {{
            let w = vocab[randInt(vocab.count)]
            if w == "note[^1]" {{ usedNote = true }}
            parts.append(w)
        }}
        blocks.append(parts.joined(separator: " "))
    }}
    if usedNote {{
        blocks.append("[^1]: Footnote echo 🌳 日本語.")
    }}
    return blocks.joined(separator: "\\n\\n")
}}

struct RenderReq: Encodable {{ let chapters: [String] }}
struct RenderResp: Decodable {{
    let text: String
    let chapters: [ChapterSpan]
    let runs: [RunEntry]
    struct ChapterSpan: Decodable {{ let loc: Int; let len: Int }}
    struct RunEntry: Decodable {{
        let chapter: Int
        let rLoc: Int
        let rLen: Int
        let sStart: Int
        let sEnd: Int
        let text: String
    }}
}}

struct OpSpec: Encodable {{
    let kind: String
    let loc: Int
    let len: Int
    let made: UInt64
    let target: Passage?
}}

struct ReplayReq: Encodable {{
    let chapters: [String]
    let moved: [[Double]]
    let highlights: [Passage]
    let ops: [OpSpec]
}}

struct ReplayStep: Decodable {{
    let changed: Bool
    let highlights: [Passage]
}}
struct ReplayResp: Decodable {{ let steps: [ReplayStep] }}

var outBuf = [UInt8](repeating: 0, count: 4 * 1024 * 1024)
let encoder = JSONEncoder()
let decoder = JSONDecoder()

func renderViaBlood(_ chapters: [String]) -> Rendered {{
    let data = try! encoder.encode(RenderReq(chapters: chapters))
    let n: Int64 = data.withUnsafeBytes {{ raw in
        let ptr = raw.bindMemory(to: UInt8.self).baseAddress!
        return outBuf.withUnsafeMutableBufferPointer {{ ob in
            ink_marks_render(ptr, UInt64(data.count), ob.baseAddress!, UInt64(ob.count))
        }}
    }}
    precondition(n >= 0, "ink_marks_render failed: \\(n)")
    let resp = try! decoder.decode(RenderResp.self, from: Data(outBuf[0..<Int(n)]))
    let chs = resp.chapters.map {{ NSRange(location: $0.loc, length: $0.len) }}
    let runs = resp.runs.map {{ Rendered.Run(chapter: $0.chapter, rendered: NSRange(location: $0.rLoc, length: $0.rLen), source: $0.sStart..<$0.sEnd, text: $0.text) }}
    return Rendered(text: TextBox(string: resp.text), chapters: chs, runs: runs)
}}

func replayViaBlood(_ req: ReplayReq) -> ReplayResp {{
    let data = try! encoder.encode(req)
    let n: Int64 = data.withUnsafeBytes {{ raw in
        let ptr = raw.bindMemory(to: UInt8.self).baseAddress!
        return outBuf.withUnsafeMutableBufferPointer {{ ob in
            ink_marks_replay(ptr, UInt64(data.count), ob.baseAddress!, UInt64(ob.count))
        }}
    }}
    precondition(n >= 0, "ink_marks_replay failed: \\(n)")
    return try! decoder.decode(ReplayResp.self, from: Data(outBuf[0..<Int(n)]))
}}

func runPhase(
    chapters: [String],
    moved: [MovedPosition],
    initial: [Passage],
    opCount: Int,
    madeCounter: inout UInt64,
    mismatches: inout Int,
    totalOps: inout Int,
    seqIndex: Int,
    phaseName: String
) -> [Passage] {{
    let rendered = renderViaBlood(chapters)
    let u16Units = Array(rendered.text.string.utf16)
    let u16Len = u16Units.count
    // Valid UTF-16 scalar boundaries (never splitting a surrogate pair, as TextKit guarantees).
    var boundaries: [Int] = [0]
    var bi = 0
    while bi < u16Len {{
        let cu = u16Units[bi]
        bi += (cu >= 0xD800 && cu <= 0xDBFF && bi + 1 < u16Len) ? 2 : 1
        boundaries.append(bi)
    }}
    func snapDown(_ x: Int) -> Int {{
        if x <= 0 {{ return 0 }}
        if x >= u16Len {{ return u16Len }}
        let cu = u16Units[x]
        return (cu >= 0xDC00 && cu <= 0xDFFF) ? x - 1 : x
    }}
    func snapUp(_ x: Int) -> Int {{
        if x <= 0 {{ return 0 }}
        if x >= u16Len {{ return u16Len }}
        let cu = u16Units[x]
        return (cu >= 0xDC00 && cu <= 0xDFFF) ? x + 1 : x
    }}
    let shelf = Shelf()
    shelf.reset(initial, moved: moved)
    let model = ReaderModel(rendered: rendered, shelf: shelf)

    var ops: [OpSpec] = []
    var swiftResults: [(Bool, [Passage])] = []
    var history: [Passage] = initial

    for _ in 0..<opCount {{
        madeCounter += 1
        let made = madeCounter
        let mode = randInt(10)
        if mode == 0 && !history.isEmpty {{
            // Explicit removal: half live, half stale (already deleted or altered made).
            var target = history[randInt(history.count)]
            if randInt(2) == 0 {{ target.made &+= 777 }}
            let bStart = boundaries.count > 1 ? randInt(boundaries.count - 1) : 0
            let loc = boundaries[bStart]
            let bEnd = boundaries.count > bStart + 1 ? bStart + 1 + randInt(min(8, boundaries.count - 1 - bStart)) : bStart
            let len = boundaries[bEnd] - loc
            shelf.lastChanged = false
            if len > 0 {{ model.remove(target) }}
            ops.append(OpSpec(kind: "remove", loc: loc, len: len, made: made, target: target))
            swiftResults.append((shelf.lastChanged, shelf.highlights("book")))
        }} else {{
            var loc = 0
            var len = 0
            if boundaries.count > 1 {{
                if mode == 1, let cur = shelf.highlights("book").first, let r = rendered.range(of: cur, from: nil), r.length > 0 {{
                    // Target exact interior or touching edge of an existing highlight.
                    let sub = randInt(4)
                    if sub == 0 {{ // inside -> remove
                        let d = randInt(r.length)
                        let s = snapDown(r.location + d)
                        let e = min(NSMaxRange(r), max(s + 1, snapUp(s + 1 + randInt(max(1, NSMaxRange(r) - s)))))
                        loc = max(r.location, s)
                        len = max(0, snapDown(e) - loc)
                        if len == 0 {{ loc = r.location; len = r.length }}
                    }} else if sub == 1 && r.location > 0 {{ // left-touching
                        let s = snapDown(max(0, r.location - (1 + randInt(min(8, r.location)))))
                        loc = s
                        len = r.location - s
                    }} else if sub == 2 && NSMaxRange(r) < u16Len {{ // right-touching
                        loc = NSMaxRange(r)
                        let e = snapUp(min(u16Len, loc + 1 + randInt(min(8, u16Len - loc))))
                        len = e - loc
                    }} else {{ // overlapping
                        let s = snapDown(max(0, r.location - randInt(3)))
                        let e = snapUp(min(u16Len, s + 1 + randInt(min(r.length + 6, u16Len - s))))
                        loc = s
                        len = e - s
                    }}
                }} else if mode == 9 {{
                    // Occasional empty selection.
                    loc = boundaries[randInt(boundaries.count - 1)]
                    len = 0
                }} else {{
                    let bStart = randInt(boundaries.count - 1)
                    let bEnd = bStart + 1 + randInt(min(24, boundaries.count - 1 - bStart))
                    loc = boundaries[bStart]
                    len = boundaries[bEnd] - loc
                }}
            }}
            model.selection = NSRange(location: loc, length: len)
            model.nextMade = made
            shelf.lastChanged = false
            model.toggleHighlight()
            let after = shelf.highlights("book")
            for p in after where !history.contains(p) {{ history.append(p) }}
            ops.append(OpSpec(kind: "toggle", loc: loc, len: len, made: made, target: nil))
            swiftResults.append((shelf.lastChanged, after))
        }}
    }}

    let req = ReplayReq(
        chapters: chapters,
        moved: moved.map {{ [Double($0.chapter), Double($0.fraction)] }},
        highlights: initial,
        ops: ops
    )
    let blood = replayViaBlood(req)
    precondition(blood.steps.count == swiftResults.count)
    for (i, step) in blood.steps.enumerated() {{
        totalOps += 1
        let (swChanged, swList) = swiftResults[i]
        if step.changed != swChanged || step.highlights != swList {{
            mismatches += 1
            if mismatches <= 5 {{
                fputs("MISMATCH seq=\\(seqIndex) phase=\\(phaseName) op=\\(i) opSpec=\\(ops[i])\\n", stderr)
                fputs("  swift changed=\\(swChanged) list=\\(swList)\\n", stderr)
                fputs("  blood changed=\\(step.changed) list=\\(step.highlights)\\n", stderr)
            }}
        }}
    }}
    return shelf.highlights("book")
}}

let args = CommandLine.arguments
if args.count > 1, let s = UInt64(args[1]) {{ rngState = s }}
let seedUsed = rngState
let seqCount = args.count > 2 ? (Int(args[2]) ?? 10000) : 10000

var mismatches = 0
var totalOps = 0
var movedTransitions = 0
var madeCounter: UInt64 = 0

for seq in 0..<seqCount {{
    let nCh = 1 + randInt(3)
    let chapters = (0..<nCh).map {{ _ in randomChapter() }}
    let afterFirst = runPhase(
        chapters: chapters,
        moved: [],
        initial: [],
        opCount: 6 + randInt(5),
        madeCounter: &madeCounter,
        mismatches: &mismatches,
        totalOps: &totalOps,
        seqIndex: seq,
        phaseName: "initial"
    )
    // Move chapters (merge or split + reorder) and carry highlights across the migration.
    let movedChapters: [String]
    var movedMap: [MovedPosition] = []
    if chapters.count >= 2 && randInt(2) == 0 {{
        // Merge all chapters into one, recording approximate moved fractions for each old chapter.
        let merged = chapters.joined(separator: "\\n\\n")
        movedChapters = [merged]
        var acc = 0
        let totalBytes = max(merged.utf8.count, 1)
        for ch in chapters {{
            movedMap.append(MovedPosition(chapter: 0, fraction: Float(acc) / Float(totalBytes)))
            acc += ch.utf8.count + 2
        }}
    }} else {{
        // Split / insert an extra chapter before or after and shift chapter indices.
        let prefix = randomChapter()
        movedChapters = [prefix] + chapters
        for i in 0..<chapters.count {{
            movedMap.append(MovedPosition(chapter: UInt32(i + 1), fraction: Float(randInt(5)) * 0.1))
        }}
    }}
    movedTransitions += 1
    _ = runPhase(
        chapters: movedChapters,
        moved: movedMap,
        initial: afterFirst,
        opCount: 4 + randInt(4),
        madeCounter: &madeCounter,
        mismatches: &mismatches,
        totalOps: &totalOps,
        seqIndex: seq,
        phaseName: "moved"
    )
}}

print("Highlight comparison: seed=\\(seedUsed) sequences=\\(seqCount) moved_transitions=\\(movedTransitions) ops=\\(totalOps) mismatches=\\(mismatches)")
exit(mismatches == 0 ? 0 : 1)
"""
Path(sys.argv[1]).write_text(out)
PY

swiftc -O "$dir/main.swift" -L"$dir" -lreader -Xlinker -rpath -Xlinker "$dir" -o "$dir/compare"
timeout 120 "$dir/compare" "$seed" "$sequences"
