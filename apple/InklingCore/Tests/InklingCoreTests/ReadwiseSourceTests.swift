import Foundation
import Synchronization
import Testing
@testable import InklingCore

@Suite("ReadwiseSource")
struct ReadwiseSourceTests {
    private static let testToken = "rw-secret-token-9f8e7d6c5b4a"

    private final class RecordedRequests: Sendable {
        private let storage = Mutex<[URLRequest]>([])

        func append(_ request: URLRequest) {
            storage.withLock { $0.append(request) }
        }

        var all: [URLRequest] {
            storage.withLock { $0 }
        }
    }

    private static func queryMap(_ request: URLRequest) throws -> [String: String] {
        let url = try #require(request.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        var result: [String: String] = [:]
        for item in components.queryItems ?? [] {
            result[item.name] = item.value ?? ""
        }
        return result
    }

    private static func assertReadwiseGet(_ request: URLRequest, path: String, token: String = testToken) throws {
        #expect(request.httpMethod == "GET")
        let url = try #require(request.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "https")
        #expect(components.host == "readwise.io")
        #expect(components.path == path)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Token \(token)")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
    }

    @Test func readerFullBackfillPaginatesIncludesOlderItemsAndMapsMetadata() async throws {
        let recorded = RecordedRequests()
        let page1JSON = """
        {
          "count": 6,
          "nextPageCursor": "cur+page/2==",
          "results": [
            {
              "id": "doc-old-archive",
              "url": "https://read.readwise.io/read/doc-old-archive",
              "source_url": "https://example.org/2019/old-essay",
              "title": "An Old Archived Essay",
              "author": "Ada Lovelace",
              "category": "article",
              "location": "archive",
              "saved_at": "2019-04-12T10:00:00Z",
              "updated_at": "2020-01-05T08:30:00Z",
              "reading_progress": 1.0,
              "html_content": "<article><p>Analytical engine notes.</p></article>",
              "tags": {
                "computing": { "name": "Computing", "type": "manual", "created": 1700000000 },
                "history": {},
                "classic": null
              },
              "parent_id": null
            },
            {
              "id": "doc-feed-item",
              "url": "https://read.readwise.io/read/doc-feed-item",
              "source_url": "mailto:newsletter@example.org",
              "title": "Weekly Dispatch",
              "author": "  ",
              "category": "email",
              "location": "feed",
              "reading_progress": 0.35,
              "html_content": "<div><p>Fresh newsletter</p></div>",
              "tags": ["newsletter", "newsletter", "  "],
              "parent_id": null
            },
            {
              "id": "hl-child-1",
              "url": "https://read.readwise.io/read/hl-child-1",
              "source_url": "https://example.org/2019/old-essay",
              "title": "Highlight snippet",
              "category": "highlight",
              "location": null,
              "parent_id": "doc-old-archive",
              "html_content": "<p>Should never become an article</p>"
            },
            {
              "id": "note-child-1",
              "url": "https://read.readwise.io/read/note-child-1",
              "category": "note",
              "parent_id": "hl-child-1"
            },
            {
              "id": "child-without-highlight-category",
              "url": "https://read.readwise.io/read/child-without-highlight-category",
              "category": "article",
              "parent_id": "doc-old-archive"
            }
          ]
        }
        """

        let page2JSON = """
        {
          "count": 2,
          "nextPageCursor": null,
          "results": [
            {
              "id": "doc-pdf-1",
              "url": "https://read.readwise.io/read/doc-pdf-1",
              "source_url": null,
              "title": "Design Systems Monograph",
              "author": "Dieter Rams",
              "category": "pdf",
              "location": "later",
              "reading_progress": 0.42,
              "html_content": "   ",
              "tags": {}
            },
            {
              "id": "doc-epub-1",
              "url": "https://read.readwise.io/read/doc-epub-1",
              "source_url": "javascript:alert(1)",
              "title": "",
              "category": "epub",
              "location": "shortlist",
              "reading_progress": 1.4,
              "raw_source_url": "https://s3.amazonaws.com/readwise-bucket/doc-epub-1.epub?sig=abc"
            }
          ]
        }
        """

        let source = ReadwiseSource(token: "  \(Self.testToken)\n") { request in
            recorded.append(request)
            let query = try Self.queryMap(request)
            if query["pageCursor"] == nil {
                return Data(page1JSON.utf8)
            }
            return Data(page2JSON.utf8)
        }

        let first = try await source.reader(since: nil, cursor: nil)
        #expect(first.next == "cur+page/2==")
        #expect(first.entries.count == 2)

        let archived = first.entries[0]
        #expect(archived.id == "doc-old-archive")
        #expect(archived.title == "An Old Archived Essay")
        #expect(archived.author == "Ada Lovelace")
        #expect(archived.url?.absoluteString == "https://example.org/2019/old-essay")
        #expect(archived.format == .article)
        #expect(archived.archived == true)
        #expect(archived.collection == "archive")
        #expect(archived.progress == 1.0)
        #expect(archived.html == "<article><p>Analytical engine notes.</p></article>")
        #expect(archived.tags == ["Computing", "classic", "history"])
        #expect(archived.fileURL == nil)

        let feed = first.entries[1]
        #expect(feed.id == "doc-feed-item")
        #expect(feed.title == "Weekly Dispatch")
        #expect(feed.author == nil)
        // Non-web source_url falls back to Reader URL
        #expect(feed.url?.absoluteString == "https://read.readwise.io/read/doc-feed-item")
        #expect(feed.format == .article)
        #expect(feed.archived == false)
        #expect(feed.collection == "feed")
        #expect(feed.progress == 0.35)
        #expect(feed.tags == ["newsletter"])

        let second = try await source.reader(since: nil, cursor: first.next)
        #expect(second.next == nil)
        #expect(second.entries.count == 2)

        let pdf = second.entries[0]
        #expect(pdf.id == "doc-pdf-1")
        #expect(pdf.format == .pdf)
        #expect(pdf.archived == false)
        #expect(pdf.collection == "later")
        #expect(pdf.url?.absoluteString == "https://read.readwise.io/read/doc-pdf-1")
        #expect(pdf.html == nil)
        #expect(pdf.fileURL == nil)
        #expect(pdf.progress == 0.42)

        let epub = second.entries[1]
        #expect(epub.id == "doc-epub-1")
        #expect(epub.title == "Untitled")
        #expect(epub.format == .epub)
        #expect(epub.collection == "shortlist")
        // Unsafe javascript: source_url rejected; falls back to Reader URL
        #expect(epub.url?.absoluteString == "https://read.readwise.io/read/doc-epub-1")
        #expect(epub.progress == 1.0)
        #expect(epub.fileURL?.absoluteString == "https://s3.amazonaws.com/readwise-bucket/doc-epub-1.epub?sig=abc")

        let requests = recorded.all
        #expect(requests.count == 2)
        try Self.assertReadwiseGet(requests[0], path: "/api/v3/list/")
        let q0 = try Self.queryMap(requests[0])
        #expect(q0["withHtmlContent"] == "true")
        #expect(q0["withRawSourceUrl"] == nil)
        #expect(q0["updatedAfter"] == nil)
        #expect(q0["pageCursor"] == nil)
        #expect(q0["location"] == nil)
        #expect(q0["category"] == nil)

        try Self.assertReadwiseGet(requests[1], path: "/api/v3/list/")
        let rawQuery = try #require(requests[1].url?.query)
        #expect(rawQuery.contains("pageCursor=cur%2Bpage%2F2%3D%3D"))
        let q1 = try Self.queryMap(requests[1])
        #expect(q1["pageCursor"] == "cur+page/2==")
    }

    @Test func readerIncrementalSyncSendsUpdatedAfterAndPreservesCursorAcrossFilteredPages() async throws {
        let recorded = RecordedRequests()
        let since = Date(timeIntervalSince1970: 1_710_000_000.85) // 2024-03-09T16:00:00Z floored
        let onlyHighlightsPage = """
        {
          "count": 1,
          "nextPageCursor": "after-highlights",
          "results": [
            { "id": "hl-1", "category": "highlight", "parent_id": "doc-1" }
          ]
        }
        """

        let source = ReadwiseSource(token: Self.testToken) { request in
            recorded.append(request)
            return Data(onlyHighlightsPage.utf8)
        }

        let page = try await source.reader(since: since, cursor: nil)
        #expect(page.entries.isEmpty)
        #expect(page.next == "after-highlights")

        let req = try #require(recorded.all.first)
        let query = try Self.queryMap(req)
        #expect(query["updatedAfter"] == "2024-03-09T16:00:00Z")
        #expect(query["withHtmlContent"] == "true")
    }

    @Test func fileURLResolvesSingleDocumentLazilyAndValidatesURL() async throws {
        let recorded = RecordedRequests()
        let source = ReadwiseSource(token: Self.testToken) { request in
            recorded.append(request)
            let query = try Self.queryMap(request)
            switch query["id"] {
            case "epub-ok":
                return Data("""
                {
                  "count": 1,
                  "nextPageCursor": null,
                  "results": [
                    {
                      "id": "epub-ok",
                      "category": "epub",
                      "raw_source_url": "https://s3.amazonaws.com/readwise/epub-ok.epub?X-Amz-Credential=AKIA%2F20261221%2Fus-east-1%2Fs3%2Faws4_request&X-Amz-Expires=3600&X-Amz-Signature=deadbeef"
                    }
                  ]
                }
                """.utf8)
            case "preview-restricted":
                return Data("""
                {
                  "count": 1,
                  "nextPageCursor": null,
                  "results": [
                    { "id": "preview-restricted", "category": "epub", "raw_source_url": "" }
                  ]
                }
                """.utf8)
            case "http-unsafe":
                return Data("""
                {
                  "count": 1,
                  "nextPageCursor": null,
                  "results": [
                    { "id": "http-unsafe", "category": "pdf", "raw_source_url": "http://insecure.example/book.pdf" }
                  ]
                }
                """.utf8)
            case "cred-unsafe":
                return Data("""
                {
                  "count": 1,
                  "nextPageCursor": null,
                  "results": [
                    { "id": "cred-unsafe", "category": "pdf", "raw_source_url": "https://user:pass@s3.example/book.pdf" }
                  ]
                }
                """.utf8)
            default:
                return Data(#"{"count": 0, "nextPageCursor": null, "results": []}"#.utf8)
            }
        }

        let resolved = try await source.fileURL(id: "epub-ok")
        #expect(resolved.absoluteString == "https://s3.amazonaws.com/readwise/epub-ok.epub?X-Amz-Credential=AKIA%2F20261221%2Fus-east-1%2Fs3%2Faws4_request&X-Amz-Expires=3600&X-Amz-Signature=deadbeef")

        let firstReq = try #require(recorded.all.first)
        try Self.assertReadwiseGet(firstReq, path: "/api/v3/list/")
        let query = try Self.queryMap(firstReq)
        #expect(query["id"] == "epub-ok")
        #expect(query["withRawSourceUrl"] == "true")
        #expect(query["withHtmlContent"] == nil)

        await #expect(throws: ReadwiseSource.Error.missingFileURL(id: "preview-restricted")) {
            _ = try await source.fileURL(id: "preview-restricted")
        }
        await #expect(throws: ReadwiseSource.Error.missingFileURL(id: "not-found")) {
            _ = try await source.fileURL(id: "not-found")
        }
        await #expect(throws: ReadwiseSource.Error.unsafeFileURL(id: "http-unsafe")) {
            _ = try await source.fileURL(id: "http-unsafe")
        }
        await #expect(throws: ReadwiseSource.Error.unsafeFileURL(id: "cred-unsafe")) {
            _ = try await source.fileURL(id: "cred-unsafe")
        }
        await #expect(throws: ReadwiseSource.Error.invalidDocumentID) {
            _ = try await source.fileURL(id: "  \n ")
        }
        await #expect(throws: ReadwiseSource.Error.invalidDocumentID) {
            _ = try await source.fileURL(id: "bad id\r\n")
        }
    }

    @Test func highlightsExportGroupsByBookAcrossDevicesExcludesInklingLoopsAndPaginates() async throws {
        let recorded = RecordedRequests()
        let page1JSON = """
        {
          "count": 4,
          "nextPageCursor": 42,
          "results": [
            {
              "user_book_id": 1001,
              "title": "The Timeless Way of Building",
              "author": "Christopher Alexander",
              "readable_title": "The Timeless Way of Building",
              "source": "kindle",
              "category": "books",
              "source_url": null,
              "unique_url": null,
              "readwise_url": "https://readwise.io/bookreview/1001",
              "book_tags": [
                { "id": 1, "name": "architecture" },
                { "id": 2, "name": "classics" }
              ],
              "is_deleted": false,
              "highlights": [
                {
                  "id": 5001,
                  "text": "There is one timeless way of building.",
                  "note": "Opening thesis",
                  "highlighted_at": "2018-06-15T14:22:10Z",
                  "is_deleted": false
                },
                {
                  "id": 5002,
                  "text": "Deleted highlight should be skipped.",
                  "is_deleted": true
                },
                {
                  "id": 5003,
                  "text": "A pattern language lives in people.",
                  "note": "   ",
                  "highlighted_at": null,
                  "created_at": "2018-06-16T09:05:30.618751+00:00",
                  "is_deleted": false
                }
              ]
            },
            {
              "user_book_id": 1002,
              "title": "Local Inkling Book",
              "author": "Toby",
              "source": "inkling",
              "category": "books",
              "readwise_url": "https://readwise.io/bookreview/1002",
              "highlights": [
                {
                  "id": 5100,
                  "text": "Uploaded by Inkling, must not loop back.",
                  "highlighted_at": "2026-01-01T00:00:00Z"
                }
              ]
            },
            {
              "user_book_id": 1003,
              "title": "Inkling: A History of Ideas",
              "author": "Other Author",
              "source": "ibooks",
              "category": "books",
              "readwise_url": "https://readwise.io/bookreview/1003",
              "book_tags": ["apple-books"],
              "highlights": [
                {
                  "id": 5201,
                  "text": "Book whose title says Inkling is still imported when source is Apple Books.",
                  "note": "Keep this",
                  "highlighted_at": "2023-09-01T12:00:00-05:00"
                },
                {
                  "id": 5202,
                  "text": "Per-highlight Inkling echo skipped.",
                  "source_type": "inkling",
                  "highlighted_at": "2023-09-02T12:00:00Z"
                }
              ]
            },
            {
              "user_book_id": 1004,
              "title": "Deleted Book",
              "source": "kindle",
              "category": "books",
              "is_deleted": true,
              "highlights": [
                { "id": 5301, "text": "Gone." }
              ]
            }
          ]
        }
        """

        let page2JSON = """
        {
          "count": 2,
          "nextPageCursor": null,
          "results": [
            {
              "user_book_id": 2001,
              "title": "Systems Thinking Essay",
              "author": "Donella Meadows",
              "source": "reader",
              "external_id": "01readerdocid999",
              "category": "articles",
              "source_url": "https://donellameadows.org/systems",
              "readwise_url": "https://readwise.io/bookreview/2001",
              "book_tags": [{ "id": 9, "name": "systems" }],
              "highlights": [
                {
                  "id": 6001,
                  "text": "Leverage points are places in a complex system.",
                  "note": "Revisit chapter 6",
                  "highlighted_at": "2025-11-20T18:45:00.250Z"
                }
              ]
            },
            {
              "user_book_id": 2002,
              "title": "",
              "readable_title": "Instapaper Saved Piece",
              "source": "instapaper",
              "category": null,
              "source_url": "",
              "unique_url": "https://journal.example/piece",
              "readwise_url": "https://readwise.io/bookreview/2002",
              "highlights": [
                {
                  "id": 6101,
                  "text": "Clarity comes from editing.",
                  "highlighted_at": "2024-02-01T08:00:00Z"
                },
                {
                  "id": 6101,
                  "text": "Duplicate highlight ID ignored.",
                  "highlighted_at": "2024-02-01T08:00:00Z"
                }
              ]
            },
            {
              "user_book_id": 2003,
              "title": "Reader URL Only",
              "source": "reader",
              "external_id": null,
              "unique_url": "https://read.readwise.io/read/01fromurlonly",
              "category": "articles",
              "highlights": [
                {
                  "id": 6201,
                  "text": "Matched via Reader URL.",
                  "updated_at": "2025-05-01T10:00:00Z"
                }
              ]
            },
            {
              "user_book_id": 2004,
              "title": "Inkling iOS Echo",
              "source": "Inkling_iOS",
              "category": "books",
              "highlights": [
                { "id": 6301, "text": "Should be excluded." }
              ]
            }
          ]
        }
        """

        let source = ReadwiseSource(token: Self.testToken) { request in
            recorded.append(request)
            let query = try Self.queryMap(request)
            if query["pageCursor"] == nil {
                return Data(page1JSON.utf8)
            }
            return Data(page2JSON.utf8)
        }

        let first = try await source.highlights(since: nil, cursor: nil)
        #expect(first.next == "42")
        #expect(first.entries.count == 2)

        let kindle = first.entries[0]
        #expect(kindle.id == "1001")
        #expect(kindle.format == .highlights)
        #expect(kindle.title == "The Timeless Way of Building")
        #expect(kindle.author == "Christopher Alexander")
        #expect(kindle.collection == "books")
        #expect(kindle.url?.absoluteString == "https://readwise.io/bookreview/1001")
        #expect(kindle.tags == ["architecture", "classics"])
        #expect(kindle.highlights.count == 2)
        #expect(kindle.highlights[0].id == "5001")
        #expect(kindle.highlights[0].text == "There is one timeless way of building.")
        #expect(kindle.highlights[0].note == "Opening thesis")
        #expect(kindle.highlights[0].made != nil)
        #expect(kindle.highlights[1].id == "5003")
        #expect(kindle.highlights[1].note == nil)
        #expect(kindle.highlights[1].made != nil)

        let appleBooks = first.entries[1]
        #expect(appleBooks.id == "1003")
        #expect(appleBooks.title == "Inkling: A History of Ideas")
        #expect(appleBooks.tags == ["apple-books"])
        #expect(appleBooks.highlights.count == 1)
        #expect(appleBooks.highlights[0].id == "5201")
        #expect(appleBooks.highlights[0].made != nil)

        let second = try await source.highlights(since: Date(timeIntervalSince1970: 1_700_000_000), cursor: first.next)
        #expect(second.next == nil)
        #expect(second.entries.count == 3)

        let readerDoc = second.entries[0]
        // Uses Reader document id (external_id) when available so highlights match Reader items
        #expect(readerDoc.id == "01readerdocid999")
        #expect(readerDoc.format == .highlights)
        #expect(readerDoc.collection == "articles")
        #expect(readerDoc.url?.absoluteString == "https://donellameadows.org/systems")
        #expect(readerDoc.highlights.count == 1)
        #expect(readerDoc.highlights[0].made != nil)

        let instapaper = second.entries[1]
        #expect(instapaper.id == "2002")
        #expect(instapaper.title == "Instapaper Saved Piece")
        #expect(instapaper.collection == "instapaper")
        #expect(instapaper.url?.absoluteString == "https://journal.example/piece")
        #expect(instapaper.highlights.count == 1)

        let readerURLOnly = second.entries[2]
        #expect(readerURLOnly.id == "01fromurlonly")
        #expect(readerURLOnly.url?.absoluteString == "https://read.readwise.io/read/01fromurlonly")
        #expect(readerURLOnly.highlights.count == 1)
        #expect(readerURLOnly.highlights[0].made != nil)

        let requests = recorded.all
        #expect(requests.count == 2)
        try Self.assertReadwiseGet(requests[0], path: "/api/v2/export/")
        #expect(try Self.queryMap(requests[0])["updatedAfter"] == nil)
        #expect(try Self.queryMap(requests[0])["pageCursor"] == nil)

        try Self.assertReadwiseGet(requests[1], path: "/api/v2/export/")
        let q1 = try Self.queryMap(requests[1])
        #expect(q1["pageCursor"] == "42")
        #expect(q1["updatedAfter"] == "2023-11-14T22:13:20Z")
    }

    @Test func skipsInvalidRowsGracefullyAndSurfacesActionableErrorsWithoutLeakingToken() async throws {
        let partialReaderJSON = """
        {
          "count": 3,
          "nextPageCursor": null,
          "results": [
            "corrupted-string-row",
            { "id": "", "title": "Missing ID" },
            {
              "id": "valid-after-bad",
              "url": "https://read.readwise.io/read/valid-after-bad",
              "title": "Survived",
              "category": "article",
              "location": "new"
            }
          ]
        }
        """

        let readerSource = ReadwiseSource(token: Self.testToken) { _ in Data(partialReaderJSON.utf8) }
        let readerPage = try await readerSource.reader(since: nil, cursor: nil)
        #expect(readerPage.entries.map(\.id) == ["valid-after-bad"])

        let partialExportJSON = """
        {
          "count": 3,
          "nextPageCursor": null,
          "results": [
            42,
            { "user_book_id": 10, "title": "Empty Book", "source": "kindle", "highlights": [] },
            {
              "user_book_id": 11,
              "title": "Valid Book",
              "source": "kindle",
              "category": "books",
              "highlights": [
                "bad-highlight",
                { "id": 1, "text": "   " },
                { "id": 2, "text": "Kept quote" }
              ]
            }
          ]
        }
        """

        let exportSource = ReadwiseSource(token: Self.testToken) { _ in Data(partialExportJSON.utf8) }
        let exportPage = try await exportSource.highlights(since: nil, cursor: nil)
        #expect(exportPage.entries.count == 1)
        #expect(exportPage.entries[0].id == "11")
        #expect(exportPage.entries[0].highlights.map(\.text) == ["Kept quote"])

        // Invalid top-level JSON surfaces actionable error and never leaks token
        let badJSONSource = ReadwiseSource(token: Self.testToken) { _ in Data("<html>bad gateway</html>".utf8) }
        do {
            _ = try await badJSONSource.reader(since: nil, cursor: nil)
            Issue.record("Expected invalidResponse error")
        } catch let error as ReadwiseSource.Error {
            #expect(!error.localizedDescription.contains(Self.testToken))
            #expect(!String(describing: error).contains(Self.testToken))
        }

        // Stalled pagination cursor throws instead of looping forever
        let stalledSource = ReadwiseSource(token: Self.testToken) { _ in
            Data(#"{"count": 0, "nextPageCursor": "same-cursor", "results": []}"#.utf8)
        }
        await #expect(throws: ReadwiseSource.Error.self) {
            _ = try await stalledSource.reader(since: nil, cursor: "same-cursor")
        }
        await #expect(throws: ReadwiseSource.Error.self) {
            _ = try await stalledSource.highlights(since: nil, cursor: "same-cursor")
        }

        // Invalid/injecting tokens fail before calling transport and redact source descriptions
        for badToken in ["", "   \n ", "token\r\nX-Injected: 1", "token with spaces"] {
            let called = RecordedRequests()
            let invalid = ReadwiseSource(token: badToken) { req in
                called.append(req)
                return Data()
            }
            #expect(!invalid.description.contains(badToken) || badToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            #expect(!invalid.debugDescription.contains(Self.testToken))
            await #expect(throws: ReadwiseSource.Error.invalidToken) {
                _ = try await invalid.reader(since: nil, cursor: nil)
            }
            await #expect(throws: ReadwiseSource.Error.invalidToken) {
                _ = try await invalid.highlights(since: nil, cursor: nil)
            }
            await #expect(throws: ReadwiseSource.Error.invalidToken) {
                _ = try await invalid.fileURL(id: "doc-1")
            }
            #expect(called.all.isEmpty)
        }

        let validSource = ReadwiseSource(token: Self.testToken) { _ in Data() }
        #expect(!validSource.description.contains(Self.testToken))
        #expect(!validSource.debugDescription.contains(Self.testToken))
    }

    @Test func propagatesTransportErrorsUnchanged() async {
        struct TransportFailure: Error, Equatable { let code: Int }
        let source = ReadwiseSource(token: Self.testToken) { _ in
            throw TransportFailure(code: 429)
        }
        await #expect(throws: TransportFailure(code: 429)) {
            _ = try await source.reader(since: nil, cursor: nil)
        }
        await #expect(throws: TransportFailure(code: 429)) {
            _ = try await source.highlights(since: nil, cursor: nil)
        }
    }
}
