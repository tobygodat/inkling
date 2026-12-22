import Foundation
import Testing
@testable import InklingCore

@Suite struct NotionSourceTests {
    private actor FakeTransport {
        struct Record: Sendable {
            let method: String
            let url: URL
            let headers: [String: String]
            let body: Data?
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
                headers: request.allHTTPHeaderFields ?? [:],
                body: request.httpBody
            ))
            return try await handler(request)
        }
    }

    private static let dbUUID = "842a0286-cef0-46a8-abba-eac4c8ca644e"
    private static let ds1UUID = "2f26ee68-df30-4251-aad4-8ddc420cba3d"
    private static let ds2UUID = "3a37ff79-ef41-5362-bbe5-9eed531dcb4e"

    @Test(arguments: [
        "842a0286-cef0-46a8-abba-eac4c8ca644e",
        "842A0286CEF046A8ABBAEAC4C8CA644E",
        "https://www.notion.so/842a0286cef046a8abbaeac4c8ca644e",
        "https://www.notion.so/toby/Reading-List-842a0286cef046a8abbaeac4c8ca644e?v=11111111111111111111111111111111&pvs=4",
        "https://myteam.notion.site/Reading-List-842a0286cef046a8abbaeac4c8ca644e?v=22222222222222222222222222222222",
        "notion://www.notion.so/toby/Reading-842a0286-cef0-46a8-abba-eac4c8ca644e?v=33333333333333333333333333333333",
    ])
    func acceptsNotionDatabaseLinksAndIDsAndResolvesDataSource(input: String) async throws {
        let transport = FakeTransport { request in
            let path = request.url?.path ?? ""
            if path == "/v1/databases/\(Self.dbUUID)" {
                return Data("""
                {
                  "object": "database",
                  "id": "\(Self.dbUUID)",
                  "title": [{"plain_text": "Reading List"}],
                  "data_sources": [{"id": "\(Self.ds1UUID)", "name": "Articles"}]
                }
                """.utf8)
            }
            if path == "/v1/data_sources/\(Self.ds1UUID)/query" {
                return Data("""
                {
                  "object": "list",
                  "results": [
                    {
                      "object": "page",
                      "id": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
                      "in_trash": false,
                      "last_edited_time": "2026-06-10T12:00:00.000Z",
                      "url": "https://www.notion.so/aaaaaaaa",
                      "properties": {
                        "Name": {
                          "type": "title",
                          "title": [{"plain_text": "Deep Work Essay"}]
                        },
                        "URL": {
                          "type": "url",
                          "url": "https://EXAMPLE.org/essay#top"
                        },
                        "Tags": {
                          "type": "multi_select",
                          "multi_select": [{"name": "Focus"}, {"name": "focus"}, {"name": "Writing"}]
                        },
                        "Author": {
                          "type": "rich_text",
                          "rich_text": [{"plain_text": "Jane Writer"}]
                        }
                      }
                    }
                  ],
                  "has_more": false,
                  "next_cursor": null
                }
                """.utf8)
            }
            throw URLError(.fileDoesNotExist)
        }

        let source = NotionSource(token: "secret_test_token", send: { try await transport.send($0) })
        let page = try await source.page(database: input, since: nil, cursor: nil)

        #expect(page.next == nil)
        #expect(page.entries.count == 1)
        let entry = try #require(page.entries.first)
        #expect(entry.id == "notion:aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")
        #expect(entry.title == "Deep Work Essay")
        #expect(entry.url?.absoluteString == "https://example.org/essay")
        #expect(entry.format == .article)
        #expect(entry.author == "Jane Writer")
        #expect(entry.collection == "Articles")
        #expect(entry.tags == ["Focus", "Writing"])
        #expect(entry.html == nil)
        #expect(!entry.archived)

        let records = await transport.records
        #expect(records.count == 2)
        for record in records {
            #expect(record.url.scheme == "https")
            #expect(record.url.host == "api.notion.com")
            #expect(record.headers["Authorization"] == "Bearer secret_test_token")
            #expect(record.headers["Notion-Version"] == NotionSource.apiVersion)
        }
        #expect(records[0].method == "GET")
        #expect(records[0].url.path == "/v1/databases/\(Self.dbUUID)")
        #expect(records[1].method == "POST")
        #expect(records[1].url.path == "/v1/data_sources/\(Self.ds1UUID)/query")
    }

    @Test func fallsBackToDirectDataSourceIDWhenDatabaseLookupFails() async throws {
        let transport = FakeTransport { request in
            let path = request.url?.path ?? ""
            if path == "/v1/databases/\(Self.ds1UUID)" {
                throw URLError(.resourceUnavailable)
            }
            if path == "/v1/data_sources/\(Self.ds1UUID)" {
                return Data("""
                {
                  "object": "data_source",
                  "id": "\(Self.ds1UUID)",
                  "title": [{"plain_text": "Direct Source"}]
                }
                """.utf8)
            }
            if path == "/v1/data_sources/\(Self.ds1UUID)/query" {
                return Data("""
                {
                  "object": "list",
                  "results": [
                    {
                      "object": "page",
                      "id": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
                      "in_trash": false,
                      "properties": {
                        "Title": {"type": "title", "title": [{"plain_text": "Direct Article"}]},
                        "Source": {"type": "url", "url": "https://example.com/direct"}
                      }
                    }
                  ],
                  "has_more": false,
                  "next_cursor": null
                }
                """.utf8)
            }
            throw URLError(.badURL)
        }

        let source = NotionSource(token: "secret_token", send: { try await transport.send($0) })
        let page = try await source.page(database: Self.ds1UUID, since: nil, cursor: nil)

        #expect(page.entries.count == 1)
        #expect(page.entries.first?.collection == "Direct Source")
        #expect(page.entries.first?.url?.absoluteString == "https://example.com/direct")
    }

    @Test func paginatesAcrossMultiplePagesAndMultipleDataSourcesWithoutRedundantDatabaseLookups() async throws {
        let transport = FakeTransport { request in
            let path = request.url?.path ?? ""
            if path == "/v1/databases/\(Self.dbUUID)" {
                return Data("""
                {
                  "object": "database",
                  "id": "\(Self.dbUUID)",
                  "title": [{"plain_text": "Library"}],
                  "data_sources": [
                    {"id": "\(Self.ds1UUID)", "name": "Essays"},
                    {"id": "\(Self.ds2UUID)", "name": "Papers"}
                  ]
                }
                """.utf8)
            }
            if path == "/v1/data_sources/\(Self.ds1UUID)/query" {
                let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
                if body?["start_cursor"] as? String == "cursor-page-2" {
                    return Data("""
                    {
                      "object": "list",
                      "results": [
                        {
                          "object": "page",
                          "id": "00000000-0000-0000-0000-000000000002",
                          "in_trash": false,
                          "properties": {
                            "Title": {"type": "title", "title": [{"plain_text": "Essay Two"}]},
                            "URL": {"type": "url", "url": "https://example.com/essay-2"}
                          }
                        }
                      ],
                      "has_more": false,
                      "next_cursor": null
                    }
                    """.utf8)
                }
                return Data("""
                {
                  "object": "list",
                  "results": [
                    {
                      "object": "page",
                      "id": "00000000-0000-0000-0000-000000000001",
                      "in_trash": false,
                      "properties": {
                        "Title": {"type": "title", "title": [{"plain_text": "Essay One"}]},
                        "URL": {"type": "url", "url": "https://example.com/essay-1"}
                      }
                    }
                  ],
                  "has_more": true,
                  "next_cursor": "cursor-page-2"
                }
                """.utf8)
            }
            if path == "/v1/data_sources/\(Self.ds2UUID)/query" {
                return Data("""
                {
                  "object": "list",
                  "results": [
                    {
                      "object": "page",
                      "id": "00000000-0000-0000-0000-000000000003",
                      "in_trash": false,
                      "properties": {
                        "Title": {"type": "title", "title": [{"plain_text": "Paper One"}]},
                        "URL": {"type": "url", "url": "https://arxiv.org/pdf/2501.00001.pdf"}
                      }
                    }
                  ],
                  "has_more": false,
                  "next_cursor": null
                }
                """.utf8)
            }
            throw URLError(.badURL)
        }

        let source = NotionSource(token: "tok", send: { try await transport.send($0) })
        let page1 = try await source.page(database: Self.dbUUID, since: nil, cursor: nil)
        #expect(page1.entries.map(\.title) == ["Essay One"])
        #expect(page1.entries.first?.collection == "Essays")
        let cursor1 = try #require(page1.next)

        let page2 = try await source.page(database: Self.dbUUID, since: nil, cursor: cursor1)
        #expect(page2.entries.map(\.title) == ["Essay Two"])
        #expect(page2.entries.first?.collection == "Essays")
        let cursor2 = try #require(page2.next)

        let page3 = try await source.page(database: Self.dbUUID, since: nil, cursor: cursor2)
        #expect(page3.entries.map(\.title) == ["Paper One"])
        #expect(page3.entries.first?.collection == "Papers")
        #expect(page3.entries.first?.format == .pdf)
        #expect(page3.next == nil)

        let records = await transport.records
        // 1 database lookup + 3 data source queries
        #expect(records.count == 4)
        #expect(records.filter { $0.url.path.hasPrefix("/v1/databases/") }.count == 1)
    }

    @Test func favorsSourceAndTitleLinksOverPersonalFieldsAndHidesPrivatePagesWithoutWebAddress() async throws {
        let transport = FakeTransport { request in
            if request.url?.path == "/v1/databases/\(Self.dbUUID)" {
                return Data("""
                {
                  "object": "database",
                  "id": "\(Self.dbUUID)",
                  "data_sources": [{"id": "\(Self.ds1UUID)", "name": "Reading"}]
                }
                """.utf8)
            }
            return Data("""
            {
              "object": "list",
              "results": [
                {
                  "object": "page",
                  "id": "11111111-1111-1111-1111-111111111111",
                  "in_trash": false,
                  "properties": {
                    "Title": {
                      "type": "title",
                      "title": [{"plain_text": "Source Beats Personal", "href": "https://hn.example/discussion"}]
                    },
                    "Personal Website": {"type": "url", "url": "https://me.example/private"},
                    "Author Twitter": {"type": "url", "url": "https://twitter.com/someone"},
                    "Source URL": {"type": "url", "url": "https://real-article.example/post"}
                  }
                },
                {
                  "object": "page",
                  "id": "22222222-2222-2222-2222-222222222222",
                  "in_trash": false,
                  "properties": {
                    "Title": {
                      "type": "title",
                      "title": [{"plain_text": "Linked Title Article", "href": "https://linked-title.example/read"}]
                    },
                    "Author URL": {"type": "url", "url": "https://author.example/bio"},
                    "Other": {"type": "url", "url": "https://other.example/misc"}
                  }
                },
                {
                  "object": "page",
                  "id": "33333333-3333-3333-3333-333333333333",
                  "in_trash": false,
                  "properties": {
                    "Title": {"type": "title", "title": [{"plain_text": "Rich Text Link"}]},
                    "Link": {
                      "type": "rich_text",
                      "rich_text": [{"plain_text": "Read here", "href": "https://richtext.example/article"}]
                    },
                    "Notes": {
                      "type": "rich_text",
                      "rich_text": [{"plain_text": "Private note with https://secret.example/not-article"}]
                    }
                  }
                },
                {
                  "object": "page",
                  "id": "44444444-4444-4444-4444-444444444444",
                  "in_trash": false,
                  "properties": {
                    "Title": {"type": "title", "title": [{"plain_text": "Private Journal Entry about https://private.example/title"}]},
                    "Notes": {
                      "type": "rich_text",
                      "rich_text": [{"plain_text": "Personal thoughts https://private.example/diary"}]
                    },
                    "Article Summary": {
                      "type": "rich_text",
                      "rich_text": [{"plain_text": "Private summary https://private.example/summary"}]
                    },
                    "Author Twitter": {"type": "url", "url": "https://twitter.com/me"}
                  }
                },
                {
                  "object": "page",
                  "id": "45555555-5555-5555-5555-555555555555",
                  "in_trash": false,
                  "properties": {
                    "Title": {"type": "title", "title": [{"plain_text": "https://bare-title-url.example/read"}]}
                  }
                },
                {
                  "object": "page",
                  "id": "55555555-5555-5555-5555-555555555555",
                  "in_trash": false,
                  "properties": {
                    "Title": {"type": "title", "title": [{"plain_text": "Bad And Internal URLs"}]},
                    "URL": {"type": "url", "url": "javascript:alert(1)"},
                    "Source": {"type": "url", "url": "https://www.notion.so/internal-private-page"},
                    "Link": {
                      "type": "rich_text",
                      "rich_text": [{"plain_text": "file:///etc/passwd"}]
                    }
                  }
                },
                {
                  "object": "page",
                  "id": "66666666-6666-6666-6666-666666666666",
                  "in_trash": true,
                  "properties": {
                    "Title": {"type": "title", "title": [{"plain_text": "Deleted Page"}]},
                    "URL": {"type": "url", "url": "https://example.com/deleted"}
                  }
                }
              ],
              "has_more": false,
              "next_cursor": null
            }
            """.utf8)
        }

        let source = NotionSource(token: "tok", send: { try await transport.send($0) })
        let page = try await source.page(database: Self.dbUUID, since: nil, cursor: nil)

        #expect(page.entries.count == 4)
        #expect(page.entries[0].title == "Source Beats Personal")
        #expect(page.entries[0].url?.absoluteString == "https://real-article.example/post")
        #expect(page.entries[1].title == "Linked Title Article")
        #expect(page.entries[1].url?.absoluteString == "https://linked-title.example/read")
        #expect(page.entries[2].title == "Rich Text Link")
        #expect(page.entries[2].url?.absoluteString == "https://richtext.example/article")
        #expect(page.entries[3].url?.absoluteString == "https://bare-title-url.example/read")
        #expect(page.entries.allSatisfy { $0.html == nil })
    }

    @Test func supportsKindFallbackReadStatusAndDateFiltering() async throws {
        let since = try #require(ISO8601DateFormatter().date(from: "2026-06-10T00:00:00Z"))
        let transport = FakeTransport { request in
            if request.url?.path == "/v1/databases/\(Self.dbUUID)" {
                return Data("""
                {
                  "object": "database",
                  "id": "\(Self.dbUUID)",
                  "data_sources": [{"id": "\(Self.ds1UUID)", "name": "Reading"}]
                }
                """.utf8)
            }
            return Data("""
            {
              "object": "list",
              "results": [
                {
                  "object": "page",
                  "id": "10000000-0000-0000-0000-000000000001",
                  "in_trash": false,
                  "last_edited_time": "2026-06-09T23:59:59Z",
                  "properties": {
                    "Title": {"type": "title", "title": [{"plain_text": "Too Old"}]},
                    "URL": {"type": "url", "url": "https://example.com/old"}
                  }
                },
                {
                  "object": "page",
                  "id": "10000000-0000-0000-0000-000000000002",
                  "in_trash": false,
                  "last_edited_time": "2026-06-10T00:00:00.000Z",
                  "properties": {
                    "Title": {"type": "title", "title": [{"plain_text": "Book Download"}]},
                    "URL": {"type": "url", "url": "https://example.com/book.EPUB"},
                    "Status": {"type": "status", "status": {"name": "Read"}}
                  }
                },
                {
                  "object": "page",
                  "id": "10000000-0000-0000-0000-000000000003",
                  "in_trash": false,
                  "last_edited_time": "2026-06-11T08:30:00Z",
                  "properties": {
                    "Title": {"type": "title", "title": [{"plain_text": "Unknown Kind Fallback"}]},
                    "URL": {"type": "url", "url": "https://example.com/weird"},
                    "Type": {"type": "select", "select": {"name": "Podcast Episode"}},
                    "Read": {"type": "checkbox", "checkbox": false}
                  }
                },
                {
                  "object": "page",
                  "id": "10000000-0000-0000-0000-000000000004",
                  "in_trash": false,
                  "last_edited_time": "2026-06-12T08:30:00.123Z",
                  "properties": {
                    "Title": {"type": "title", "title": [{"plain_text": "Explicit PDF"}]},
                    "URL": {"type": "url", "url": "https://example.com/download?id=9"},
                    "Format": {"type": "select", "select": {"name": "PDF"}}
                  }
                }
              ],
              "has_more": false,
              "next_cursor": null
            }
            """.utf8)
        }

        let source = NotionSource(token: "tok", send: { try await transport.send($0) })
        let page = try await source.page(database: Self.dbUUID, since: since, cursor: nil)

        #expect(page.entries.count == 3)
        #expect(page.entries[0].title == "Book Download")
        #expect(page.entries[0].format == .epub)
        #expect(page.entries[0].archived)
        #expect(page.entries[1].title == "Unknown Kind Fallback")
        #expect(page.entries[1].format == .article)
        #expect(!page.entries[1].archived)
        #expect(page.entries[2].title == "Explicit PDF")
        #expect(page.entries[2].format == .pdf)

        let records = await transport.records
        let queryBody = try #require(records.last?.body)
        let json = try #require(JSONSerialization.jsonObject(with: queryBody) as? [String: Any])
        let filter = try #require(json["filter"] as? [String: Any])
        #expect(filter["timestamp"] as? String == "last_edited_time")
        let condition = try #require(filter["last_edited_time"] as? [String: Any])
        #expect(condition["on_or_after"] as? String == "2026-06-10T00:00:00.000Z")
    }

    @Test(arguments: [
        "",
        "   ",
        "not-a-database-id",
        "https://evil.example/842a0286cef046a8abbaeac4c8ca644e",
        "https://notion.so.evil.example/842a0286cef046a8abbaeac4c8ca644e",
        "https://www.notion.so/workspace/only-view?v=842a0286cef046a8abbaeac4c8ca644e",
        "https://user:pass@www.notion.so/842a0286cef046a8abbaeac4c8ca644e",
    ])
    func rejectsInvalidDatabaseInputsWithoutCallingTransport(badInput: String) async {
        let transport = FakeTransport { _ in
            Issue.record("Transport must not be called for invalid database input")
            throw URLError(.cancelled)
        }
        let source = NotionSource(token: "tok", send: { try await transport.send($0) })
        await #expect(throws: NotionSource.Error.self) {
            _ = try await source.page(database: badInput, since: nil, cursor: nil)
        }
        #expect(await transport.records.isEmpty)
    }

    @Test func rejectsEmptyTokenAndCorruptedCursorWithoutLeakingCredentials() async {
        let transport = FakeTransport { _ in
            Issue.record("Transport must not be called when token or cursor is invalid")
            throw URLError(.cancelled)
        }

        let emptyTokenSource = NotionSource(token: "   ", send: { try await transport.send($0) })
        await #expect(throws: NotionSource.Error.emptyToken) {
            _ = try await emptyTokenSource.page(database: Self.dbUUID, since: nil, cursor: nil)
        }

        let validSource = NotionSource(token: "tok", send: { try await transport.send($0) })
        await #expect(throws: NotionSource.Error.self) {
            _ = try await validSource.page(database: Self.dbUUID, since: nil, cursor: "v1:not-valid-base64!!!")
        }
        #expect(await transport.records.isEmpty)
    }
}
