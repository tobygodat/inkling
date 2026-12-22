import Foundation

/// Read-only Notion reading-database client targeting Notion's Data Sources API.
public nonisolated struct NotionSource: Sendable {
    public enum Error: Swift.Error, Sendable, Equatable, LocalizedError {
        case emptyToken
        case invalidDatabase(String)
        case noDataSource(String)
        case invalidCursor(String)
        case invalidResponse(String)

        public var errorDescription: String? {
            switch self {
            case .emptyToken:
                "Notion integration token is empty."
            case .invalidDatabase(let value):
                "Invalid Notion database link or ID: \(value)"
            case .noDataSource(let id):
                "Notion database \(id) contains no queryable data sources."
            case .invalidCursor:
                "Invalid Notion pagination cursor."
            case .invalidResponse(let detail):
                "Unexpected Notion API response: \(detail)"
            }
        }
    }

    public static let apiVersion = "2026-03-11"
    public static let pageSize = 100

    private static let apiHost = "api.notion.com"
    private static let cursorPrefix = "v1:"

    private let token: String
    private let send: SourceTransport

    public init(token: String, send: @escaping SourceTransport) {
        self.token = token
        self.send = send
    }

    public func page(database: String, since: Date? = nil, cursor: String? = nil) async throws -> SourcePage {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else { throw Error.emptyToken }

        let databaseID = try Self.parseDatabaseID(database)
        let state = try await resolvePageState(databaseID: databaseID, cursor: cursor, token: trimmedToken)
        let currentSource = state.sources[state.index]

        var body = QueryRequest(
            pageSize: Self.pageSize,
            startCursor: state.startCursor,
            filter: since.map {
                TimestampFilter(
                    timestamp: "last_edited_time",
                    lastEditedTime: TimestampCondition(onOrAfter: Self.formatISO8601($0))
                )
            },
            sorts: [TimestampSort(timestamp: "last_edited_time", direction: "descending")]
        )
        if body.startCursor?.isEmpty == true {
            body.startCursor = nil
        }

        let payload = try JSONEncoder().encode(body)
        let request = try Self.makeRequest(
            path: "/v1/data_sources/\(currentSource.id)/query",
            method: "POST",
            token: trimmedToken,
            body: payload
        )
        let data = try await send(request)
        let response = try Self.decode(QueryResponse.self, from: data)

        var seenPageIDs: Set<String> = []
        var entries: [SourceEntry] = []
        entries.reserveCapacity(response.results.count)

        for page in response.results {
            guard page.object == nil || page.object == "page" else { continue }
            if page.inTrash == true || page.archived == true { continue }

            let canonicalID = Self.canonicalUUID(from: page.id) ?? page.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !canonicalID.isEmpty, seenPageIDs.insert(canonicalID).inserted else { continue }

            if let since, let edited = Self.pageTimestamp(page), edited < since {
                continue
            }

            guard let entry = Self.extractEntry(
                from: page,
                canonicalID: canonicalID,
                defaultCollection: currentSource.name
            ) else {
                continue
            }
            entries.append(entry)
        }

        let nextCursor: String?
        if response.hasMore, let next = response.nextCursor?.trimmingCharacters(in: .whitespacesAndNewlines), !next.isEmpty {
            nextCursor = try Self.encodeCursor(PageCursor(sources: state.sources, index: state.index, startCursor: next))
        } else if state.index + 1 < state.sources.count {
            nextCursor = try Self.encodeCursor(PageCursor(sources: state.sources, index: state.index + 1, startCursor: nil))
        } else {
            nextCursor = nil
        }

        return SourcePage(entries: entries, next: nextCursor)
    }

    // MARK: - Resolution & Cursor

    private func resolvePageState(databaseID: String, cursor: String?, token: String) async throws -> PageCursor {
        if let cursor {
            if cursor.hasPrefix(Self.cursorPrefix) {
                return try Self.decodeCursor(cursor)
            }
            let rawCursor = cursor.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawCursor.isEmpty else { throw Error.invalidCursor(cursor) }
            let sources = try await resolveDataSources(id: databaseID, token: token)
            return PageCursor(sources: sources, index: 0, startCursor: rawCursor)
        }
        let sources = try await resolveDataSources(id: databaseID, token: token)
        return PageCursor(sources: sources, index: 0, startCursor: nil)
    }

    private func resolveDataSources(id: String, token: String) async throws -> [ResolvedDataSource] {
        let databaseRequest = try Self.makeRequest(path: "/v1/databases/\(id)", method: "GET", token: token)
        do {
            let data = try await send(databaseRequest)
            let database = try Self.decode(DatabaseResponse.self, from: data)
            if database.object == "data_source" {
                let dsID = try Self.validatedUUID(database.id ?? id, context: "data source ID")
                return [ResolvedDataSource(id: dsID, name: Self.plainText(database.title))]
            }
            let fallbackTitle = Self.plainText(database.title)
            guard let refs = database.dataSources, !refs.isEmpty else {
                throw Error.noDataSource(id)
            }
            return try refs.map { ref in
                let dsID = try Self.validatedUUID(ref.id, context: "data source ID")
                let name = Self.trimmedNonEmpty(ref.name) ?? fallbackTitle
                return ResolvedDataSource(id: dsID, name: name)
            }
        } catch let error as Error {
            switch error {
            case .noDataSource, .emptyToken, .invalidDatabase, .invalidCursor:
                throw error
            case .invalidResponse:
                return try await resolveDirectDataSource(id: id, token: token, fallbackError: error)
            }
        } catch {
            if Task.isCancelled || error is CancellationError { throw error }
            return try await resolveDirectDataSource(id: id, token: token, fallbackError: error)
        }
    }

    private func resolveDirectDataSource(
        id: String,
        token: String,
        fallbackError: any Swift.Error
    ) async throws -> [ResolvedDataSource] {
        // A caller may paste a data source ID directly; try retrieving it as a data source
        // before propagating the original database lookup failure.
        do {
            let dsRequest = try Self.makeRequest(path: "/v1/data_sources/\(id)", method: "GET", token: token)
            let data = try await send(dsRequest)
            let dataSource = try Self.decode(DataSourceResponse.self, from: data)
            guard dataSource.object == nil || dataSource.object == "data_source" else {
                throw fallbackError
            }
            let dsID = try Self.validatedUUID(dataSource.id ?? id, context: "data source ID")
            return [ResolvedDataSource(id: dsID, name: Self.plainText(dataSource.title))]
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw fallbackError
        }
    }

    private static func encodeCursor(_ cursor: PageCursor) throws -> String {
        let data = try JSONEncoder().encode(cursor)
        let encoded = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return cursorPrefix + encoded
    }

    private static func decodeCursor(_ value: String) throws -> PageCursor {
        guard value.hasPrefix(cursorPrefix) else { throw Error.invalidCursor(value) }
        var base64 = String(value.dropFirst(cursorPrefix.count))
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder != 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: base64),
              let decoded = try? JSONDecoder().decode(PageCursor.self, from: data),
              !decoded.sources.isEmpty,
              decoded.sources.indices.contains(decoded.index) else {
            throw Error.invalidCursor(value)
        }
        let validatedSources = try decoded.sources.map { source -> ResolvedDataSource in
            guard let id = canonicalUUID(from: source.id) else {
                throw Error.invalidCursor(value)
            }
            return ResolvedDataSource(id: id, name: source.name)
        }
        return PageCursor(sources: validatedSources, index: decoded.index, startCursor: decoded.startCursor)
    }

    // MARK: - Requests & Decoding

    private static func makeRequest(path: String, method: String, token: String, body: Data? = nil) throws -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = apiHost
        components.path = path
        guard let url = components.url,
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == apiHost else {
            throw Error.invalidResponse("Failed to construct Notion API URL.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(apiVersion, forHTTPHeaderField: "Notion-Version")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        if let apiError = try? JSONDecoder().decode(APIErrorEnvelope.self, from: data),
           apiError.object == "error" {
            let detail = trimmedNonEmpty(apiError.message) ?? trimmedNonEmpty(apiError.code) ?? "Notion API error"
            throw Error.invalidResponse(detail)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw Error.invalidResponse(error.localizedDescription)
        }
    }

    // MARK: - Database ID Parsing

    static func parseDatabaseID(_ input: String) throws -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Error.invalidDatabase(input) }

        if let direct = canonicalUUID(from: trimmed) {
            return direct
        }

        let candidateURLString: String
        if trimmed.contains("://") {
            candidateURLString = trimmed
        } else if trimmed.lowercased().hasPrefix("notion.so/") || trimmed.lowercased().hasPrefix("www.notion.so/") {
            candidateURLString = "https://\(trimmed)"
        } else {
            throw Error.invalidDatabase(input)
        }

        guard let components = URLComponents(string: candidateURLString),
              let scheme = components.scheme?.lowercased(), ["https", "http", "notion"].contains(scheme),
              let host = components.host?.lowercased(), isNotionHost(host),
              components.user == nil, components.password == nil else {
            throw Error.invalidDatabase(input)
        }

        // Only inspect path segments so `?v=<view_id>` query parameters are never mistaken for the database ID.
        let segments = components.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
        for segment in segments.reversed() {
            if let uuid = extractUUIDFromPathSegment(segment) {
                return uuid
            }
        }
        throw Error.invalidDatabase(input)
    }

    private static func isNotionHost(_ host: String) -> Bool {
        host == "notion.so"
            || host.hasSuffix(".notion.so")
            || host == "notion.site"
            || host.hasSuffix(".notion.site")
    }

    private static func extractUUIDFromPathSegment(_ segment: String) -> String? {
        if let direct = canonicalUUID(from: segment) {
            return direct
        }
        if segment.count > 36 {
            let suffix36 = String(segment.suffix(36))
            let beforeIndex = segment.index(segment.endIndex, offsetBy: -37)
            if segment[beforeIndex] == "-", let uuid = canonicalUUID(from: suffix36) {
                return uuid
            }
        }
        if segment.count > 32 {
            let suffix32 = String(segment.suffix(32))
            let beforeIndex = segment.index(segment.endIndex, offsetBy: -33)
            if segment[beforeIndex] == "-", let uuid = canonicalUUID(from: suffix32) {
                return uuid
            }
        }
        return nil
    }

    private static func validatedUUID(_ value: String, context: String) throws -> String {
        guard let uuid = canonicalUUID(from: value) else {
            throw Error.invalidResponse("Invalid \(context).")
        }
        return uuid
    }

    private static func canonicalUUID(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let hex: String
        if trimmed.count == 32 {
            hex = trimmed
        } else if trimmed.count == 36 {
            let chars = Array(trimmed)
            guard chars[8] == "-", chars[13] == "-", chars[18] == "-", chars[23] == "-" else {
                return nil
            }
            hex = trimmed.replacingOccurrences(of: "-", with: "")
        } else {
            return nil
        }

        guard hex.count == 32, hex.allSatisfy(\.isHexDigit) else { return nil }
        let lower = hex.lowercased()
        let i1 = lower.index(lower.startIndex, offsetBy: 8)
        let i2 = lower.index(i1, offsetBy: 4)
        let i3 = lower.index(i2, offsetBy: 4)
        let i4 = lower.index(i3, offsetBy: 4)
        return "\(lower[..<i1])-\(lower[i1..<i2])-\(lower[i2..<i3])-\(lower[i3..<i4])-\(lower[i4...])"
    }

    // MARK: - Article Extraction

    private struct URLCandidate {
        let url: URL
        let rank: Int
        let subRank: Int
        let propertyName: String
    }

    private static func extractEntry(
        from page: PageObject,
        canonicalID: String,
        defaultCollection: String?
    ) -> SourceEntry? {
        let properties = page.properties ?? [:]
        guard let articleURL = selectArticleURL(from: properties) else {
            return nil
        }

        let sortedProperties = properties.sorted {
            $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending
        }

        let titleProperty = sortedProperties.first { $0.value.type == "title" }?.value
        let rawTitle = plainText(titleProperty?.title)
        let title = rawTitle ?? articleURL.host ?? articleURL.absoluteString

        let tags = extractTags(from: sortedProperties)
        let author = extractAuthor(from: sortedProperties)
        let collection = extractCollection(from: sortedProperties) ?? defaultCollection
        let archived = extractArchived(from: sortedProperties)
        let format = extractFormat(from: sortedProperties, url: articleURL)

        return SourceEntry(
            id: "notion:\(canonicalID)",
            title: title,
            url: articleURL,
            format: format,
            author: author,
            html: nil,
            fileURL: nil,
            collection: collection,
            tags: tags,
            archived: archived,
            progress: nil,
            highlights: []
        )
    }

    private static func selectArticleURL(from properties: [String: PropertyValue]) -> URL? {
        var candidates: [URLCandidate] = []

        for (name, property) in properties {
            let tokens = normalizedTokens(name)
            let normalizedName = tokens.joined(separator: " ")

            switch property.type {
            case "url":
                guard let raw = property.url, let url = validExternalWebURL(raw) else { continue }
                if isPersonalOrUnrelated(tokens) { continue }
                if let subRank = primaryLinkSubRank(normalizedName: normalizedName, tokens: tokens) {
                    candidates.append(URLCandidate(url: url, rank: 100, subRank: subRank, propertyName: name))
                } else if isArchiveOrMirror(tokens) {
                    candidates.append(URLCandidate(url: url, rank: 30, subRank: 0, propertyName: name))
                } else {
                    candidates.append(URLCandidate(url: url, rank: 50, subRank: 0, propertyName: name))
                }

            case "title":
                if let link = extractExternalWebURL(from: property.title, allowEmbeddedTextLink: false) {
                    candidates.append(URLCandidate(
                        url: link.url,
                        rank: 80,
                        subRank: link.isExplicitLink ? 2 : 1,
                        propertyName: name
                    ))
                }

            case "rich_text":
                guard !isPersonalOrUnrelated(tokens), !isArchiveOrMirror(tokens),
                      let subRank = richTextLinkSubRank(normalizedName: normalizedName, tokens: tokens),
                      let link = extractExternalWebURL(from: property.richText, allowEmbeddedTextLink: true) else {
                    continue
                }
                candidates.append(URLCandidate(url: link.url, rank: 70, subRank: subRank, propertyName: name))

            case "formula":
                guard property.formula?.type == "string",
                      let raw = property.formula?.string,
                      !isPersonalOrUnrelated(tokens), !isArchiveOrMirror(tokens),
                      let subRank = richTextLinkSubRank(normalizedName: normalizedName, tokens: tokens),
                      let url = validExternalWebURL(raw) else {
                    continue
                }
                candidates.append(URLCandidate(url: url, rank: 70, subRank: subRank, propertyName: name))

            default:
                continue
            }
        }

        return candidates.max { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            if lhs.subRank != rhs.subRank { return lhs.subRank < rhs.subRank }
            return lhs.propertyName.lowercased() > rhs.propertyName.lowercased()
        }?.url
    }

    private static func validExternalWebURL(_ raw: String) -> URL? {
        guard let article = SharedArticle(raw),
              let host = article.url.host?.lowercased(),
              !isNotionHost(host) else {
            return nil
        }
        return article.url
    }

    private static func extractExternalWebURL(
        from spans: [RichText]?,
        allowEmbeddedTextLink: Bool
    ) -> (url: URL, isExplicitLink: Bool)? {
        guard let spans, !spans.isEmpty else { return nil }
        for span in spans {
            if let href = span.href, let url = validExternalWebURL(href) {
                return (url, true)
            }
            if let linkURL = span.text?.link?.url, let url = validExternalWebURL(linkURL) {
                return (url, true)
            }
        }
        guard let text = plainText(spans) else { return nil }
        if let direct = validExternalWebURL(text) {
            return (direct, false)
        }
        if allowEmbeddedTextLink,
           let article = SharedArticle.fromText(text),
           let host = article.url.host?.lowercased(),
           !isNotionHost(host) {
            return (article.url, false)
        }
        return nil
    }

    private static func normalizedTokens(_ name: String) -> [String] {
        name.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private static func isPersonalOrUnrelated(_ tokens: [String]) -> Bool {
        let excluded: Set<String> = [
            "personal", "private", "profile", "bio", "avatar", "icon", "cover", "image",
            "photo", "thumbnail", "banner", "author", "writer", "creator", "twitter", "x",
            "linkedin", "instagram", "facebook", "mastodon", "bluesky", "email", "contact",
            "calendar", "slack", "discord", "note", "notes", "comment", "comments",
            "discussion", "sponsor", "affiliate", "summary", "excerpt", "description",
            "abstract", "quote", "quotes", "highlight", "highlights", "thought", "thoughts",
            "reflection", "reflections", "takeaway", "takeaways", "review", "body",
            "content", "memo", "journal", "diary"
        ]
        return tokens.contains { excluded.contains($0) }
    }

    private static func isArchiveOrMirror(_ tokens: [String]) -> Bool {
        let archiveTokens: Set<String> = ["archive", "wayback", "mirror", "backup", "cache"]
        return tokens.contains { archiveTokens.contains($0) }
    }

    private static func primaryLinkSubRank(normalizedName: String, tokens: [String]) -> Int? {
        let exactPrimary: Set<String> = [
            "url", "link", "source", "source url", "source link",
            "article", "article url", "article link",
            "canonical", "canonical url", "original", "original url"
        ]
        if exactPrimary.contains(normalizedName) {
            return 2
        }
        let primaryTokens: Set<String> = [
            "url", "link", "source", "article", "canonical", "original", "website",
            "web", "href", "address", "bookmark", "paper", "pdf", "epub", "essay",
            "story", "post", "feed", "reading", "permalink", "uri"
        ]
        if tokens.contains(where: { primaryTokens.contains($0) }) {
            return 1
        }
        return nil
    }

    private static func richTextLinkSubRank(normalizedName: String, tokens: [String]) -> Int? {
        let exactPrimary: Set<String> = [
            "url", "link", "source", "source url", "source link",
            "article url", "article link", "canonical", "canonical url",
            "original", "original url", "website", "web", "href", "address"
        ]
        if exactPrimary.contains(normalizedName) {
            return 2
        }
        let linkTokens: Set<String> = [
            "url", "link", "source", "website", "web", "href", "address",
            "canonical", "original", "bookmark", "permalink", "uri"
        ]
        if tokens.contains(where: { linkTokens.contains($0) }) {
            return 1
        }
        return nil
    }

    private static func extractTags(from properties: [(key: String, value: PropertyValue)]) -> [String] {
        let excludedMultiSelect: Set<String> = [
            "status", "state", "stage", "priority", "rating", "type", "format", "kind",
            "read", "author", "authors", "writer", "writers", "creator", "collection",
            "folder", "shelf", "list", "group", "section"
        ]
        let tagSelectNames: Set<String> = [
            "tag", "tags", "topic", "topics", "label", "labels",
            "category", "categories", "keyword", "keywords", "subject", "subjects"
        ]

        var seen: Set<String> = []
        var tags: [String] = []

        func appendTag(_ raw: String?) {
            guard let trimmed = trimmedNonEmpty(raw) else { return }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                tags.append(trimmed)
            }
        }

        for (name, property) in properties {
            let tokens = normalizedTokens(name)
            switch property.type {
            case "multi_select":
                guard !tokens.contains(where: { excludedMultiSelect.contains($0) }) else { continue }
                for option in property.multiSelect ?? [] {
                    appendTag(option.name)
                }
            case "select":
                guard tokens.contains(where: { tagSelectNames.contains($0) }) else { continue }
                appendTag(property.select?.name)
            default:
                continue
            }
        }
        return tags
    }

    private static func extractAuthor(from properties: [(key: String, value: PropertyValue)]) -> String? {
        let authorNames: Set<String> = ["author", "authors", "writer", "writers", "by", "creator"]
        for (name, property) in properties {
            let tokens = normalizedTokens(name)
            guard tokens.contains(where: { authorNames.contains($0) }) else { continue }
            switch property.type {
            case "rich_text":
                if let text = plainText(property.richText) { return text }
            case "select":
                if let text = trimmedNonEmpty(property.select?.name) { return text }
            case "multi_select":
                let names = (property.multiSelect ?? []).compactMap { trimmedNonEmpty($0.name) }
                if !names.isEmpty { return names.joined(separator: ", ") }
            default:
                continue
            }
        }
        return nil
    }

    private static func extractCollection(from properties: [(key: String, value: PropertyValue)]) -> String? {
        let collectionNames: Set<String> = ["collection", "folder", "shelf", "list", "group", "section"]
        for (name, property) in properties where property.type == "select" {
            let tokens = normalizedTokens(name)
            if tokens.contains(where: { collectionNames.contains($0) }),
               let value = trimmedNonEmpty(property.select?.name) {
                return value
            }
        }
        return nil
    }

    private static func extractArchived(from properties: [(key: String, value: PropertyValue)]) -> Bool {
        let statusProperties: Set<String> = ["status", "state", "stage", "progress", "reading"]
        let finishedValues: Set<String> = ["read", "done", "finished", "completed", "archived"]
        let checkboxProperties: Set<String> = ["read", "done", "finished", "completed", "archived"]

        for (name, property) in properties {
            let tokens = normalizedTokens(name)
            switch property.type {
            case "status":
                if let value = trimmedNonEmpty(property.status?.name)?.lowercased(),
                   finishedValues.contains(value) {
                    return true
                }
            case "select":
                if tokens.contains(where: { statusProperties.contains($0) }),
                   let value = trimmedNonEmpty(property.select?.name)?.lowercased(),
                   finishedValues.contains(value) {
                    return true
                }
            case "checkbox":
                if tokens.contains(where: { checkboxProperties.contains($0) }),
                   property.checkbox == true {
                    return true
                }
            default:
                continue
            }
        }
        return false
    }

    private static func extractFormat(from properties: [(key: String, value: PropertyValue)], url: URL) -> SourceEntry.Format {
        let kindProperties: Set<String> = ["type", "format", "kind", "media"]
        for (name, property) in properties {
            let tokens = normalizedTokens(name)
            guard tokens.contains(where: { kindProperties.contains($0) }) else { continue }
            let rawValue: String?
            switch property.type {
            case "select": rawValue = property.select?.name
            case "rich_text": rawValue = plainText(property.richText)
            default: rawValue = nil
            }
            if let value = trimmedNonEmpty(rawValue)?.lowercased() {
                if value == "pdf" { return .pdf }
                if value == "epub" { return .epub }
            }
        }

        switch url.pathExtension.lowercased() {
        case "pdf": return .pdf
        case "epub": return .epub
        default: return .article
        }
    }

    // MARK: - Formatting & Dates

    private static func plainText(_ spans: [RichText]?) -> String? {
        guard let spans, !spans.isEmpty else { return nil }
        let combined = spans.compactMap { $0.plainText ?? $0.text?.content }.joined()
        return trimmedNonEmpty(combined)
    }

    private static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func pageTimestamp(_ page: PageObject) -> Date? {
        parseISO8601(page.lastEditedTime) ?? parseISO8601(page.createdTime)
    }

    private static func formatISO8601(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt))
    }

    private static func parseISO8601(_ raw: String?) -> Date? {
        guard let value = trimmedNonEmpty(raw) else { return nil }
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value) {
            return date
        }
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: false).parse(value) {
            return date
        }
        return nil
    }

    // MARK: - Wire Models

    private struct ResolvedDataSource: Codable, Sendable {
        let id: String
        let name: String?
    }

    private struct PageCursor: Codable, Sendable {
        let sources: [ResolvedDataSource]
        let index: Int
        let startCursor: String?
    }

    private struct QueryRequest: Encodable {
        let pageSize: Int
        var startCursor: String?
        let filter: TimestampFilter?
        let sorts: [TimestampSort]

        enum CodingKeys: String, CodingKey {
            case pageSize = "page_size"
            case startCursor = "start_cursor"
            case filter
            case sorts
        }
    }

    private struct TimestampFilter: Encodable {
        let timestamp: String
        let lastEditedTime: TimestampCondition

        enum CodingKeys: String, CodingKey {
            case timestamp
            case lastEditedTime = "last_edited_time"
        }
    }

    private struct TimestampCondition: Encodable {
        let onOrAfter: String

        enum CodingKeys: String, CodingKey {
            case onOrAfter = "on_or_after"
        }
    }

    private struct TimestampSort: Encodable {
        let timestamp: String
        let direction: String
    }

    private struct APIErrorEnvelope: Decodable {
        let object: String?
        let code: String?
        let message: String?
    }

    private struct DatabaseResponse: Decodable {
        let object: String?
        let id: String?
        let title: [RichText]?
        let dataSources: [DataSourceRef]?

        enum CodingKeys: String, CodingKey {
            case object, id, title
            case dataSources = "data_sources"
        }
    }

    private struct DataSourceRef: Decodable {
        let id: String
        let name: String?
    }

    private struct DataSourceResponse: Decodable {
        let object: String?
        let id: String?
        let title: [RichText]?
    }

    private struct QueryResponse: Decodable {
        let results: [PageObject]
        let hasMore: Bool
        let nextCursor: String?

        enum CodingKeys: String, CodingKey {
            case results
            case hasMore = "has_more"
            case nextCursor = "next_cursor"
        }
    }

    private struct PageObject: Decodable {
        let object: String?
        let id: String
        let inTrash: Bool?
        let archived: Bool?
        let createdTime: String?
        let lastEditedTime: String?
        let properties: [String: PropertyValue]?

        enum CodingKeys: String, CodingKey {
            case object, id, archived, properties
            case inTrash = "in_trash"
            case createdTime = "created_time"
            case lastEditedTime = "last_edited_time"
        }
    }

    private struct PropertyValue: Decodable {
        let type: String
        let url: String?
        let title: [RichText]?
        let richText: [RichText]?
        let multiSelect: [SelectOption]?
        let select: SelectOption?
        let status: SelectOption?
        let checkbox: Bool?
        let formula: FormulaValue?

        enum CodingKeys: String, CodingKey {
            case type, url, title, select, status, checkbox, formula
            case richText = "rich_text"
            case multiSelect = "multi_select"
        }
    }

    private struct RichText: Decodable {
        let plainText: String?
        let href: String?
        let text: TextContent?

        enum CodingKeys: String, CodingKey {
            case plainText = "plain_text"
            case href, text
        }
    }

    private struct TextContent: Decodable {
        let content: String?
        let link: LinkContent?
    }

    private struct LinkContent: Decodable {
        let url: String?
    }

    private struct SelectOption: Decodable {
        let name: String?
    }

    private struct FormulaValue: Decodable {
        let type: String?
        let string: String?
    }
}
