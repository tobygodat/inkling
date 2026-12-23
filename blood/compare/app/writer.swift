@_silgen_name("ink_writer_step")
func step(_ start: UInt64, _ length: UInt64, _ bytes: UnsafeRawPointer?, _ count: UInt, _ action: UInt64) -> UInt8
var seed = UInt64(123456)
func pick(_ n: Int) -> Int {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Int(seed >> 32) % n
}
var errors = 0, checks = 0
var counts = [Int](repeating: 0, count: 5)
let pieces = ["\n", "🌊", "a", "한", "e\u{301}", "漢字", "  ", "“quiet”", "👩🏽‍💻", "", "لا", "**desk**", "\r\n"]
for _ in 0..<40 {
    let first = "# A desk\n\nThe light held. 🌊"
    let model = WritingModel(id: "draft", text: first, shelf: Shelf())
    try Data(first.utf8).write(to: blood)
    try Data(first.utf8).write(to: swift)
    var undo: [String] = []
    for _ in 0..<100 {
        let old = model.text
        let a = pick(old.count + 1)
        let b = min(old.count, a + pick(4))
        let span = old.index(old.startIndex, offsetBy: a)..<old.index(old.startIndex, offsetBy: b)
        let action = pick(5)
        counts[action] += 1
        var ns = NSRange(span, in: old)
        var fragment = pieces[pick(pieces.count)]
        if action == 4 {
            ns = NSRange(location: 0, length: old.utf16.count)
            fragment = undo.popLast() ?? old
        }
        let bytes = TextOffsets.utf8Range(for: ns, in: old)
        if action == 1 {
            // Marked text is private to the editor. Compare both files before committing it.
            let result = Data("かん".utf8).withUnsafeBytes { step(UInt64(ns.location), UInt64(ns.length), $0.baseAddress, UInt($0.count), 1) }
            let same = try Data(contentsOf: swift) == Data(contentsOf: blood)
            checks += 1
            if result != 0 || !same { errors += 1 }
            fragment = "漢"
        }
        if action == 2 || action == 3 {
            if action == 2 { undo.append(old) }
            model.applyExternalEdits(action == 2 ? [TextEdit(start: UInt64(bytes.lowerBound), end: UInt64(bytes.upperBound), text: fragment)] : [])
        } else {
            if action != 4 { undo.append(old) }
            model.textDidChange((old as NSString).replacingCharacters(in: ns, with: fragment))
            model.saveNow()
        }
        let result = Data(fragment.utf8).withUnsafeBytes {
            step(UInt64(ns.location), UInt64(ns.length), $0.baseAddress, UInt($0.count), (action == 2 || action == 3) ? UInt64(action) : 0)
        }
        let same = try Data(contentsOf: swift) == Data(contentsOf: blood)
        checks += 1
        if result != 0 || !same { errors += 1 }
    }
}
print("Edit, composition, accept, reject, undo counts \(counts). Disk comparisons \(checks), mismatches \(errors)")
if errors != 0 { exit(1) }

let nativeSeed = seed
var excerptFailures = 0
let longTitle = String(repeating: "a", count: 2045)
let lines = ["", "    ", "### Title", "漢字", "🌊", "\t > **_Words_** -", "e\u{301}", "\u{3000}", "###", "A\0B", "👩🏽‍💻", "no\r\nsplit"]
for i in 0..<1000 {
    var input = (0..<pick(12)).map { _ in lines[pick(lines.count)] }.joined(separator: "\n")
    switch i % 10 {
    case 0: input = longTitle + "🌊\n" + input
    case 1: input = "#\n" + longTitle + "漢字 " + input
    case 2: input = "Title\n" + String(repeating: " ", count: 40000) + input
    default: break
    }
    let expected = extractExcerpt(from: input) ?? ""
    let result = Data(input.utf8).withUnsafeBytes { step(0, 0, $0.baseAddress, UInt($0.count), 10) }
    let got = try Data(contentsOf: dir.appendingPathComponent("excerpt"))
    if result != 0 || got != Data(expected.utf8) {
        if excerptFailures < 3 { print("Excerpt", i, "error", result, "bytes", got.count, "expected", expected.utf8.count) }
        excerptFailures += 1
    }
}
print("Swift Shelf excerpt comparisons 1000, mismatches", excerptFailures)
if excerptFailures != 0 { exit(1) }
seed = nativeSeed
