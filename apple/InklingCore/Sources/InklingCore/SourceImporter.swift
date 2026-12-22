import Foundation

/// Older saves used the entire address as their identifier. Look up those
/// original IDs without moving any files or disturbing highlight anchors.
private actor OlderArticleLinks {
    private var indexed: Set<String>
    private var aliases = [URL: String]()
    private var ready = false

    init(indexed: Set<String>) { self.indexed = indexed }

    func match(_ url: URL, in library: Library) throws -> SourceLibrary.Imported? {
        if !ready {
            for item in library.items() where item.kind == .article && !indexed.contains(item.id) {
                try Task.checkCancellation()
                guard let original = try? library.book(id: item.id).source?.url,
                      let key = SourceAddress.cleaned(original), key.absoluteString != original,
                      aliases[key] == nil else { continue }
                aliases[key] = item.id
            }
            indexed.removeAll()
            ready = true
        }
        guard let id = aliases[url], let item = library.existingItem(id: id) else { return nil }
        return .init(id: id, added: false, progress: item.progress)
    }
}

public nonisolated struct SourceImporter: Sendable {
    public let store: SourceLibrary
    private let send: SourceTransport
    private let pictures: any Fetcher
    private let older: OlderArticleLinks

    public init(library: Library, send: @escaping SourceTransport, pictures: any Fetcher, indexed: Set<String> = []) {
        self.store = SourceLibrary(library: library)
        self.send = send
        self.pictures = pictures
        self.older = OlderArticleLinks(indexed: indexed)
    }

    public func subscription(_ address: String, kind: SubscriptionFeed.Kind) async throws -> SubscriptionFeed.Result {
        let feeds = SubscriptionFeed(send: send)
        let url = try await feeds.resolve(address, kind: kind)
        return try await feeds.read(url)
    }

    public func page(for connection: SourceConnection, token: String, marks: Bool = false,
                     cursor: String? = nil) async throws -> SourcePage {
        switch connection.kind {
        case .readwise:
            let reader = ReadwiseSource(token: token, send: send)
            if marks { return try await reader.highlights(since: connection.marksSince, cursor: cursor ?? connection.highlights?.cursor) }
            return try await reader.reader(since: connection.since, cursor: cursor ?? connection.documents?.cursor)
        case .notion:
            return try await NotionSource(token: token, send: send)
                .page(database: connection.address ?? "", since: connection.since, cursor: cursor)
        case .raindrop:
            return try await RaindropSource(token: token, send: send).page(since: connection.since, cursor: cursor)
        case .rss, .substack, .lessWrong:
            guard let raw = connection.address, let url = URL(string: raw) else { throw SourceFailure("Missing feed address.") }
            let feed = try await SubscriptionFeed(send: send).read(url)
            return SourcePage(entries: feed.entries)
        default:
            throw SourceFailure("Choose a file to import.")
        }
    }

    public func push(_ position: Float, id: String, source: SourceConnection, token: String) async throws {
        try await SourceProgress(send: send).push(position, id: id, source: source, token: token)
    }

    public func retryReaderDocument(_ id: String, token: String) async throws -> SourceEntry? {
        try await ReadwiseSource(token: token, send: send).reader(documentID: id).entries.first { $0.id == id }
    }

    @concurrent
    public func bringIn(_ entry: SourceEntry, from source: SourceConnection, token: String,
                        previous: SourceReference?, reading: Bool = false) async throws -> SourceLibrary.Imported {
        try Task.checkCancellation()
        if let previous, let item = store.library.existingItem(id: previous.itemID) {
            var progress = item.progress
            // Don't jump a live reader or replace progress changed locally since the last refresh.
            if !reading, previous.added == true, source.kind == .readwise, let value = entry.progress, value.isFinite,
               abs(progress - previous.progress) < 0.0001, Float(value) > progress + 0.0001 {
                let position = SourceLibrary.position(value, chapters: item.chapters)
                try store.library.setPosition(id: item.id, chapter: position.chapter, fraction: position.fraction)
                progress = Float(value)
            }
            return .init(id: item.id, added: false, progress: progress)
        }
        if entry.format == .pdf || entry.format == .epub {
            let remote: URL
            if source.kind == .readwise {
                remote = try await ReadwiseSource(token: token, send: send).fileURL(id: entry.id)
            } else if let link = entry.fileURL ?? entry.url {
                remote = link
            } else { throw SourceFailure("The original book isn’t available to download.") }
            guard SourceAddress.allowed(remote) else { throw SourceFailure("Invalid file address.") }
            let data = try await send(URLRequest(url: remote))
            try Task.checkCancellation()
            return try saveFile(entry, data: data, source: source)
        }

        guard let raw = entry.url, let url = SourceAddress.cleaned(raw.absoluteString) else {
            throw SourceFailure("No usable link was supplied.")
        }
        if let previous = store.existing(url) ?? store.existing(raw) { return previous }
        if let previous = try await older.match(url, in: store.library) { return previous }
        var article = entry
        if article.html == nil || source.kind.subscription {
            do {
                let data = try await send(URLRequest(url: raw))
                if data.starts(with: Data("%PDF-".utf8)) {
                    article.format = .pdf
                    return try saveFile(article, data: data, source: source)
                } else if data.starts(with: [0x50, 0x4b, 3, 4]), raw.pathExtension.lowercased() == "epub" {
                    article.format = .epub
                    return try saveFile(article, data: data, source: source)
                }
                guard let page = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
                      !page.isEmpty, !page.contains("\u{0}") else { throw SourceFailure("The page couldn’t be read.") }
                article.html = page
            } catch {
                try Task.checkCancellation()
                if entry.html == nil { throw error }
            }
        }
        try Task.checkCancellation()
        do {
            return try store.insert(article, from: source, pictures: pictures)
        } catch {
            if source.kind.subscription, entry.html != nil, article.html != entry.html {
                return try store.insert(entry, from: source, pictures: pictures)
            }
            throw error
        }
    }

    private func saveFile(_ entry: SourceEntry, data: Data, source: SourceConnection) throws -> SourceLibrary.Imported {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            .appendingPathExtension(entry.format == .pdf ? "pdf" : "epub")
        try data.write(to: url, options: .atomic)
        defer { try? FileManager.default.removeItem(at: url) }
        return try store.insert(entry, from: source, pictures: pictures, file: url)
    }
}
