import Foundation

/// Read-only Raindrop.io bookmarks and collections client.
public nonisolated struct RaindropSource: Sendable {
    public enum Error: Swift.Error, Sendable, Equatable, LocalizedError {
        case emptyToken
        case invalidCursor(String)
        case apiError(String)
        case invalidResponse(String)

        public var errorDescription: String? {
            switch self {
            case .emptyToken:
                "Raindrop.io token is empty."
            case .invalidCursor:
                "Invalid Raindrop.io pagination cursor."
            case .apiError(let message):
                "Raindrop.io API error: \(message)"
            case .invalidResponse(let detail):
                "Unexpected Raindrop.io API response: \(detail)"
            }
        }
    }

    public static let pageSize = 50

    private static let apiHost = "api.raindrop.io"
    private static let cursorPrefix = "v1:"
    private static let trashCollectionID = -99

    private let token: String
    private let send: SourceTransport

    public init(token: String, send: @escaping SourceTransport) {
        self.token = token
        self.send = send
    }

    public func page(since: Date? = nil, cursor: String? = nil) async throws -> SourcePage {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else { throw Error.emptyToken }

        let state = try await resolvePageState(cursor: cursor, token: trimmedToken)
        let request = try Self.makeRequest(
            path: "/rest/v1/raindrops/0",
            queryItems: [
                URLQueryItem(name: "page", value: String(state.page)),
                URLQueryItem(name: "perpage", value: String(Self.pageSize)),
                URLQueryItem(name: "sort", value: "-created"),
            ],
            token: trimmedToken
        )

        let data = try await send(request)
        let response = try Self.decode(RaindropsResponse.self, from: data)

        var seenIDs = Set(state.seenIDs)
        var entries: [SourceEntry] = []
        entries.reserveCapacity(response.items.count)

        for item in response.items {
            guard seenIDs.insert(item.id).inserted else { continue }

            let collectionID = item.collection?.id ?? item.collectionId
            if collectionID == Self.trashCollectionID { continue }

            if let since, let stamp = Self.latestTimestamp(for: item), stamp < since {
                continue
            }

            guard let rawLink = item.link, let article = SharedArticle(rawLink) else {
                continue
            }

            let title = Self.trimmedNonEmpty(item.title) ?? article.url.host ?? article.url.absoluteString
            let collection = collectionID.flatMap { state.collections[$0] }
            let tags = Self.dedupeTags(item.tags ?? [])
            let format = Self.resolveFormat(item: item, url: article.url)
            let highlights = Self.extractHighlights(item.highlights ?? [], raindropID: item.id)

            entries.append(SourceEntry(
                id: "raindrop:\(item.id)",
                title: title,
                url: article.url,
                format: format,
                author: nil,
                html: nil,
                fileURL: nil,
                collection: collection,
                tags: tags,
                archived: false,
                progress: nil,
                highlights: highlights
            ))
        }

        let fetchedCount = state.fetchedCount + response.items.count
        let hasMore: Bool
        if response.items.isEmpty {
            hasMore = false
        } else if let totalCount = response.count {
            hasMore = fetchedCount < totalCount
        } else {
            hasMore = response.items.count >= Self.pageSize
        }

        let nextCursor: String?
        if hasMore {
            nextCursor = try Self.encodeCursor(PageCursor(
                page: state.page + 1,
                fetchedCount: fetchedCount,
                collections: state.collections,
                seenIDs: seenIDs.sorted()
            ))
        } else {
            nextCursor = nil
        }

        return SourcePage(entries: entries, next: nextCursor)
    }

    // MARK: - Collections & Cursor

    private func resolvePageState(cursor: String?, token: String) async throws -> PageCursor {
        if let cursor {
            if cursor.hasPrefix(Self.cursorPrefix) {
                return try Self.decodeCursor(cursor)
            }
            let trimmed = cursor.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let pageNumber = Int(trimmed), pageNumber >= 0 else {
                throw Error.invalidCursor(cursor)
            }
            let collections = try await fetchCollections(token: token)
            return PageCursor(page: pageNumber, fetchedCount: pageNumber * Self.pageSize, collections: collections, seenIDs: [])
        }
        let collections = try await fetchCollections(token: token)
        return PageCursor(page: 0, fetchedCount: 0, collections: collections, seenIDs: [])
    }

    private func fetchCollections(token: String) async throws -> [Int: String] {
        let rootRequest = try Self.makeRequest(path: "/rest/v1/collections", token: token)
        let childrenRequest = try Self.makeRequest(path: "/rest/v1/collections/childrens", token: token)

        async let rootData = send(rootRequest)
        async let childrenData = send(childrenRequest)

        let rootResponse = try Self.decode(CollectionsResponse.self, from: try await rootData)
        let childrenResponse = try Self.decode(CollectionsResponse.self, from: try await childrenData)

        var byID: [Int: CollectionObject] = [:]
        for item in rootResponse.items + childrenResponse.items {
            byID[item.id] = item
        }

        var resolved: [Int: String] = [:]
        resolved.reserveCapacity(byID.count)

        for id in byID.keys {
            var parts: [String] = []
            var visited: Set<Int> = []
            var currentID: Int? = id

            while let cid = currentID, visited.insert(cid).inserted, let node = byID[cid] {
                if let title = Self.trimmedNonEmpty(node.title) {
                    parts.append(title)
                }
                currentID = node.parent?.id
            }

            if !parts.isEmpty {
                resolved[id] = parts.reversed().joined(separator: " / ")
            }
        }
        return resolved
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
              decoded.page >= 0,
              decoded.fetchedCount >= 0 else {
            throw Error.invalidCursor(value)
        }
        return decoded
    }

    // MARK: - Requests & Decoding

    private static func makeRequest(
        path: String,
        queryItems: [URLQueryItem] = [],
        token: String
    ) throws -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = apiHost
        components.path = path
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url,
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == apiHost else {
            throw Error.invalidResponse("Failed to construct Raindrop.io API URL.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private static func decode<T: Decodable & ResultEnvelope>(_ type: T.Type, from data: Data) throws -> T {
        let decoded: T
        do {
            decoded = try JSONDecoder().decode(T.self, from: data)
        } catch {
            if let failure = try? JSONDecoder().decode(FailureEnvelope.self, from: data),
               failure.result == false {
                let message = trimmedNonEmpty(failure.errorMessage) ?? "Raindrop.io returned an error."
                throw Error.apiError(message)
            }
            throw Error.invalidResponse(error.localizedDescription)
        }
        if decoded.result == false {
            let message = trimmedNonEmpty(decoded.errorMessage) ?? "Raindrop.io returned an error."
            throw Error.apiError(message)
        }
        return decoded
    }

    // MARK: - Mapping Helpers

    private static func resolveFormat(item: RaindropItem, url: URL) -> SourceEntry.Format {
        let mime = trimmedNonEmpty(item.file?.type)?.lowercased()
        if mime == "application/pdf" { return .pdf }
        if mime == "application/epub+zip" { return .epub }

        let fileExt = item.file?.name.flatMap { URL(fileURLWithPath: $0).pathExtension.lowercased() }
        let urlExt = url.pathExtension.lowercased()
        if urlExt == "pdf" || fileExt == "pdf" { return .pdf }
        if urlExt == "epub" || fileExt == "epub" { return .epub }

        return .article
    }

    private static func dedupeTags(_ rawTags: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for raw in rawTags {
            guard let trimmed = trimmedNonEmpty(raw) else { continue }
            if seen.insert(trimmed.lowercased()).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    private static func extractHighlights(_ rawHighlights: [HighlightObject], raindropID: Int) -> [SourceMark] {
        var seen: Set<String> = []
        var marks: [SourceMark] = []
        marks.reserveCapacity(rawHighlights.count)

        for (index, item) in rawHighlights.enumerated() {
            guard let text = trimmedNonEmpty(item.text) else { continue }
            let rawID = trimmedNonEmpty(item.id) ?? "h\(index)"
            let stableID = "raindrop:\(raindropID):\(rawID)"
            guard seen.insert(stableID).inserted else { continue }

            let note = trimmedNonEmpty(item.note)
            let made = parseISO8601(item.created) ?? parseISO8601(item.lastUpdate)
            marks.append(SourceMark(id: stableID, text: text, note: note, made: made))
        }
        return marks
    }

    private static func latestTimestamp(for item: RaindropItem) -> Date? {
        let created = parseISO8601(item.created)
        let updated = parseISO8601(item.lastUpdate)
        switch (created, updated) {
        case let (c?, u?): return max(c, u)
        case let (c?, nil): return c
        case let (nil, u?): return u
        case (nil, nil): return nil
        }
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

    private static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    // MARK: - Wire Models

    private protocol ResultEnvelope {
        var result: Bool? { get }
        var errorMessage: String? { get }
    }

    private struct FailureEnvelope: Decodable {
        let result: Bool?
        let errorMessage: String?
    }

    private struct PageCursor: Codable, Sendable {
        let page: Int
        let fetchedCount: Int
        let collections: [Int: String]
        let seenIDs: [Int]
    }

    private struct CollectionsResponse: Decodable, ResultEnvelope {
        let result: Bool?
        let errorMessage: String?
        let items: [CollectionObject]
    }

    private struct CollectionObject: Decodable {
        let id: Int
        let title: String?
        let parent: RefID?

        enum CodingKeys: String, CodingKey {
            case id = "_id"
            case title, parent
        }
    }

    private struct RefID: Decodable {
        let id: Int?

        enum CodingKeys: String, CodingKey {
            case id = "$id"
        }
    }

    private struct RaindropsResponse: Decodable, ResultEnvelope {
        let result: Bool?
        let errorMessage: String?
        let count: Int?
        let items: [RaindropItem]
    }

    private struct RaindropItem: Decodable {
        let id: Int
        let link: String?
        let title: String?
        let type: String?
        let tags: [String]?
        let collection: RefID?
        let collectionId: Int?
        let created: String?
        let lastUpdate: String?
        let file: FileObject?
        let highlights: [HighlightObject]?

        enum CodingKeys: String, CodingKey {
            case id = "_id"
            case link, title, type, tags, collection, collectionId, created, lastUpdate, file, highlights
        }
    }

    private struct FileObject: Decodable {
        let name: String?
        let type: String?
    }

    private struct HighlightObject: Decodable {
        let id: String?
        let text: String?
        let note: String?
        let created: String?
        let lastUpdate: String?

        enum CodingKeys: String, CodingKey {
            case id = "_id"
            case text, note, created, lastUpdate
        }
    }
}
