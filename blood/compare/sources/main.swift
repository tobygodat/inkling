// Differential comparison driver: original Apple Swift InklingCore vs Blood `sources` staticlib.
import CryptoKit
import Foundation

// MARK: - Deterministic PRNG (SplitMix64)

struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { self.state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
    mutating func int(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
    mutating func pick<T>(_ arr: [T]) -> T { arr[int(arr.count)] }
    mutating func chance(_ num: Int, in den: Int) -> Bool { int(den) < num }
}

// MARK: - Blood C-ABI Wrappers

private func callBlood(_ fn: (UnsafeMutablePointer<UInt8>, Int) -> Int64) -> Data? {
    var cap = 16 * 1024
    while cap <= 32 * 1024 * 1024 {
        var buf = [UInt8](repeating: 0, count: cap)
        let n = buf.withUnsafeMutableBufferPointer { ptr in
            fn(ptr.baseAddress!, ptr.count)
        }
        if n == 0 { return nil }
        if n > 0 { return Data(buf[0..<Int(n)]) }
        let needed = Int(-n)
        cap = max(cap * 2, needed + 64)
    }
    return nil
}

private func withBytes<R>(_ data: Data, _ body: (UnsafePointer<UInt8>, Int) -> R) -> R {
    if data.isEmpty {
        var dummy: UInt8 = 0
        return withUnsafePointer(to: &dummy) { body($0, 0) }
    }
    return data.withUnsafeBytes { raw in
        body(raw.bindMemory(to: UInt8.self).baseAddress!, data.count)
    }
}

func bloodSha256(_ data: Data) -> String {
    let out = withBytes(data) { p, n in
        callBlood { op, on in cmp_sha256(p, n, op, on) }
    }
    return out.map { String(decoding: $0, as: UTF8.self) } ?? ""
}

func bloodSharedArticle(_ s: String) -> String? {
    let d = Data(s.utf8)
    let out = withBytes(d) { p, n in
        callBlood { op, on in cmp_shared_article(p, n, op, on) }
    }
    return out.map { String(decoding: $0, as: UTF8.self) }
}

func bloodSharedArticleFromText(_ s: String) -> String? {
    let d = Data(s.utf8)
    let out = withBytes(d) { p, n in
        callBlood { op, on in cmp_shared_article_from_text(p, n, op, on) }
    }
    return out.map { String(decoding: $0, as: UTF8.self) }
}

func bloodSourceAddressAllowed(_ s: String) -> Bool {
    let d = Data(s.utf8)
    return withBytes(d) { p, n in cmp_source_address_allowed(p, n) } != 0
}

func bloodSourceAddressCleaned(_ s: String) -> String? {
    let d = Data(s.utf8)
    let out = withBytes(d) { p, n in
        callBlood { op, on in cmp_source_address_cleaned(p, n, op, on) }
    }
    return out.map { String(decoding: $0, as: UTF8.self) }
}

struct CmpEntry: Codable, Equatable {
    let id: String
    let title: String
    let url: String?
    let format: String
    let author: String?
    let html: String?
    let collection: String?
    let tags: [String]
    let archived: Bool

    init(from e: SourceEntry) {
        self.id = e.id
        self.title = e.title
        self.url = e.url?.absoluteString
        self.format = e.format.rawValue
        self.author = e.author
        self.html = e.html
        self.collection = e.collection
        self.tags = e.tags
        self.archived = e.archived
    }
}

struct CmpBookmarkResult: Codable, Equatable {
    let ok: Bool
    let err: String?
    let entries: [CmpEntry]?
}

func bloodBookmarkExport(_ data: Data) -> CmpBookmarkResult {
    let out = withBytes(data) { p, n in
        callBlood { op, on in cmp_bookmark_export(p, n, op, on) }
    }
    guard let out, let decoded = try? JSONDecoder().decode(CmpBookmarkResult.self, from: out) else {
        return CmpBookmarkResult(ok: false, err: "decode-fail", entries: nil)
    }
    return decoded
}

func swiftBookmarkExport(_ data: Data) -> CmpBookmarkResult {
    do {
        let entries = try BookmarkExport.parse(data)
        return CmpBookmarkResult(ok: true, err: nil, entries: entries.map(CmpEntry.init))
    } catch BookmarkExport.Error.tooLarge {
        return CmpBookmarkResult(ok: false, err: "tooLarge", entries: nil)
    } catch BookmarkExport.Error.invalidUTF8 {
        return CmpBookmarkResult(ok: false, err: "invalidUTF8", entries: nil)
    } catch {
        return CmpBookmarkResult(ok: false, err: "other", entries: nil)
    }
}

struct CmpFeedResult: Codable, Equatable {
    let ok: Bool
    let name: String?
    let address: String?
    let entries: [CmpEntry]?
}

func bloodFeedParse(url: String, data: Data) -> CmpFeedResult {
    let ud = Data(url.utf8)
    let out = withBytes(ud) { up, un in
        withBytes(data) { dp, dn in
            callBlood { op, on in cmp_feed_parse(up, un, dp, dn, op, on) }
        }
    }
    guard let out, let decoded = try? JSONDecoder().decode(CmpFeedResult.self, from: out) else {
        return CmpFeedResult(ok: false, name: nil, address: nil, entries: nil)
    }
    return decoded
}

func swiftFeedParse(url: URL, data: Data) async -> CmpFeedResult {
    let feed = SubscriptionFeed { req in
        if req.url == url { return data }
        throw SourceFailure("no-discover")
    }
    do {
        let res = try await feed.read(url)
        return CmpFeedResult(ok: true, name: res.name, address: res.address.absoluteString, entries: res.entries.map(CmpEntry.init))
    } catch {
        return CmpFeedResult(ok: false, name: nil, address: nil, entries: nil)
    }
}

func bloodFeedDiscover(base: String, data: Data) -> String? {
    let bd = Data(base.utf8)
    let out = withBytes(bd) { bp, bn in
        withBytes(data) { dp, dn in
            callBlood { op, on in cmp_feed_discover(bp, bn, dp, dn, op, on) }
        }
    }
    return out.map { String(decoding: $0, as: UTF8.self) }
}

func bloodNotionDBID(_ input: String) -> String? {
    let d = Data(input.utf8)
    let out = withBytes(d) { p, n in
        callBlood { op, on in cmp_notion_db_id(p, n, op, on) }
    }
    return out.map { String(decoding: $0, as: UTF8.self) }
}

func bloodISO8601(_ input: String) -> String? {
    let d = Data(input.utf8)
    let out = withBytes(d) { p, n in
        callBlood { op, on in cmp_iso8601_parse(p, n, op, on) }
    }
    return out.map { String(decoding: $0, as: UTF8.self) }
}

struct CmpScopeReq: Encodable {
    struct Ch: Encodable { let loc: Int; let len: Int }
    let text: String
    let kind: String
    let a: Int
    let b: Int
    let chapters: [Ch]
}

struct CmpScopeResp: Decodable, Equatable {
    let sampled: Bool
    let ranges: [[Int]]
}

func bloodReadingScope(text: String, chapters: [NSRange], scope: ReadingScope) -> CmpScopeResp? {
    let kind: String
    let a: Int
    let b: Int
    switch scope {
    case .chapter(let idx): kind = "chapter"; a = idx; b = 0
    case .recap(let before): kind = "recap"; a = before; b = 0
    case .selection(let r): kind = "selection"; a = r.location; b = r.length
    }
    let req = CmpScopeReq(text: text, kind: kind, a: a, b: b,
                          chapters: chapters.map { .init(loc: $0.location, len: $0.length) })
    guard let payload = try? JSONEncoder().encode(req) else { return nil }
    let out = withBytes(payload) { p, n in
        callBlood { op, on in cmp_reading_scope(p, n, op, on) }
    }
    guard let out else { return nil }
    return try? JSONDecoder().decode(CmpScopeResp.self, from: out)
}

func bloodCatalogRoundtrip(_ data: Data) -> Data? {
    withBytes(data) { p, n in callBlood { op, on in cmp_catalog_roundtrip(p, n, op, on) } }
}

func bloodHistoryRoundtrip(_ data: Data) -> Data? {
    withBytes(data) { p, n in callBlood { op, on in cmp_history_roundtrip(p, n, op, on) } }
}

// MARK: - Random Generators

func randomAddress(_ rng: inout SplitMix64) -> String {
    let schemes = ["https", "http", "HTTPS", "HTTP", "ftp", "javascript", "file", "data", "mailto", "inkling", "chrome", "place", ""]
    let publicHosts = ["example.org", "SITE.Example", "sub.domain.co.uk", "a.b.c.io", "read.readwise.io", "www.lesswrong.com", "8.8.8.8", "1.1.1.1", "93.184.216.34", "example.org."]
    let privateHosts = ["127.0.0.1", "127.1", "0177.0.0.1", "0x7f.0.0.1", "10.0.0.1", "10.255.1.2", "172.16.0.1", "172.31.255.254", "172.15.0.1", "172.32.0.1", "192.168.1.1", "169.254.169.254", "100.64.0.1", "100.127.255.255", "100.63.0.1", "0.0.0.0", "224.0.0.1", "255.255.255.255", "localhost", "foo.local", "bar.localhost", "db.internal", "router.home.arpa", "[::1]", "[2001:db8::1]", "singlelabel", "123.456", "a..b", "a%20b.com", ""]
    let ports = ["", ":80", ":443", ":8080", ":0", ":65535", ":70000", ":abc", ":"]
    let paths = ["", "/", "/post", "/a/b/c.html", "/read/me", "/a,b,c", "/path%20space", "/a/../b/./c", "/ bad space", "/file.pdf", "/book.EPUB"]
    let queryParts = ["utm_source=feed", "utm_medium=email", "utm_campaign=fall", "UTM_TERM=abc", "fbclid=123", "gclid=xyz", "mc_eid=e1", "mc_cid=c1", "q=beach", "id=42", "page=2", "a=1", "flag", "x=7"]
    let frags = ["", "#top", "#section-1", "#"]

    let mode = rng.int(10)
    if mode == 0 {
        // Pure random junk
        let chars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789:/?#[]@!$&'()*+,;=-._~% <>\t\n\"")
        let len = rng.int(32)
        return String((0..<len).map { _ in rng.pick(chars) })
    }

    let scheme = rng.chance(7, in: 10) ? rng.pick(["https", "http", "HTTPS", "HTTP"]) : rng.pick(schemes)
    let auth = rng.chance(1, in: 12) ? (rng.chance(1, in: 2) ? "user:pass@" : "user@") : ""
    let host = rng.chance(6, in: 10) ? rng.pick(publicHosts) : rng.pick(privateHosts)
    let port = rng.chance(2, in: 10) ? rng.pick(ports) : ""
    let path = rng.pick(paths)
    var query = ""
    if rng.chance(5, in: 10) {
        let count = rng.int(5)
        let qs = (0..<count).map { _ in rng.pick(queryParts) }
        query = "?" + qs.joined(separator: "&")
    }
    let frag = rng.pick(frags)
    let lead = rng.chance(1, in: 8) ? rng.pick([" ", "\t", "\n"]) : ""
    let trail = rng.chance(1, in: 8) ? rng.pick([" ", "\r\n", "\n"]) : ""
    if scheme.isEmpty {
        return "\(lead)\(host)\(path)\(query)\(frag)\(trail)"
    }
    if scheme == "javascript" || scheme == "mailto" || scheme == "data" {
        return "\(lead)\(scheme):something@example.org\(trail)"
    }
    return "\(lead)\(scheme)://\(auth)\(host)\(port)\(path)\(query)\(frag)\(trail)"
}

func randomBookmarkInput(_ rng: inout SplitMix64) -> Data {
    let urls = [
        "https://EXAMPLE.org/essays/craft#top",
        "https://example.org/done",
        "http://site.example/a?x=1&y=2",
        "https://site.example/first,with,commas",
        "https://duplicate.example/same#1",
        "HTTPS://DUPLICATE.EXAMPLE/same#2",
        "javascript:alert(1)",
        "file:///etc/passwd",
        "https://user:pass@example.org/priv",
        "not-a-url",
        "https://example.org/ space",
        "",
    ]
    let titles = ["Plain Title", "Craft, \"Care\", and Clarity", "Title &amp; &mdash; &#39;s &#x201C;Hi&#x201D;", "Line1\nLine2", "  Spaced   \t  Title  ", "Café 🌊", "", "   "]
    let folders = ["Unread", "Unsorted", "Archive", "Archived", "Read Archive", "Essays", "Reading / Swift", "Reading /   / Deep", "Bookmarks", "Bookmarks Bar", ""]
    let tagSamples = ["", "swift", "swift, Swift, ios", "a|b|c", "[\"json1\", \"json2\"]", "[{\"name\":\"obj1\"},{\"name\":\"obj2\"}]", "[]", "  , , "]

    let kind = rng.int(4)
    let bom = rng.chance(1, in: 6) ? "\u{FEFF}" : ""

    if kind == 0 {
        // CSV / TSV / semicolon
        let delim = rng.pick([",", "\t", ";"])
        let headerChoices = [
            ["URL", "Title", "Folder", "Tags"],
            ["id", "title", "url", "folder", "tags", "created"],
            ["link", "name", "collection", "archived", "status", "labels"],
            ["href", "title"],
            ["url"],
        ]
        let cols = rng.pick(headerChoices)
        var lines = [cols.joined(separator: delim)]
        let rows = 1 + rng.int(6)
        for _ in 0..<rows {
            var row: [String] = []
            for c in cols {
                let raw: String
                switch c.lowercased() {
                case "url", "link", "href": raw = rng.pick(urls)
                case "title", "name": raw = rng.pick(titles)
                case "folder", "collection": raw = rng.pick(folders)
                case "tags", "labels": raw = rng.pick(tagSamples)
                case "archived": raw = rng.pick(["true", "false", "1", "0", "yes", ""])
                case "status": raw = rng.pick(["unread", "archive", "archived", "active", ""])
                default: raw = "1711929600"
                }
                if rng.chance(1, in: 2) || raw.contains(delim) || raw.contains("\n") || raw.contains("\"") {
                    row.append("\"" + raw.replacingOccurrences(of: "\"", with: "\"\"") + "\"")
                } else {
                    row.append(raw)
                }
            }
            if rng.chance(1, in: 10) && row.count > 1 { row.removeLast() }
            lines.append(row.joined(separator: delim))
        }
        let nl = rng.pick(["\n", "\r\n"])
        var text = bom + lines.joined(separator: nl)
        if rng.chance(1, in: 15) { text += "\nhttps://cut.example/a,\"unterminated" }
        return Data(text.utf8)
    } else if kind == 1 {
        // Netscape / Pocket HTML
        var out = bom + (rng.chance(1, in: 2) ? "<!DOCTYPE NETSCAPE-Bookmark-file-1>\n" : "<html><body>\n")
        if rng.chance(1, in: 3) { out += "<!-- <A HREF=\"https://comment.example/x\">No</A> -->\n" }
        if rng.chance(1, in: 3) { out += "<script>var x='<a href=\"https://script.example/x\">No</a>';</script>\n" }
        let depth = rng.int(4)
        for d in 0..<depth {
            let h = rng.pick(["H1", "h2", "H3"])
            let list = rng.pick(["DL", "ol", "ul"])
            out += "<\(h)>\(rng.pick(folders))</\(h)><\(list)>"
            let links = 1 + rng.int(3)
            for _ in 0..<links {
                let href = rng.pick(urls).replacingOccurrences(of: "&", with: "&amp;")
                let title = rng.pick(titles)
                let tags = rng.pick(tagSamples)
                let q = rng.pick(["\"", "'"])
                let tagAttr = tags.isEmpty ? "" : " TAGS=\(q)\(tags)\(q)"
                out += "<DT><A HREF=\(q)\(href)\(q)\(tagAttr)>\(title)\(d == 1 ? "<br>More" : "")</A>"
            }
        }
        for _ in 0..<depth { out += "</DL>" }
        return Data(out.utf8)
    } else if kind == 2 {
        // Plain text URL list
        var lines: [String] = []
        let count = rng.int(7)
        for _ in 0..<count {
            if rng.chance(1, in: 4) { lines.append("# comment line") }
            else if rng.chance(1, in: 5) { lines.append("   ") }
            else { lines.append((rng.chance(1, in: 2) ? "  " : "") + rng.pick(urls)) }
        }
        return Data((bom + lines.joined(separator: rng.pick(["\n", "\r\n"]))).utf8)
    } else {
        // Malformed / edge bytes (including invalid UTF-8)
        if rng.chance(1, in: 5) {
            return Data([0xFF, 0xFE, UInt8(rng.int(256)), 0x41])
        }
        let pool = Array("<>\"'&,;\t\r\n#?=/aAbB123[]{}<!----> \u{00A0}")
        let len = rng.int(60)
        return Data((bom + String((0..<len).map { _ in rng.pick(pool) })).utf8)
    }
}

func xmlEsc(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
        .replacingOccurrences(of: "'", with: "&apos;")
}

func randomFeedInput(_ rng: inout SplitMix64) -> (String, Data) {
    let base = rng.pick(["https://tide.example/feed.xml", "https://blog.example/rss", "https://news.example/atom.xml"])
    let links = [
        "/sea?utm_source=feed",
        "/post/1?id=5&fbclid=abc",
        "https://tide.example/post/2#sec",
        "https://tide.example/feed.xml",
        "http://127.0.0.1/priv",
        "mailto:hi@example.org",
        "relative/article.html",
        "../other/page",
        "javascript:alert(1)",
        "",
    ]
    let titles = ["Old town", "A & B", "Wave 🌊", "  Trimmed  ", ""]
    let authors = ["J. Taylor", "Ada", "O'Brien & Co", ""]
    let bodies = ["<p>Shore.</p>", "Plain text &amp; stuff", "", "Line 1\r\nLine 2"]

    let kind = rng.int(5)
    if kind == 0 || kind == 1 {
        // RSS 2.0
        var xml = rng.chance(1, in: 2) ? "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" : ""
        xml += "<rss version=\"2.0\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:content=\"http://purl.org/rss/1.0/modules/content/\"><channel>"
        let feedTitle = rng.pick(titles)
        if !feedTitle.isEmpty { xml += "<title>\(xmlEsc(feedTitle))</title>" }
        let items = rng.int(5)
        for _ in 0..<items {
            xml += "<item>"
            let t = rng.pick(titles)
            if !t.isEmpty { xml += "<title>\(xmlEsc(t))</title>" }
            let a = rng.pick(authors)
            if !a.isEmpty {
                xml += rng.chance(1, in: 2) ? "<dc:creator>\(xmlEsc(a))</dc:creator>" : "<author>\(xmlEsc(a))</author>"
            }
            let l = rng.pick(links)
            if rng.chance(3, in: 4) { xml += "<link>\(xmlEsc(l))</link>" }
            else if !l.isEmpty { xml += "<guid>\(xmlEsc(l))</guid>" }
            let b = rng.pick(bodies)
            if !b.isEmpty {
                if rng.chance(1, in: 2) { xml += "<description><![CDATA[\(b)]]></description>" }
                else { xml += "<content:encoded>\(xmlEsc(b))</content:encoded>" }
            }
            xml += "</item>"
        }
        xml += "</channel></rss>"
        return (base, Data(xml.utf8))
    } else if kind == 2 {
        // Atom 1.0
        var xml = "<feed xmlns=\"http://www.w3.org/2005/Atom\">"
        let ft = rng.pick(titles)
        if !ft.isEmpty { xml += "<title>\(xmlEsc(ft))</title>" }
        let entries = rng.int(5)
        for _ in 0..<entries {
            xml += "<entry>"
            let l = rng.pick(links)
            if rng.chance(1, in: 3) { xml += "<link href=\"/self\" rel=\"self\"/>" }
            if !l.isEmpty {
                let relAttr = rng.chance(1, in: 2) ? " rel=\"alternate\"" : ""
                xml += "<link href=\"\(xmlEsc(l))\"\(relAttr)/>"
            }
            let a = rng.pick(authors)
            if !a.isEmpty { xml += "<author><name>\(xmlEsc(a))</name></author>" }
            let t = rng.pick(titles)
            if !t.isEmpty { xml += "<title>\(xmlEsc(t))</title>" }
            let b = rng.pick(bodies)
            if !b.isEmpty {
                xml += rng.chance(1, in: 2) ? "<content type=\"html\">\(xmlEsc(b))</content>" : "<summary>\(xmlEsc(b))</summary>"
            }
            xml += "</entry>"
        }
        xml += "</feed>"
        return (base, Data(xml.utf8))
    } else if kind == 3 {
        // RDF / Entity / Deep / Malformed XML
        let sub = rng.int(4)
        if sub == 0 {
            return (base, Data("<!DOCTYPE rss [<!ENTITY x \"boom\">]><rss><channel><item><link>https://a.example/1</link></item></channel></rss>".utf8))
        } else if sub == 1 {
            return (base, Data("<rss><channel><item><title>Unclosed</item></channel></rss>".utf8))
        } else if sub == 2 {
            let depth = 55 + rng.int(15)
            let open = String(repeating: "<a>", count: depth)
            let close = String(repeating: "</a>", count: depth)
            return (base, Data("<rss><channel>\(open)<item><link>https://a.example/d</link></item>\(close)</channel></rss>".utf8))
        } else {
            let l = rng.pick(links)
            return (base, Data("<rdf:RDF><item><title>RDF</title><link>\(xmlEsc(l))</link></item></rdf:RDF>".utf8))
        }
    } else {
        // HTML discovery or non-feed HTML
        let href = rng.pick(links).replacingOccurrences(of: "&", with: "&amp;")
        let rel = rng.pick(["alternate", "stylesheet", "canonical"])
        let type = rng.pick(["application/rss+xml", "application/atom+xml", "text/css"])
        let html = "<html><head><link rel=\"\(rel)\" type=\"\(type)\" href=\"\(href)\"></head><body>Hi</body></html>"
        return (base, Data(html.utf8))
    }
}

// MARK: - Main Driver

@main
struct CompareDriver {
    static func main() async {
        _ = blood_thread_enter()
        defer { blood_thread_leave() }

        var totalChecks = 0
        var totalMismatches = 0
        var rng = SplitMix64(seed: 0x2026_1222_5000_0001)

        func report(_ cat: String, _ checked: Int, _ mismatches: Int, _ examples: [String]) {
            totalChecks += checked
            totalMismatches += mismatches
            print("[\(cat)] checked=\(checked) mismatches=\(mismatches)")
            for ex in examples.prefix(10) {
                print("  MISMATCH: \(ex)")
            }
        }

        // 1. SHA-256 vs CryptoKit (fixtures + 1,000 random)
        do {
            var checked = 0, mm = 0, ex: [String] = []
            let samples: [Data] = [Data(), Data("abc".utf8), Data(repeating: 0x61, count: 55), Data(repeating: 0x61, count: 56), Data(repeating: 0x61, count: 64), Data(repeating: 0x61, count: 128)]
            for s in samples {
                checked += 1
                let sw = SHA256.hash(data: s).map { String(format: "%02x", $0) }.joined()
                let bl = bloodSha256(s)
                if sw != bl { mm += 1; ex.append("len=\(s.count) swift=\(sw) blood=\(bl)") }
            }
            for _ in 0..<1_000 {
                let len = rng.int(300)
                let d = Data((0..<len).map { _ in UInt8(rng.int(256)) })
                checked += 1
                let sw = SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
                let bl = bloodSha256(d)
                if sw != bl { mm += 1; ex.append("rand len=\(len) swift=\(sw) blood=\(bl)") }
            }
            report("sha256", checked, mm, ex)
        }

        // 2. Address / SharedArticle: fixtures + 20,000 random
        do {
            var checked = 0, mm = 0, ex: [String] = []
            let fixtures = [
                "https://SITE.Example/post?q=beach&utm_source=yes&fbclid=x#abc",
                "https://127.0.0.1", "http://10.0.0.1/x", "https://localhost/",
                "https://[::1]/p", "file:///private/tmp", "https://user:secret@a.com",
                "https://127.1/a", "https://example.local", "https://169.254.169.254",
                " https://EXAMPLE.org/read/me?x=7#middle\n", "https://",
                "javascript:alert(1)", "data:text/plain,Hello", "inkling://secret",
                "https://example.org/ article", "https://example.org:443/ok",
                "https://example.org:80/ok", "https://example.org:8080/no",
                "http://8.8.8.8/dns", "http://172.16.0.1/priv", "http://172.32.0.1/pub",
                "http://100.64.0.1/cgnat", "http://100.128.0.1/pub",
            ]
            for input in fixtures {
                checked += 1
                let swClean = SourceAddress.cleaned(input)?.absoluteString
                let blClean = bloodSourceAddressCleaned(input)
                let swShare = SharedArticle(input)?.url.absoluteString
                let blShare = bloodSharedArticle(input)
                if swClean != blClean || swShare != blShare {
                    mm += 1
                    ex.append("fixture \(input.debugDescription): clean(sw=\(String(describing: swClean)) bl=\(String(describing: blClean))) share(sw=\(String(describing: swShare)) bl=\(String(describing: blShare)))")
                }
            }
            for _ in 0..<20_000 {
                let input = randomAddress(&rng)
                checked += 1
                let swClean = SourceAddress.cleaned(input)?.absoluteString
                let blClean = bloodSourceAddressCleaned(input)
                let swShare = SharedArticle(input)?.url.absoluteString
                let blShare = bloodSharedArticle(input)
                if swClean != blClean || swShare != blShare {
                    mm += 1
                    if ex.count < 10 {
                        ex.append("addr \(input.debugDescription): clean(sw=\(String(describing: swClean)) bl=\(String(describing: blClean))) share(sw=\(String(describing: swShare)) bl=\(String(describing: blShare)))")
                    }
                }
            }
            // SharedArticle.fromText fixtures
            let textFixtures = [
                "A good read\nhttps://example.org/read/me?x=7#bottom",
                "https://one.example https://two.example",
                "An article with no URL",
                "Check this out: https://example.org/article.",
                "See (https://example.org/a_(b)) for details!",
            ]
            for t in textFixtures {
                checked += 1
                let sw = SharedArticle.fromText(t)?.url.absoluteString
                let bl = bloodSharedArticleFromText(t)
                if sw != bl { mm += 1; ex.append("fromText \(t.debugDescription): sw=\(String(describing: sw)) bl=\(String(describing: bl))") }
            }
            report("address+shared_article", checked, mm, ex)
        }

        // 3. BookmarkExport: fixtures + 20,000 random
        do {
            var checked = 0, mm = 0, ex: [String] = []
            let fixtures: [Data] = [
                Data(),
                Data("\u{FEFF}   \r\n\t ".utf8),
                Data([0xFF, 0xFE, 0x00, 0x41]),
                Data("\u{FEFF}URL,Title,Selection,Folder,Timestamp,Tags\nhttps://EXAMPLE.org/essays/craft#top,\"Craft, \"\"Care\"\", and Clarity\",\"Line 1\nLine 2\",Unread,1711929600,\"design, writing\"\nhttps://example.org/done,\"Finished Piece\",\"\",Archive,1711929700,history\n".utf8),
                Data("<!DOCTYPE NETSCAPE-Bookmark-file-1><H1>Bookmarks</H1><DL><DT><H3>Design &amp; Craft</H3><DL><DT><A HREF='https://nested.example/two' TAGS='a, b'>Two <b>Bold</b> &mdash; &#x201C;X&#x201D;</A></DL></DL>".utf8),
                Data("# comment\r\n  https://EXAMPLE.org/first,with,commas#frag  \r\nhttp://example.org/second\r\njavascript:alert(1)\r\n".utf8),
            ]
            for f in fixtures {
                checked += 1
                let sw = swiftBookmarkExport(f)
                let bl = bloodBookmarkExport(f)
                if sw != bl { mm += 1; ex.append("fixture len=\(f.count): sw=\(sw) bl=\(bl)") }
            }
            for _ in 0..<20_000 {
                let d = randomBookmarkInput(&rng)
                checked += 1
                let sw = swiftBookmarkExport(d)
                let bl = bloodBookmarkExport(d)
                if sw != bl {
                    mm += 1
                    if ex.count < 10 {
                        let preview = String(decoding: d.prefix(120), as: UTF8.self).debugDescription
                        ex.append("bm \(preview): sw=\(sw) bl=\(bl)")
                    }
                }
            }
            report("bookmark_export", checked, mm, ex)
        }

        // 4. SubscriptionFeed parser + discovery: fixtures + 20,000 random
        do {
            var checked = 0, mm = 0, ex: [String] = []
            let rssFixture = """
                <?xml version="1.0" encoding="UTF-8"?>
                <rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/"><channel><title>A &amp; B</title>
                <item><title>Old town</title><dc:creator>J. Taylor</dc:creator><link>/sea?utm_source=feed</link>
                <description><![CDATA[<p>Shore.</p>]]></description></item>
                <item><title>Duplicate</title><link>https://tide.example/sea</link></item>
                <item><title>Inside</title><link>http://127.0.0.1/index</link></item>
                <item><title>Mail</title><link>mailto:test@example.org</link></item>
                </channel></rss>
                """
            let atomFixture = #"<feed xmlns="http://www.w3.org/2005/Atom"><title>A</title><entry><link href="/self" rel="self"/><link href="/wake" rel="alternate"/><author><name>Ada</name></author><title>Wake</title><content type="html">&lt;p&gt;Well.&lt;/p&gt;</content></entry></feed>"#
            for (u, d) in [("https://tide.example/news", Data(rssFixture.utf8)), ("https://tide.example/news", Data(atomFixture.utf8))] {
                checked += 1
                let sw = await swiftFeedParse(url: URL(string: u)!, data: d)
                let bl = bloodFeedParse(url: u, data: d)
                if sw != bl { mm += 1; ex.append("feed fixture: sw=\(sw) bl=\(bl)") }
            }
            for _ in 0..<20_000 {
                let (u, d) = randomFeedInput(&rng)
                checked += 1
                let url = URL(string: u)!
                let sw = await swiftFeedParse(url: url, data: d)
                let bl = bloodFeedParse(url: u, data: d)
                if sw != bl {
                    mm += 1
                    if ex.count < 10 {
                        let preview = String(decoding: d.prefix(160), as: UTF8.self).debugDescription
                        ex.append("feed \(preview): sw=\(sw) bl=\(bl)")
                    }
                }
            }
            report("subscription_feed", checked, mm, ex)
        }

        // 5. ReadingScope: fixtures + 1,000 random
        do {
            var checked = 0, mm = 0, ex: [String] = []
            let pieces = ["The tide came in slowly. ", "A naïve reader 🌊. ", "Line break\nhere. ", "🌱 Seed ", "Word "]
            for _ in 0..<1_000 {
                let count = 1 + rng.int(120)
                let text = (0..<count).map { _ in rng.pick(pieces) }.joined()
                let ns = text as NSString
                let len = ns.length
                let chCount = 1 + rng.int(3)
                var chapters: [NSRange] = []
                var loc = 0
                for c in 0..<chCount {
                    if loc >= len { break }
                    let rem = len - loc
                    let chLen = (c == chCount - 1) ? rem : max(1, rng.int(rem) + 1)
                    chapters.append(NSRange(location: loc, length: min(chLen, rem)))
                    loc += min(chLen, rem)
                }
                let scope: ReadingScope
                switch rng.int(3) {
                case 0: scope = .chapter(rng.int(chapters.count + 1))
                case 1: scope = .recap(before: rng.int(len + 1))
                default:
                    let sLoc = rng.int(max(1, len))
                    let sLen = rng.int(max(1, len - sLoc + 1))
                    scope = .selection(NSRange(location: sLoc, length: sLen))
                }
                checked += 1
                let sw = scope.excerpts(in: ns, chapters: chapters)
                let swResp = CmpScopeResp(sampled: sw.sampled, ranges: sw.ranges.map { [$0.location, $0.length] })
                let blResp = bloodReadingScope(text: text, chapters: chapters, scope: scope)
                if blResp != swResp {
                    mm += 1
                    if ex.count < 10 {
                        ex.append("scope len=\(len) sw=\(swResp) bl=\(String(describing: blResp))")
                    }
                }
            }
            report("reading_scope", checked, mm, ex)
        }

        // 6. Notion DB ID + ISO8601 + Stored JSON Cross-Compatibility (sources.json & reading-activity.json)
        do {
            var checked = 0, mm = 0, ex: [String] = []
            let dbInputs = [
                "842a0286-cef0-46a8-abba-eac4c8ca644e",
                "842A0286CEF046A8ABBAEAC4C8CA644E",
                "https://www.notion.so/842a0286cef046a8abbaeac4c8ca644e",
                "https://www.notion.so/toby/Reading-List-842a0286cef046a8abbaeac4c8ca644e?v=11111111111111111111111111111111&pvs=4",
                "https://myteam.notion.site/Reading-List-842a0286cef046a8abbaeac4c8ca644e?v=22222222222222222222222222222222",
                "notion://www.notion.so/toby/Reading-842a0286-cef0-46a8-abba-eac4c8ca644e?v=33333333333333333333333333333333",
                "", "   ", "not-a-database-id",
                "https://evil.example/842a0286cef046a8abbaeac4c8ca644e",
                "https://notion.so.evil.example/842a0286cef046a8abbaeac4c8ca644e",
                "https://www.notion.so/workspace/only-view?v=842a0286cef046a8abbaeac4c8ca644e",
                "https://user:pass@www.notion.so/842a0286cef046a8abbaeac4c8ca644e",
            ]
            for inp in dbInputs {
                checked += 1
                let sw = try? NotionSource.parseDatabaseID(inp)
                let bl = bloodNotionDBID(inp)
                if sw != bl { mm += 1; ex.append("notionDB \(inp.debugDescription): sw=\(String(describing: sw)) bl=\(String(describing: bl))") }
            }

            let dateInputs = [
                "2026-06-15T10:18:29.955Z",
                "2026-06-15T10:19:30Z",
                "2026-06-12T00:00:00+02:00",
                "2018-06-16T09:05:30.618751+00:00",
                "2023-09-01T12:00:00-05:00",
                "2024-02-29T23:59:59Z",
                "not-a-date",
                "2026-02-30T00:00:00Z",
            ]
            for dstr in dateInputs {
                checked += 1
                let swDate: Date? = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(dstr))
                    ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds: false).parse(dstr))
                let blStr = bloodISO8601(dstr)
                switch (swDate, blStr) {
                case (nil, nil): break
                case (let d?, let s?):
                    let parts = s.split(separator: ".")
                    let blSecs = Double(parts[0])! + Double(parts[1])! / 1e9
                    if abs(d.timeIntervalSince1970 - blSecs) > 0.001 {
                        mm += 1; ex.append("iso8601 \(dstr): sw=\(d.timeIntervalSince1970) bl=\(blSecs)")
                    }
                default:
                    mm += 1; ex.append("iso8601 \(dstr): sw=\(String(describing: swDate)) bl=\(String(describing: blStr))")
                }
            }

            // Cross-format SourceCatalog sources.json roundtrip: Swift -> Blood -> Swift
            checked += 1
            var cat = SourceCatalog()
            var conn = SourceConnection(kind: .readwise, name: "Reader", destination: .library)
            conn.sendProgress = true
            conn.since = Date(timeIntervalSince1970: 1_710_000_000)
            conn.documents = SourceCheckpoint(next: "cur-1", started: Date(timeIntervalSince1970: 1_710_000_100))
            cat.connections.append(conn)
            let entry = SourceEntry(id: "doc1", title: "Title", url: URL(string: "https://example.org/a"),
                                    collection: "Essays", tags: ["swift"], progress: 0.42,
                                    highlights: [SourceMark(id: "m1", text: "Quote", note: "Note", made: Date(timeIntervalSince1970: 1_710_000_200))])
            cat.record(.init(id: "item1", added: true, progress: 0.42), entry: entry, from: conn)
            cat.collect(entry, from: conn)
            let swCatData = try! JSONEncoder().encode(cat)
            if let blCatData = bloodCatalogRoundtrip(swCatData),
               let back = try? JSONDecoder().decode(SourceCatalog.self, from: blCatData) {
                if back.connections.count != cat.connections.count
                    || back.destinations != cat.destinations
                    || back.notebooks.count != cat.notebooks.count
                    || back.references.count != cat.references.count {
                    mm += 1; ex.append("sources.json roundtrip mismatch")
                }
            } else {
                mm += 1; ex.append("sources.json roundtrip decode failed")
            }

            // Cross-format ReadingHistory reading-activity.json roundtrip: Swift -> Blood -> Swift
            checked += 1
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: "America/Chicago")!
            let night = cal.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 23, minute: 59))!
            let morning = night.addingTimeInterval(600)
            var hist = ReadingHistory()
            let t0 = ContinuousClock.now
            var sess = ReadingSession(item: "book", now: t0)
            sess.record(in: &hist, now: t0 + .seconds(600), date: morning, calendar: cal, interacted: true)
            hist.finish("book", on: morning, calendar: cal)
            let swHistData = try! JSONEncoder().encode(hist)
            if let blHistData = bloodHistoryRoundtrip(swHistData),
               let back = try? JSONDecoder().decode(ReadingHistory.self, from: blHistData) {
                if abs(back.day(night, calendar: cal).seconds - 60) > 0.001
                    || abs(back.day(morning, calendar: cal).seconds - 60) > 0.001
                    || back.day(morning, calendar: cal).finished != ["book"]
                    || back.streak(through: morning, calendar: cal) != 2 {
                    mm += 1; ex.append("reading-activity.json roundtrip mismatch")
                }
            } else {
                mm += 1; ex.append("reading-activity.json roundtrip decode failed")
            }

            report("notion+dates+stored_json", checked, mm, ex)
        }

        print("TOTAL: checked=\(totalChecks) mismatches=\(totalMismatches)")
        exit(totalMismatches == 0 ? 0 : 1)
    }
}
