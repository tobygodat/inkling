import Foundation

public nonisolated struct SubscriptionFeed: Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case curated, frontpage, author, topic, substack, rss
    }

    public struct Result: Sendable {
        public let name: String
        public let address: URL
        public let entries: [SourceEntry]
    }

    private let send: SourceTransport
    public init(send: @escaping SourceTransport) { self.send = send }

    public func resolve(_ input: String, kind: Kind) async throws -> URL {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = URL(string: "https://www.lesswrong.com")!
        let rss = root.appending(path: "feed.xml")
        switch kind {
        case .curated, .frontpage:
            return rss.appending(queryItems: [URLQueryItem(name: "view", value: kind.rawValue)])
        case .rss, .substack:
            var link = value
            if kind == .substack && !value.contains(".") { link += ".substack.com" }
            if !link.contains("://") { link = "https://" + link }
            guard !value.isEmpty, let url = SourceAddress.cleaned(link),
                  var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
                throw SourceFailure("Paste a public site or feed address.")
            }
            if kind == .rss { return url }
            parts.query = nil
            parts.path = "/feed"
            guard let feed = parts.url else { throw SourceFailure("Check the publication address.") }
            return feed
        case .author, .topic:
            let isAuthor = kind == .author
            let problem = SourceFailure(isAuthor ? "Paste a LessWrong author profile." : "Paste a LessWrong topic page.")
            let slug: String
            if value.contains("/") {
                let link = value.contains("://") ? value : "https://" + value
                guard let url = SourceAddress.cleaned(link), ["www.lesswrong.com", "lesswrong.com"].contains(url.host),
                      url.pathComponents.count == 3,
                      (isAuthor ? ["users"] : ["w", "tag"]).contains(url.pathComponents[1]) else { throw problem }
                slug = url.lastPathComponent
            } else {
                slug = value.lowercased().replacingOccurrences(of: " ", with: "-")
            }
            guard !slug.isEmpty, slug.count <= 160, slug.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { throw problem }
            let page = root.appending(path: isAuthor ? "users" : "w").appending(path: slug)
            let data = try await send(URLRequest(url: page))
            let html = String(decoding: data, as: UTF8.self)
            // The advertised RSS URL is for the whole site. Use the matching
            // profile's own ID, never the adjacent userId of a topic's author.
            let id: String
            if let match = html.matches(of: #/"_id"\s*:\s*"([a-zA-Z0-9]{17})"[^{}]{0,512}?"slug"\s*:\s*"([^"]{1,160})"/#)
                .first(where: { $0.2.lowercased() == slug.lowercased() }) {
                id = String(match.1)
            } else {
                throw SourceFailure("Couldn’t find that LessWrong \(isAuthor ? "author" : "topic"). Check the address.")
            }
            let options: [URLQueryItem] = isAuthor ? [.init(name: "userId", value: id)] :
                [.init(name: "view", value: "tagRelevance"), .init(name: "tagId", value: id)]
            return rss.appending(queryItems: options)
        }
    }

    public func read(_ url: URL) async throws -> Result {
        var address = url
        for step in 0...1 {
            guard SourceAddress.allowed(address) else { break }
            var request = URLRequest(url: address)
            request.setValue("application/rss+xml, application/atom+xml, application/xml, text/xml, text/html", forHTTPHeaderField: "Accept")
            let body = try await send(request)
            if let feed = FeedParser.parse(body, url: address) { return feed }
            guard step == 0, let discovered = Self.discover(body, base: address) else { break }
            address = discovered
        }
        throw SourceFailure("No readable RSS or Atom feed was found at this address.")
    }

    private static func discover(_ data: Data, base: URL) -> URL? {
        let head = String(decoding: data.prefix(512 * 1024), as: UTF8.self)
        for tag in head.matches(of: #/(?i)<link\b[^>]{1,4096}>/#) {
            let lower = tag.0.lowercased()
            guard lower.contains("alternate"), lower.contains("rss+xml") || lower.contains("atom+xml"),
                  let attr = tag.0.firstMatch(of: #/(?i)\bhref\s*=\s*["']([^"']+)["']/#),
                  let url = URL(string: String(attr.1).replacingOccurrences(of: "&amp;", with: "&"), relativeTo: base)?.absoluteURL,
                  SourceAddress.allowed(url) else { continue }
            return url
        }
        return nil
    }
}

private nonisolated final class FeedParser: NSObject, XMLParserDelegate {
    let url: URL
    var path: [String] = []
    var valid = false
    var name = ""
    var current: [String: String]?
    var entries: [SourceEntry] = []
    var seen: Set<URL> = []
    var buffer = ""

    init(_ url: URL) { self.url = url }

    static func parse(_ data: Data, url: URL) -> SubscriptionFeed.Result? {
        let prefix = String(decoding: data.prefix(8192), as: UTF8.self).lowercased()
        guard prefix.contains("<rss") || prefix.contains("<feed") || prefix.contains("<rdf:rdf"),
              !prefix.contains("<!entity") else { return nil }
        let feed = FeedParser(url)
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = feed
        guard parser.parse(), feed.valid else { return nil }
        return .init(name: feed.name.isEmpty ? url.host ?? "Feed" : feed.name, address: url, entries: feed.entries)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        let tag = name.lowercased()
        if path.isEmpty { valid = ["rss", "rdf:rdf", "feed"].contains(tag) }
        if path.count > 60 { parser.abortParsing(); return }
        if tag == "entry" || tag == "item" { current = [:] }
        if tag == "link", let link = attributes["href"], ["alternate", nil].contains(attributes["rel"]) {
            current?["link"] = link
        }
        path.append(tag)
        buffer = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { buffer.append(string) }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { buffer.append(String(decoding: data, as: UTF8.self)) }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard let tag = path.popLast() else { return }
        let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        if tag == "item" || tag == "entry" {
            defer { current = nil }
            guard let row = current, let link = row["link"] ?? row["guid"] ?? row["id"],
                  let expanded = URL(string: link, relativeTo: url)?.absoluteString,
                  let article = SourceAddress.cleaned(expanded), article != url, seen.insert(article).inserted else { return }
            let body = row["content:encoded"] ?? row["content"] ?? row["description"] ?? row["summary"]
            entries.append(.init(id: article.absoluteString, title: row["title"] ?? article.host ?? "Article", url: article,
                                 author: row["dc:creator"] ?? row["author"], html: body))
        } else if !value.isEmpty {
            if current == nil, tag == "title", self.name.isEmpty, path.last == "feed" || path.last == "channel" {
                self.name = value
            } else if tag == "name" && path.last == "author" {
                current?["author"] = value
            } else if path.last == "item" || path.last == "entry" {
                current?[tag] = value
            }
        }
    }
}
