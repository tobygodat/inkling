import Foundation
import Testing
@testable import InklingCore

@Suite struct RaindropSourceTests {
    private actor FakeTransport {
        struct Record: Sendable {
            let method: String
            let url: URL
            let headers: [String: String]
        }

        private(set) var records: [Record] = []
        private let handler: @Sendable (URLRequest) async throws -> Data

        init(_ handler: @escaping @Sendable (URLRequest) async throws -> Data) {
            self.handler = handler
        }

        func send(_ request: URLRequest) async throws -> Data {
            let url = try #require(request.url)
            records.append(Record(
                method: request.httpMethod ?? "GET",
                url: url,
                headers: request.allHTTPHeaderFields ?? [:]
            ))
            return try await handler(request)
        }
    }

    @Test func fetchesBookmarksAcrossPagesPreservingCollectionsTagsTimestampsAndDedupingStableIDs() async throws {
        let transport = FakeTransport { request in
            let url = try #require(request.url)
            switch url.path {
            case "/rest/v1/collections":
                return Data("""
                {
                  "result": true,
                  "items": [
                    {"_id": 100, "title": "Reading"},
                    {"_id": 200, "title": "Research"}
                  ]
                }
                """.utf8)
            case "/rest/v1/collections/childrens":
                return Data("""
                {
                  "result": true,
                  "items": [
                    {"_id": 101, "title": "Essays", "parent": {"$id": 100}},
                    {"_id": 102, "title": "Longform", "parent": {"$id": 101}}
                  ]
                }
                """.utf8)
            case "/rest/v1/raindrops/0":
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let page = items.first(where: { $0.name == "page" })?.value
                if page == "0" {
                    return Data("""
                    {
                      "result": true,
                      "count": 3,
                      "items": [
                        {
                          "_id": 5001,
                          "link": "https://EXAMPLE.com/essay#section",
                          "title": "First Essay",
                          "type": "article",
                          "tags": ["swift", "Swift", "  systems  ", ""],
                          "collection": {"$id": 102},
                          "created": "2026-06-15T10:18:29.955Z",
                          "lastUpdate": "2026-06-15T10:20:00.000Z",
                          "highlights": [
                            {
                              "_id": "hl-1",
                              "text": "Important quote",
                              "note": "Remember this",
                              "created": "2026-06-15T10:19:00.500Z"
                            },
                            {
                              "_id": "hl-1",
                              "text": "Duplicate highlight ID",
                              "created": "2026-06-15T10:19:00.500Z"
                            },
                            {
                              "_id": "hl-2",
                              "text": "Second quote",
                              "note": "   ",
                              "created": "2026-06-15T10:19:30Z"
                            }
                          ]
                        },
                        {
                          "_id": 5001,
                          "link": "https://example.com/essay",
                          "title": "Duplicate On Same Page",
                          "type": "article",
                          "tags": [],
                          "collection": {"$id": 102},
                          "created": "2026-06-15T10:18:29.955Z",
                          "lastUpdate": "2026-06-15T10:20:00.000Z"
                        }
                      ]
                    }
                    """.utf8)
                }
                if page == "1" {
                    return Data("""
                    {
                      "result": true,
                      "count": 3,
                      "items": [
                        {
                          "_id": 5001,
                          "link": "https://example.com/essay",
                          "title": "Shifted Duplicate From Page 0",
                          "type": "article",
                          "tags": [],
                          "collection": {"$id": 102},
                          "created": "2026-06-15T10:18:29.955Z",
                          "lastUpdate": "2026-06-15T10:20:00.000Z"
                        },
                        {
                          "_id": 5002,
                          "link": "https://example.org/unsorted",
                          "title": "Unsorted Link",
                          "type": "link",
                          "tags": ["inbox"],
                          "collectionId": -1,
                          "created": "2026-06-14T08:00:00Z",
                          "lastUpdate": "2026-06-14T08:00:00Z"
                        }
                      ]
                    }
                    """.utf8)
                }
                throw URLError(.badURL)
            default:
                throw URLError(.fileDoesNotExist)
            }
        }

        let source = RaindropSource(token: "raindrop_secret", send: { try await transport.send($0) })
        let page0 = try await source.page(since: nil, cursor: nil)

        #expect(page0.entries.count == 1)
        let first = try #require(page0.entries.first)
        #expect(first.id == "raindrop:5001")
        #expect(first.title == "First Essay")
        #expect(first.url?.absoluteString == "https://example.com/essay")
        #expect(first.collection == "Reading / Essays / Longform")
        #expect(first.tags == ["swift", "systems"])
        #expect(first.format == .article)
        #expect(first.highlights.count == 2)
        #expect(first.highlights[0].id == "raindrop:5001:hl-1")
        #expect(first.highlights[0].text == "Important quote")
        #expect(first.highlights[0].note == "Remember this")
        #expect(first.highlights[0].made != nil)
        #expect(first.highlights[1].id == "raindrop:5001:hl-2")
        #expect(first.highlights[1].note == nil)
        #expect(first.highlights[1].made != nil)

        let nextCursor = try #require(page0.next)
        let page1 = try await source.page(since: nil, cursor: nextCursor)
        #expect(page1.entries.count == 1)
        #expect(page1.entries.first?.id == "raindrop:5002")
        #expect(page1.entries.first?.collection == nil)
        #expect(page1.entries.first?.tags == ["inbox"])
        #expect(page1.next == nil)

        let records = await transport.records
        // 2 collection calls on page 0 + 2 raindrops calls; page 1 does NOT re-fetch collections
        #expect(records.count == 4)
        #expect(records.filter { $0.url.path.hasPrefix("/rest/v1/collections") }.count == 2)
        for record in records {
            #expect(record.method == "GET")
            #expect(record.url.scheme == "https")
            #expect(record.url.host == "api.raindrop.io")
            #expect(record.headers["Authorization"] == "Bearer raindrop_secret")
        }
    }

    @Test func handlesKindFallbackBadOrMissingURLsTrashAndSinceTimestamps() async throws {
        let since = try #require(ISO8601DateFormatter().date(from: "2026-06-10T00:00:00Z"))
        let transport = FakeTransport { request in
            let path = request.url?.path ?? ""
            if path == "/rest/v1/collections" {
                return Data("""
                {"result": true, "items": [{"_id": 10, "title": "Papers"}]}
                """.utf8)
            }
            if path == "/rest/v1/collections/childrens" {
                return Data("""
                {"result": true, "items": []}
                """.utf8)
            }
            return Data("""
            {
              "result": true,
              "count": 7,
              "items": [
                {
                  "_id": 1,
                  "link": "https://example.com/old-untouched",
                  "title": "Old Untouched",
                  "type": "article",
                  "collectionId": 10,
                  "created": "2026-06-01T00:00:00Z",
                  "lastUpdate": "2026-06-09T23:59:59Z"
                },
                {
                  "_id": 2,
                  "link": "https://example.com/old-but-updated",
                  "title": "Updated After Since",
                  "type": "unknown_future_type",
                  "collectionId": 10,
                  "created": "2026-05-01T00:00:00Z",
                  "lastUpdate": "2026-06-10T00:00:00.000Z"
                },
                {
                  "_id": 3,
                  "link": "https://example.com/download/42",
                  "title": "PDF By Mime",
                  "type": "document",
                  "file": {"name": "whitepaper", "type": "application/pdf"},
                  "collectionId": 10,
                  "created": "2026-06-11T00:00:00Z"
                },
                {
                  "_id": 4,
                  "link": "https://example.com/novel.epub",
                  "title": "",
                  "type": "document",
                  "collectionId": 10,
                  "created": "2026-06-12T00:00:00+02:00"
                },
                {
                  "_id": 5,
                  "link": "javascript:alert(1)",
                  "title": "Bad Scheme",
                  "type": "link",
                  "collectionId": 10,
                  "created": "2026-06-12T00:00:00Z"
                },
                {
                  "_id": 6,
                  "title": "Missing URL",
                  "type": "article",
                  "collectionId": 10,
                  "created": "2026-06-12T00:00:00Z"
                },
                {
                  "_id": 7,
                  "link": "https://example.com/trashed",
                  "title": "Trashed Item",
                  "type": "article",
                  "collectionId": -99,
                  "created": "2026-06-12T00:00:00Z"
                }
              ]
            }
            """.utf8)
        }

        let source = RaindropSource(token: "tok", send: { try await transport.send($0) })
        let page = try await source.page(since: since, cursor: nil)

        #expect(page.next == nil)
        #expect(page.entries.count == 3)

        #expect(page.entries[0].id == "raindrop:2")
        #expect(page.entries[0].format == .article)
        #expect(page.entries[0].collection == "Papers")

        #expect(page.entries[1].id == "raindrop:3")
        #expect(page.entries[1].format == .pdf)

        #expect(page.entries[2].id == "raindrop:4")
        #expect(page.entries[2].format == .epub)
        #expect(page.entries[2].title == "example.com")
    }

    @Test func handlesCyclicParentCollectionsSafelyAndSurfacesCleanAPIErrors() async throws {
        let cyclicTransport = FakeTransport { request in
            switch request.url?.path {
            case "/rest/v1/collections":
                return Data("""
                {"result": true, "items": []}
                """.utf8)
            case "/rest/v1/collections/childrens":
                return Data("""
                {
                  "result": true,
                  "items": [
                    {"_id": 1, "title": "Loop A", "parent": {"$id": 2}},
                    {"_id": 2, "title": "Loop B", "parent": {"$id": 1}}
                  ]
                }
                """.utf8)
            default:
                return Data("""
                {
                  "result": true,
                  "count": 1,
                  "items": [
                    {
                      "_id": 99,
                      "link": "https://example.com/cyclic",
                      "title": "Cyclic Collection Item",
                      "collectionId": 1,
                      "created": "2026-06-15T00:00:00Z"
                    }
                  ]
                }
                """.utf8)
            }
        }

        let cyclicSource = RaindropSource(token: "tok", send: { try await cyclicTransport.send($0) })
        let page = try await cyclicSource.page(since: nil, cursor: nil)
        #expect(page.entries.count == 1)
        #expect(page.entries.first?.collection == "Loop B / Loop A")

        let errorTransport = FakeTransport { _ in
            Data("""
            {"result": false, "errorMessage": "Invalid token"}
            """.utf8)
        }
        let failingSource = RaindropSource(token: "tok", send: { try await errorTransport.send($0) })
        await #expect(throws: RaindropSource.Error.apiError("Invalid token")) {
            _ = try await failingSource.page(since: nil, cursor: nil)
        }
    }

    @Test func rejectsEmptyTokenAndBadCursorWithoutCallingTransport() async {
        let transport = FakeTransport { _ in
            Issue.record("Transport must not be called for empty token or invalid cursor")
            throw URLError(.cancelled)
        }

        let empty = RaindropSource(token: "\n ", send: { try await transport.send($0) })
        await #expect(throws: RaindropSource.Error.emptyToken) {
            _ = try await empty.page(since: nil, cursor: nil)
        }

        let valid = RaindropSource(token: "tok", send: { try await transport.send($0) })
        await #expect(throws: RaindropSource.Error.self) {
            _ = try await valid.page(since: nil, cursor: "not-a-cursor")
        }
        #expect(await transport.records.isEmpty)
    }
}
