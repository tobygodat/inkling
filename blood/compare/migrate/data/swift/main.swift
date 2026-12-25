// The Swift app's own stores on a data folder: `run DIR OPS` does what the file OPS lists,
// `dump DIR` prints every stored field.
import Foundation

struct NarrationPhrase { let speaker: String?; let pace: Float; let gainDb: Float }
enum NarrationEngine { static let packID = "pack" }

func decode<T: Decodable>(_ type: T.Type, _ value: Any?) throws -> T {
    try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value ?? NSNull(), options: .fragmentsAllowed))
}
func plain(_ value: some Encodable) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: .fragmentsAllowed)
}

let budget = { @Sendable (_: URL) -> Int64? in .max }

func step(_ dir: URL, _ op: [String: Any]) async throws {
    let text = { (key: String) in op[key] as? String ?? "" }
    let number = { (key: String) in (op[key] as? NSNumber)?.doubleValue ?? 0 }
    let voices = dir.appending(path: "InklingVoices/preferences/narration.json")
    func voice(_ change: (inout NarrationPreferences) throws -> Void) throws {
        var saved = try NarrationPreferences.read(from: voices)
        try change(&saved)
        try saved.save(to: voices)
    }
    func sources(_ change: (inout SourceCatalog) throws -> Void) throws {
        var catalog = try SourceCatalog.load(at: dir)
        try change(&catalog)
        try catalog.save(at: dir)
    }
    func reading(_ change: (inout ReadingHistory, Calendar) -> Void) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: text("zone"))!
        var history = try ReadingHistory.load(from: dir)
        change(&history, calendar)
        try history.save(to: dir)
    }
    func entry() throws -> SourceEntry {
        let e = op["entry"] as! [String: Any]
        var entry = SourceEntry(id: e["id"] as! String, title: e["title"] as! String, url: (e["url"] as? String).flatMap(URL.init(string:)),
                                format: .init(rawValue: e["format"] as! String)!, author: e["author"] as? String,
                                collection: e["collection"] as? String, tags: e["tags"] as! [String],
                                progress: (e["progress"] as? NSNumber)?.doubleValue, highlights: try decode([SourceMark].self, e["highlights"]))
        entry.channel = (e["channel"] as? String).flatMap(SourceChannel.init(rawValue:))
        return entry
    }
    let store = BookRenderStore(directory: dir.appending(path: "InklingBookAudio/v1"), reserve: 0, freeSpace: budget)
    switch text("op") {
    case "catalog": try decode(SourceCatalog.self, op["value"]).save(at: dir)
    case "connect":
        try sources { $0.connections.append(SourceConnection(kind: try decode(SourceKind.self, op["kind"]), name: text("name"), address: op["address"] as? String)) }
    case "default": try sources { $0.defaults[text("kind")] = try decode(SourceDestination.self, op["destination"]) }
    case "configure":
        try sources { c in
            guard let at = c.connections.firstIndex(where: { $0.id == text("id") }) else { return }
            c.connections[at].destination = try decode(SourceDestination.self, op["destination"])
            c.connections[at].automatic = op["automatic"] as! Bool
            c.connections[at].sendProgress = op["progress"] as! Bool
        }
    case "import":
        try sources { c in
            guard let from = c.connections.first(where: { $0.id == text("id") }) else { return }
            let entry = try entry()
            c.record(.init(id: text("item"), added: op["added"] as! Bool, progress: Float(number("at"))), entry: entry, from: from)
            c.collect(entry, from: from)
        }
    case "read-time":
        let start = ContinuousClock.now
        try reading { history, calendar in
            var session = ReadingSession(item: text("item"), now: start)
            session.record(in: &history, now: start + .milliseconds(Int(number("ms"))), date: Date(timeIntervalSince1970: number("date")), calendar: calendar)
        }
    case "finished": try reading { $0.finish(text("item"), on: Date(timeIntervalSince1970: number("date")), calendar: $1) }
    case "voices": try decode(NarrationPreferences.self, op["value"]).save(to: voices)
    case "design": try voice { $0.designs[text("voice")] = try decode(VoiceDesign.self, op["design"]) }
    case "preset": try voice { $0.presets[NarrationPreferences.trim(text("name"))] = try decode(Narrator.self, op["narrator"]) }
    case "unpreset": try voice { $0.presets[text("name")] = nil }
    case "say": try voice { $0.changeReading(op["was"] as? String, to: text("term"), pronounced: text("sound")) }
    case "part":
        try voice { v in
            var cast = v.casts[text("book")] ?? BookCast()
            cast.parts[text("name")] = text("voice") == "narrator" ? .narrator : .voice(NarrationVoice(rawValue: text("voice"))!)
            v.casts[text("book")] = cast
        }
    case "cast": try voice { var cast = $0.casts[text("book")] ?? BookCast(); cast.enabled = op["on"] as! Bool; $0.casts[text("book")] = cast }
    case "record-audio":
        let r = try await store.start(bookID: text("book"), fingerprint: text("fingerprint"), chapterCount: Int(number("chapters")))
        let key = text("key")
        _ = try await store.advance(bookID: r.bookID, run: r.run, chapter: Int(number("chapter")), offset: Int(number("offset")),
                                    chapterFraction: number("fraction"), audio: key.isEmpty ? nil : (key, Data("RIFF \(key)".utf8)))
    case "pause":
        if let r = try await store.all().first(where: { $0.bookID == text("book") }) { _ = try await store.setPhase(.paused, bookID: r.bookID, run: r.run) }
    case "discard": try await store.remove(text("book"))
    default: throw SourceFailure("unknown step \(text("op"))")
    }
}

func dump(_ dir: URL) async throws -> [String: Any] {
    func field(_ read: () throws -> Any) -> Any { (try? read()) ?? "unreadable" }
    var audio: [Any] = []
    let store = BookRenderStore(directory: dir.appending(path: "InklingBookAudio/v1"), reserve: 0, freeSpace: budget)
    for record in try await store.all().sorted(by: { $0.bookID < $1.bookID }) { audio.append(try plain(record)) }
    return [
        "sources": field { try plain(SourceCatalog.load(at: dir)) },
        "reading": field { try plain(ReadingHistory.load(from: dir)) },
        "voices": field { try plain(NarrationPreferences.read(from: dir.appending(path: "InklingVoices/preferences/narration.json"))) },
        "audio": audio,
    ]
}

@main struct Main {
    static func main() async throws {
        let args = CommandLine.arguments
        let dir = URL(filePath: args[2], directoryHint: .isDirectory)
        if args[1] == "dump" {
            FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: await dump(dir), options: .sortedKeys))
            return
        }
        for line in try String(contentsOfFile: args[3], encoding: .utf8).split(separator: "\n") {
            do { try await step(dir, JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]) }
            catch { print("failed \(line.prefix(90)): \(error)") }
        }
    }
}
