// Each app writes every setting and shared link, and the other reads it back. The defaults are this
// process's own throwaway domain, removed at the end.
@_silgen_name("ink_names_read") func bloodRead(_ out: UnsafeMutablePointer<UInt8>, _ n: Int) -> Int
@_silgen_name("ink_names_number") func bloodNumber(_ key: UnsafePointer<UInt8>, _ n: Int, _ x: Double)
@_silgen_name("ink_names_string") func bloodString(_ key: UnsafePointer<UInt8>, _ n: Int, _ text: UnsafePointer<UInt8>, _ m: Int)
@_silgen_name("ink_names_queue") func bloodQueue(_ folder: UnsafePointer<UInt8>, _ n: Int, _ link: UnsafePointer<UInt8>, _ m: Int,
                                                 _ out: UnsafeMutablePointer<UInt8>, _ size: Int) -> Int
func number(_ key: String, _ x: Double) { bloodNumber(Array(key.utf8), key.utf8.count, x) }
func string(_ key: String, _ text: String) { bloodString(Array(key.utf8), key.utf8.count, Array(text.utf8), text.utf8.count) }
func answer(_ call: (UnsafeMutablePointer<UInt8>, Int) -> Int) -> String {
    var out = [UInt8](repeating: 0, count: 65536)
    let n = call(&out, out.count)
    return String(decoding: out[..<n], as: UTF8.self)
}

let defaults = UserDefaults.standard
let domain = ProcessInfo.processInfo.processName
precondition(domain.hasPrefix("inkling-names-"), "only a throwaway domain")
let keys = ["appearance", "inkling.readerControls", "inkling.readerMargin", "inkling.matchReadingPaper", "inkling.readerProgress",
            "inkling.tabLabels", "inkling.tabHaptics", "inkling.dailyReadingMinutes", "inkling.narration.rate", "inkling.narration.voice",
            "inkling.tabShortcuts", "inkling.pinnedTabs"]

/// The Swift app's reads, with its own property wrappers, types and defaults.
func swiftRead() -> String {
    @AppStorage("appearance") var appearance = Appearance.system
    @AppStorage("inkling.readerControls") var controls = ReaderControls.automatic
    @AppStorage("inkling.readerMargin") var margin = ReaderMargin.standard
    @AppStorage("inkling.readerProgress") var progress = true
    @AppStorage("inkling.tabLabels") var labels = true
    @AppStorage("inkling.tabHaptics") var haptics = true
    @AppStorage("inkling.dailyReadingMinutes") var goal = 0
    let paper = defaults.bool(forKey: "inkling.matchReadingPaper")
    let speed = defaults.double(forKey: "inkling.narration.rate")
    let rate = (0.75...2).contains(speed) ? speed : 1
    let voice = defaults.string(forKey: "inkling.narration.voice").flatMap(NarrationVoice.init(rawValue:)) ?? .heart
    return "appearance=\(appearance) controls=\(controls) margin=\(margin.rawValue) paper=\(paper) progress=\(progress) labels=\(labels)"
        + " haptics=\(haptics) goal=\(goal) rate=\(Int(rate * 100 + 0.5)) voice=\(voice.rawValue)"
        + " pins=\(Pins.loadPinnedShortcuts().map(\.rawValue).joined(separator: ","))"
}
var checks = 0, bad = 0
func expect(_ what: String, _ a: String, _ b: String) {
    checks += 1
    if a != b { bad += 1; print("MISMATCH \(what)\n  Swift \(a)\n  Blood \(b)") }
}
func agree(_ what: String) {
    CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
    expect(what, swiftRead(), answer(bloodRead))
}
func clear() { keys.forEach(defaults.removeObject(forKey:)) }

clear()
agree("nothing saved")
// Written by Swift, with the types it stores.
for on in [true, false] {
    for key in keys[3...6] { defaults.set(on, forKey: key) }
    agree("Swift switches \(on)")
}
for x in Appearance.allCases { defaults.set(x.rawValue, forKey: keys[0]); agree("Swift \(x)") }
for x in ReaderControls.allCases { defaults.set(x.rawValue, forKey: keys[1]); agree("Swift \(x)") }
for x in ReaderMargin.allCases { defaults.set(x.rawValue, forKey: keys[2]); agree("Swift \(x)") }
for x in [0, 5, 10, 15, 20, 30, 45, 60, 90, 120] { defaults.set(x, forKey: keys[7]); agree("Swift goal \(x)") }
for x in [0.75, 0.8, 1, 1.25, 1.95, 2, 0, 5] { defaults.set(x, forKey: keys[8]); agree("Swift rate \(x)") }
for x in NarrationVoice.allCases.map(\.rawValue) + ["gone"] { defaults.set(x, forKey: keys[9]); agree("Swift voice \(x)") }
for old in [[], ["archive"], ["archive", "appearance", "sources"], ["gone", "highlights", "highlights", "account", "provider"]] {
    defaults.removeObject(forKey: keys[10])
    defaults.set(old, forKey: keys[11])
    agree("old pins \(old)")
    defaults.set(old, forKey: keys[10])
    agree("pins \(old)")
}
// Written by Blood, which stores every number as a double.
clear()
for on in [1.0, 0] {
    for key in keys[3...6] { number(key, on) }
    agree("Blood switches \(on)")
    expect("Blood switches \(on) land", swiftRead().components(separatedBy: "=\(on == 1)").count.description, "5")
}
for x in ["system", "light", "dark"] { string(keys[0], x); agree("Blood \(x)"); expect("lands", swiftRead().contains("appearance=\(x)").description, "true") }
for x in ["automatic", "tap", "visible"] { string(keys[1], x); agree("Blood \(x)"); expect("lands", swiftRead().contains("controls=\(x)").description, "true") }
for x in [16.0, 24, 36] { number(keys[2], x); agree("Blood margin \(x)"); expect("lands", swiftRead().contains("margin=\(Int(x))").description, "true") }
for x in [0.0, 5, 10, 15, 20, 30, 45, 60, 90, 120] { number(keys[7], x); agree("Blood goal \(x)"); expect("lands", swiftRead().contains("goal=\(Int(x)) ").description, "true") }
for i in 15...40 { number(keys[8], Double(i) / 20); agree("Blood rate \(i)") }

// One queue, each app adding a link the other must still find and name the same way.
let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
let queue = SharedArticleQueue(folder: folder)
func bloodLinks(_ link: String = "") -> String {
    answer { bloodQueue(Array(folder.path.utf8), folder.path.utf8.count, Array(link.utf8) + [0], link.utf8.count, $0, $1) }
}
func both(_ link: String, _ who: String) {
    let ours = (try? queue.pending().map(\.url.absoluteString).sorted().joined(separator: "\n")) ?? "unreadable"
    let theirs = bloodLinks()
    expect("\(who) queued \(link)", ours, theirs.split(separator: "\n").sorted().joined(separator: "\n"))
    let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path).count) ?? 0
    expect("\(who) \(link) is found", "\(ours.split(separator: "\n").count)", "\(files)")
    try? FileManager.default.removeItem(at: folder)
}
for link in ["https://example.org/a?x=1#part", "HTTP://EXAMPLE.org", "https://example.org:8080/a%20b/", "https://example.org/caf\u{e9}?q=猫",
             "https://m\u{fc}nchen.example/a", "https://M\u{dc}NCHEN.example/a", "https://猫.example/", "https://xn--mnchen-3ya.example/a",
             "https://mu\u{308}nchen.example/a", "https://mu%CC%88nchen.example/a", "https://cafe\u{301}.example/e%CC%81",
             "https://か\u{3099}.example/", "https://\u{1100}\u{1161}\u{11A8}.example/",
             "https://example.org/a|b[c]?d={e}", "https://example.org/%zz", "http://[::1]:80/a", "https://e%78ample.org/", "https://example.org/?"] {
    let article = SharedArticle(link)
    if let article { try queue.enqueue(article); both(link, "Swift") }
    expect("canonical address \(link)", article?.url.absoluteString ?? "", bloodLinks(link))
    if article != nil || FileManager.default.fileExists(atPath: folder.path) { both(link, "Blood") }
}

let first = SharedArticle("https://münchen.example/a")!
let next = SharedArticle("https://coast.example/tide")!
try queue.enqueue(first)
let broken = folder.appending(path: "damaged.link")
let payload = Data("https://wrong.example/".utf8)
try payload.write(to: broken)
expect("Blood retries a Swift link", first.url.absoluteString, bloodLinks("https://MU\u{308}NCHEN.example/a#part"))
_ = bloodLinks(next.url.absoluteString)
expect("Swift reopens both", try queue.pending().map(\.url.absoluteString).sorted().joined(separator: "\n"),
       [first, next].map(\.url.absoluteString).sorted().joined(separator: "\n"))
try queue.remove(first)
expect("Swift acknowledges one", next.url.absoluteString, bloodLinks())
try queue.remove(next)
expect("no duplicate receipts", try FileManager.default.contentsOfDirectory(atPath: folder.path).joined(), "damaged.link")
let preserved = try Data(contentsOf: broken)
precondition(preserved == payload)
try FileManager.default.removeItem(at: folder)

clear()
defaults.removePersistentDomain(forName: domain)
print("\(checks) checks, \(bad) mismatches")
exit(bad == 0 ? 0 : 1)
