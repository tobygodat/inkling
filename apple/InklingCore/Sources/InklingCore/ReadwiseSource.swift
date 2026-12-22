import Foundation

/// Authenticated, read-only upstream client for Readwise Reader v3 (`/api/v3/list/`) and
/// Readwise highlights export v2 (`/api/v2/export/`).
///
/// Callers own HTTP execution (status handling, rate limits, retries, redirects) via
/// `SourceTransport`, page each endpoint until `SourcePage.next == nil`, and only advance
/// their stored `since` checkpoint after the full paginated run succeeds. Pass `since: nil`
/// for a complete historical backfill.
public nonisolated struct ReadwiseSource: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public enum Error: Swift.Error, LocalizedError, Sendable, Equatable {
        case invalidToken
        case invalidDocumentID
        case invalidResponse(String)
        case missingFileURL(id: String)
        case unsafeFileURL(id: String)

        public var errorDescription: String? {
            switch self {
            case .invalidToken:
                "Readwise access token is missing or invalid."
            case .invalidDocumentID:
                "Readwise document ID is missing or invalid."
            case .invalidResponse(let detail):
                detail
            case .missingFileURL(let id):
                "Readwise did not provide a downloadable file URL for document \(id)."
            case .unsafeFileURL(let id):
                "Readwise returned an unsafe file URL for document \(id)."
            }
        }
    }

    private static let apiHost = "readwise.io"
    private static let readerListPath = "/api/v3/list/"
    private static let highlightsExportPath = "/api/v2/export/"

    private static let queryValueAllowed: CharacterSet = {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=#;/?%")
        return allowed
    }()

    private let token: String
    private let send: SourceTransport

    public init(token: String, send: @escaping SourceTransport) {
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.send = send
    }

    public var description: String { "ReadwiseSource(redacted)" }
    public var debugDescription: String { "ReadwiseSource(redacted)" }

    /// Fetches one page of saved documents from Readwise Reader v3 (`GET /api/v3/list/`).
    ///
    /// Includes all locations (`new`, `later`, `shortlist`, `archive`, `feed`) and all older
    /// saved items when `since` is `nil`, with `withHtmlContent=true`. Child highlight/note
    /// records (`category` of `highlight`/`note` or non-empty `parent_id`) are omitted so they
    /// are never imported as standalone articles.
    ///
    /// Does not pass `withRawSourceUrl=true` eagerly because Reader's signed S3 links expire
    /// after ~1 hour and can lapse across multi-page backfills; resolve PDF/EPUB download URLs
    /// just-in-time via `fileURL(id:)`.
    public func reader(since: Date? = nil, cursor: String? = nil, documentID: String? = nil) async throws -> SourcePage {
        let normalizedCursor = Self.trimmedNonEmpty(cursor)
        var query: [(String, String)] = [("withHtmlContent", "true")]
        if let documentID {
            guard !documentID.isEmpty, Self.isPrintableTokenASCII(documentID) else { throw Error.invalidDocumentID }
            query.append(("id", documentID))
        }
        if let since {
            query.append(("updatedAfter", Self.formatISO8601(since)))
        }
        if let normalizedCursor {
            query.append(("pageCursor", normalizedCursor))
        }

        let request = try makeRequest(path: Self.readerListPath, query: query)
        let data = try await send(request)
        let page = try Self.decodePage(ReaderListResponse.self, from: data, context: "Reader list")
        let next = try Self.validatedNextCursor(page.nextPageCursor?.value, current: normalizedCursor)

        let entries = page.results.compactMap { row -> SourceEntry? in
            guard let doc = row.value else { return nil }
            return Self.mapReaderDocument(doc)
        }
        return SourcePage(entries: entries, next: next)
    }

    /// Resolves a fresh temporary (~1 hour) pre-signed HTTPS source file URL for a single
    /// Reader document (`GET /api/v3/list/?id=<id>&withRawSourceUrl=true`).
    ///
    /// Per Readwise docs, `raw_source_url` is omitted or empty for non-distributable items
    /// (such as previews), in which case this throws `Error.missingFileURL(id:)`.
    /// Callers MUST NOT forward the Readwise `Authorization` header when fetching the returned URL.
    public func fileURL(id: String) async throws -> URL {
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty, Self.isPrintableTokenASCII(trimmedID) else {
            throw Error.invalidDocumentID
        }

        let request = try makeRequest(
            path: Self.readerListPath,
            query: [("id", trimmedID), ("withRawSourceUrl", "true")]
        )
        let data = try await send(request)
        let page = try Self.decodePage(ReaderListResponse.self, from: data, context: "Reader document")

        guard let doc = page.results.compactMap(\.value).first(where: { Self.trimmedNonEmpty($0.id) == trimmedID }) else {
            throw Error.missingFileURL(id: trimmedID)
        }
        guard let raw = Self.trimmedNonEmpty(doc.rawSourceURL) else {
            throw Error.missingFileURL(id: trimmedID)
        }
        guard let url = Self.safeHTTPSURL(raw) else {
            throw Error.unsafeFileURL(id: trimmedID)
        }
        return url
    }

    /// Fetches one page of book-grouped highlights from Readwise v2 (`GET /api/v2/export/`),
    /// including Kindle, Apple Books, Reader, and web sources.
    ///
    /// Books and highlights uploaded by Inkling (`source` / `source_type` of `inkling`) are
    /// excluded to prevent sync feedback loops. When a Reader document ID is present
    /// (`document_id`, or `external_id` / Reader URL for `source == "reader"`), it is used as
    /// `SourceEntry.id`; otherwise Readwise's `user_book_id` is used.
    public func highlights(since: Date? = nil, cursor: String? = nil) async throws -> SourcePage {
        let normalizedCursor = Self.trimmedNonEmpty(cursor)
        var query: [(String, String)] = []
        if let since {
            query.append(("updatedAfter", Self.formatISO8601(since)))
        }
        if let normalizedCursor {
            query.append(("pageCursor", normalizedCursor))
        }

        let request = try makeRequest(path: Self.highlightsExportPath, query: query)
        let data = try await send(request)
        let page = try Self.decodePage(ExportResponse.self, from: data, context: "highlights export")
        let next = try Self.validatedNextCursor(page.nextPageCursor?.value, current: normalizedCursor)

        let entries = page.results.compactMap { row -> SourceEntry? in
            guard let book = row.value else { return nil }
            return Self.mapExportBook(book)
        }
        return SourcePage(entries: entries, next: next)
    }

    // MARK: - Requests & Validation

    private func makeRequest(path: String, query: [(String, String)]) throws -> URLRequest {
        guard !token.isEmpty, Self.isPrintableTokenASCII(token) else {
            throw Error.invalidToken
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = Self.apiHost
        components.path = path
        if !query.isEmpty {
            components.percentEncodedQueryItems = try query.map { name, value in
                guard let encodedName = name.addingPercentEncoding(withAllowedCharacters: Self.queryValueAllowed),
                      let encodedValue = value.addingPercentEncoding(withAllowedCharacters: Self.queryValueAllowed) else {
                    throw Error.invalidResponse("Could not encode Readwise query parameters.")
                }
                return URLQueryItem(name: encodedName, value: encodedValue)
            }
        }

        guard let url = components.url,
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == Self.apiHost,
              url.user == nil,
              url.password == nil else {
            throw Error.invalidResponse("Could not construct a valid Readwise API URL.")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private static func decodePage<T: Decodable>(_ type: T.Type, from data: Data, context: String) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw Error.invalidResponse("Readwise \(context) response could not be decoded.")
        }
    }

    private static func validatedNextCursor(_ raw: String?, current: String?) throws -> String? {
        guard let next = trimmedNonEmpty(raw) else { return nil }
        if let current, next == current {
            throw Error.invalidResponse("Readwise pagination cursor repeated without advancing.")
        }
        return next
    }

    private static func isPrintableTokenASCII(_ value: String) -> Bool {
        value.unicodeScalars.allSatisfy { $0.value > 0x20 && $0.value < 0x7F }
    }

    private static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func safeWebURL(_ raw: String?) -> URL? {
        safeURL(raw, allowedSchemes: ["http", "https"])
    }

    private static func safeHTTPSURL(_ raw: String?) -> URL? {
        safeURL(raw, allowedSchemes: ["https"])
    }

    private static func safeURL(_ raw: String?, allowedSchemes: Set<String>) -> URL? {
        guard let link = trimmedNonEmpty(raw),
              !link.contains(where: \.isWhitespace),
              link.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }),
              var parts = URLComponents(string: link),
              let scheme = parts.scheme?.lowercased(),
              allowedSchemes.contains(scheme),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil else {
            return nil
        }
        parts.scheme = scheme
        parts.host = host.lowercased()
        return parts.url
    }

    private static func formatISO8601(_ date: Date) -> String {
        // Floor to whole seconds so incremental syncs never skip records updated within the same second.
        let floored = Date(timeIntervalSince1970: floor(date.timeIntervalSince1970))
        return floored.formatted(Date.ISO8601FormatStyle(timeZone: .gmt))
    }

    private static func parseISO8601(_ raw: String?) -> Date? {
        guard let value = trimmedNonEmpty(raw) else { return nil }
        if let date = try? Date(
            value,
            strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .colon)
        ) {
            return date
        }
        if let date = try? Date(value, strategy: .iso8601) {
            return date
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }

    // MARK: - Reader v3 Mapping

    private static func mapReaderDocument(_ doc: ReaderDocument) -> SourceEntry? {
        guard let id = trimmedNonEmpty(doc.id) else { return nil }
        if doc.isDeleted == true { return nil }

        let category = trimmedNonEmpty(doc.category)?.lowercased()
        if category == "highlight" || category == "note" { return nil }
        if trimmedNonEmpty(doc.parentID) != nil { return nil }

        let format: SourceEntry.Format = switch category {
        case "pdf": .pdf
        case "epub": .epub
        default: .article
        }

        let title = trimmedNonEmpty(doc.title) ?? "Untitled"
        var url = safeWebURL(doc.sourceURL) ?? safeWebURL(doc.url)
        let author = trimmedNonEmpty(doc.author)
        let html: String? = if let rawHTML = doc.htmlContent,
            !rawHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawHTML
        } else {
            nil
        }
        if url == nil, html != nil, id.count <= 256,
           id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) {
            url = URL(string: "https://read.readwise.io/read/\(id)")
        }
        let fileURL: URL? = (format == .pdf || format == .epub) ? safeHTTPSURL(doc.rawSourceURL) : nil
        let location = trimmedNonEmpty(doc.location)?.lowercased()
        let archived = location == "archive"
        let progress: Double? = if let rawProgress = doc.readingProgress, rawProgress.isFinite {
            min(max(rawProgress, 0), 1)
        } else {
            nil
        }

        var entry = SourceEntry(
            id: id,
            title: title,
            url: url,
            format: format,
            author: author,
            html: html,
            fileURL: fileURL,
            collection: location,
            tags: doc.tags?.names ?? [],
            archived: archived,
            progress: progress,
            highlights: []
        )
        if category == "email" { entry.channel = .newsletter }
        else if category == "rss" || location == "feed" { entry.channel = .feed }
        return entry
    }

    // MARK: - Highlights v2 Mapping

    private static func isInklingOrigin(_ raw: String?) -> Bool {
        guard let normalized = trimmedNonEmpty(raw)?.lowercased() else { return false }
        return normalized == "inkling" || normalized.hasPrefix("inkling_") || normalized.hasPrefix("inkling-")
    }

    private static func readerDocumentID(from url: URL?) -> String? {
        guard let url,
              url.host?.lowercased() == "read.readwise.io" else {
            return nil
        }
        let segments = url.pathComponents.filter { $0 != "/" }
        guard segments.count >= 2, segments[0].lowercased() == "read" else { return nil }
        let candidate = segments[1]
        return isPrintableTokenASCII(candidate) ? candidate : nil
    }

    private static func mapExportBook(_ book: ExportBook) -> SourceEntry? {
        if book.isDeleted == true { return nil }
        if isInklingOrigin(book.source) || isInklingOrigin(book.sourceType) { return nil }

        let normalizedSource = trimmedNonEmpty(book.source)?.lowercased()
        let sourceURL = safeWebURL(book.sourceURL)
        let uniqueURL = safeWebURL(book.uniqueURL)
        let readwiseURL = safeWebURL(book.readwiseURL)

        let readerDocID: String? = if let docID = trimmedNonEmpty(book.documentID) {
            docID
        } else if normalizedSource == "reader" {
            trimmedNonEmpty(book.externalID) ?? readerDocumentID(from: uniqueURL) ?? readerDocumentID(from: sourceURL)
        } else {
            nil
        }

        guard let entryID = readerDocID ?? trimmedNonEmpty(book.userBookID?.value) else {
            return nil
        }

        var seenHighlightIDs = Set<String>()
        var marks: [SourceMark] = []
        for row in book.highlights ?? [] {
            guard let item = row.value else { continue }
            if item.isDeleted == true { continue }
            if isInklingOrigin(item.source) || isInklingOrigin(item.sourceType) { continue }
            guard let markID = trimmedNonEmpty(item.id?.value),
                  let text = trimmedNonEmpty(item.text),
                  seenHighlightIDs.insert(markID).inserted else {
                continue
            }
            let made = parseISO8601(item.highlightedAt)
                ?? parseISO8601(item.createdAt)
                ?? parseISO8601(item.updatedAt)
            marks.append(SourceMark(id: markID, text: text, note: trimmedNonEmpty(item.note), made: made))
        }
        guard !marks.isEmpty else { return nil }

        let fallbackReaderURL: URL? = if normalizedSource == "reader", let readerDocID,
            isPrintableTokenASCII(readerDocID) {
            safeHTTPSURL("https://read.readwise.io/read/\(readerDocID)")
        } else {
            nil
        }

        let url = sourceURL ?? uniqueURL ?? readwiseURL ?? fallbackReaderURL
        let title = trimmedNonEmpty(book.title) ?? trimmedNonEmpty(book.readableTitle) ?? "Untitled"
        let collection = trimmedNonEmpty(book.category)?.lowercased() ?? normalizedSource
        let tags = Self.deduplicatePreservingOrder(book.bookTags?.names ?? [])

        return SourceEntry(
            id: entryID,
            title: title,
            url: url,
            format: .highlights,
            author: trimmedNonEmpty(book.author),
            html: nil,
            fileURL: nil,
            collection: collection,
            tags: tags,
            archived: false,
            progress: nil,
            highlights: marks
        )
    }

    private static func deduplicatePreservingOrder(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in values {
            guard let trimmed = trimmedNonEmpty(value), seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }
}

// MARK: - Wire Models

private nonisolated struct LossyRow<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.value = try? container.decode(T.self)
    }
}

private nonisolated struct FlexibleString: Decodable {
    let value: String

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) {
            self.value = string
        } else if let int = try? container.decode(Int64.self) {
            self.value = String(int)
        } else {
            throw DecodingError.typeMismatch(
                String.self,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Expected string or integer.")
            )
        }
    }
}

private nonisolated struct FlexibleTags: Decodable {
    let names: [String]

    private struct TagObject: Decodable {
        let name: String?
    }

    private struct TagElement: Decodable {
        let name: String?

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let string = try? container.decode(String.self) {
                self.name = string
            } else if let object = try? container.decode(TagObject.self) {
                self.name = object.name
            } else {
                self.name = nil
            }
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let dict = try? container.decode([String: TagObject?].self) {
            var seen = Set<String>()
            var resolved: [String] = []
            for (key, value) in dict {
                let raw = value?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
                let fallback = key.trimmingCharacters(in: .whitespacesAndNewlines)
                let chosen = (raw?.isEmpty == false) ? raw! : fallback
                if !chosen.isEmpty, seen.insert(chosen).inserted {
                    resolved.append(chosen)
                }
            }
            self.names = resolved.sorted()
        } else if let list = try? container.decode([TagElement].self) {
            var seen = Set<String>()
            var resolved: [String] = []
            for item in list {
                if let trimmed = item.name?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !trimmed.isEmpty,
                   seen.insert(trimmed).inserted {
                    resolved.append(trimmed)
                }
            }
            self.names = resolved
        } else {
            self.names = []
        }
    }
}

private nonisolated struct ReaderListResponse: Decodable {
    let nextPageCursor: FlexibleString?
    let results: [LossyRow<ReaderDocument>]
}

private nonisolated struct ReaderDocument: Decodable {
    let id: String?
    let url: String?
    let sourceURL: String?
    let rawSourceURL: String?
    let title: String?
    let author: String?
    let category: String?
    let location: String?
    let parentID: String?
    let readingProgress: Double?
    let htmlContent: String?
    let tags: FlexibleTags?
    let isDeleted: Bool?

    enum CodingKeys: String, CodingKey {
        case id
        case url
        case sourceURL = "source_url"
        case rawSourceURL = "raw_source_url"
        case title
        case author
        case category
        case location
        case parentID = "parent_id"
        case readingProgress = "reading_progress"
        case htmlContent = "html_content"
        case tags
        case isDeleted = "is_deleted"
    }
}

private nonisolated struct ExportResponse: Decodable {
    let nextPageCursor: FlexibleString?
    let results: [LossyRow<ExportBook>]
}

private nonisolated struct ExportBook: Decodable {
    let userBookID: FlexibleString?
    let documentID: String?
    let externalID: String?
    let title: String?
    let readableTitle: String?
    let author: String?
    let source: String?
    let sourceType: String?
    let category: String?
    let sourceURL: String?
    let uniqueURL: String?
    let readwiseURL: String?
    let bookTags: FlexibleTags?
    let isDeleted: Bool?
    let highlights: [LossyRow<ExportHighlight>]?

    enum CodingKeys: String, CodingKey {
        case userBookID = "user_book_id"
        case documentID = "document_id"
        case externalID = "external_id"
        case title
        case readableTitle = "readable_title"
        case author
        case source
        case sourceType = "source_type"
        case category
        case sourceURL = "source_url"
        case uniqueURL = "unique_url"
        case readwiseURL = "readwise_url"
        case bookTags = "book_tags"
        case isDeleted = "is_deleted"
        case highlights
    }
}

private nonisolated struct ExportHighlight: Decodable {
    let id: FlexibleString?
    let text: String?
    let note: String?
    let highlightedAt: String?
    let createdAt: String?
    let updatedAt: String?
    let source: String?
    let sourceType: String?
    let isDeleted: Bool?

    enum CodingKeys: String, CodingKey {
        case id
        case text
        case note
        case highlightedAt = "highlighted_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case source
        case sourceType = "source_type"
        case isDeleted = "is_deleted"
    }
}
