import Foundation
import Testing
@testable import InklingCore

@Test func syncReadsEveryPageIncludingEmptyOnesAndStopsOnACursorLoop() async throws {
    let pages = SourcePages { cursor in
        guard let cursor else { return SourcePage(entries: [], next: "after-child-notes") }
        return SourcePage(entries: [.init(id: cursor, title: "Article", url: nil)])
    }
    var ids: [String] = []
    for try await page in pages { ids.append(contentsOf: page.entries.map(\.id)) }
    #expect(ids == ["after-child-notes"])
    var loop = SourcePages { cursor in
        SourcePage(entries: [], next: cursor == "1" ? "2" : "1")
    }.makeAsyncIterator()
    _ = try await loop.next()
    _ = try await loop.next()
    await #expect(throws: SourceFailure.self) { try await loop.next() }
}

@Test func progressWritesRequireOptInAndAreLimitedToTheReadwiseDocument() async throws {
    let sync = SourceProgress { request in
        #expect(request.url?.absoluteString == "https://readwise.io/api/v3/update/xyz/")
        #expect(request.httpMethod == "PATCH")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Token fake")
        let body = try JSONDecoder().decode([String: Float].self, from: try #require(request.httpBody))
        #expect(body == ["reading_progress": 0.72])
        return Data()
    }
    var account = SourceConnection(kind: .readwise, name: "Reader")
    #expect(try await sync.push(0.72, id: "xyz", source: account, token: "fake") == false)
    account.sendProgress = true
    #expect(try await sync.push(0.72, id: "xyz", source: account, token: "fake"))
    await #expect(throws: SourceFailure.self) { try await sync.push(1, id: "../escape", source: account, token: "fake") }
    let unsafe = URL(string: "https://untrusted.example/secret")!
    var request = URLRequest(url: unsafe)
    request.setValue("Token fake", forHTTPHeaderField: "Authorization")
    #expect(!SourceNetwork.permits(request))
    #expect(SourceNetwork.permits(URLRequest(url: unsafe)))
}

@Test func restoringAReaderPagePreservesExistingDataAndRoutesOnlyNewCopies() throws {
    let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    let library = try Library.open(data: path.path)
    let url = try #require(URL(string: "https://tide.example/shore"))
    let text = String(repeating: "Sea spray falls far above the high water mark. ", count: 16)
    let entry = SourceEntry(id: "r1", title: "The shore", url: url, html: "<p>\(text)</p>", tags: ["Ocean"], archived: true, progress: 0.42)
    var index = try SourceCatalog.load(at: path)
    let connection = SourceConnection(kind: .readwise, name: "Reader", destination: .library)
    index.connections.append(connection)
    let importPage = SourceLibrary(library: library)
    let saved = try importPage.insert(entry, from: connection, pictures: NoPictures())
    #expect(saved.added)
    let stored = try #require(library.items().first)
    #expect(stored.archived > 0 && abs(stored.progress - 0.42) < 0.001)
    #expect(stored.title == "The shore")
    index.record(saved, entry: entry, from: connection)
    try library.setArchived(id: stored.id, archived: false)
    try library.setPosition(id: stored.id, chapter: 0, fraction: 0.66)
    let other = SourceConnection(kind: .raindrop, name: "Bookmarks", destination: .inbox)
    index.connections.append(other)
    let repeatSave = SourceEntry(id: "b", title: "Different", url: URL(string: url.absoluteString + "?utm_medium=reader#footnote"), archived: true, progress: 0.97)
    let reused = try importPage.insert(repeatSave, from: other, pictures: NoPictures())
    #expect(!reused.added)
    index.record(reused, entry: repeatSave, from: other)
    try index.save(at: path)
    let after = try SourceCatalog.load(at: path)
    let final = try #require(library.items().first)
    #expect(library.items().count == 1 && final.id == stored.id && final.title == stored.title)
    #expect(final.archived == 0 && abs(final.progress - 0.66) < 0.001)
    #expect(after.destinations[final.id] == .library)
    #expect(after.items(for: connection.id) == [stored.id])
    #expect(after.items(for: other.id) == [stored.id])
    #expect(after.tags(for: connection.id, item: final.id) == ["Ocean"])
    let feed = SourceConnection(kind: .lessWrong, name: "Curated")
    index.record(reused, entry: repeatSave, from: feed)
    #expect(index.channels[final.id] == nil, "Seeing a manual save in a feed must not refile it")
    index.record(.init(id: "new", added: true, progress: 0), entry: entry, from: feed)
    #expect(index.channels["new"] == .feed)
}

@Test func importedHighlightsAreDistinctFromLocalMarksAndRetainNotesOffline() throws {
    let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    let source = SourceConnection(kind: .readwise, name: "Reader")
    var index = SourceCatalog()
    let first = SourceMark(id: "1", text: "A sentence", note: "My note")
    let second = SourceMark(id: "2", text: "Another passage")
    var entry = SourceEntry(id: "book", title: "A Kindle book", url: nil, format: .highlights, highlights: [first, second])
    index.collect(entry, from: source)
    entry.highlights = [SourceMark(id: "1", text: first.text, note: "A revised note")]
    index.collect(entry, from: source)
    try index.save(at: path)
    let saved = try SourceCatalog.load(at: path)
    #expect(saved.notebooks.count == 1)
    let page = try #require(saved.notebooks.values.first)
    #expect(page.marks.count == 2)
    #expect(page.marks.first(where: { $0.id == "1" })?.note == "A revised note")
    #expect(saved.destinations.isEmpty)
    let prefix = "A wave 🌊 and a café. "
    let content = prefix + first.text + "\n" + second.text + "\n" + second.text
    let book = Book(id: "b", title: "A Kindle book", author: nil, kind: .epub, source: nil,
                    chapters: [.init(title: "Coast", label: "Coast", text: content)])
    let passage = try #require(first.passage(in: book))
    #expect(passage.start == prefix.utf8.count)
    #expect(passage.end == (prefix + first.text).utf8.count)
    #expect(second.passage(in: book) == nil, "Repeated text is ambiguous")
    #expect(SourceMark(id: "3", text: "Edited since import").passage(in: book) == nil)
}

@Test func providerFindsOlderTrackedLinksWithoutRefetchingOrMovingTheReader() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let library = try Library.open(data: folder.path)
    let address = "https://shore.example/coast?id=1"
    let html = "<article><p>" + String(repeating: "The tide ebbs, pools remain among the rocks. ", count: 14) + "</p></article>"
    let old = try library.saveArticle(url: address + "&utm_medium=social", html: html, fetcher: NoPictures())
    try library.setPosition(id: old.id, chapter: 0, fraction: 0.41)
    let source = SourceConnection(kind: .readwise, name: "Reader")
    let importPage = SourceImporter(library: library, send: { _ in throw URLError(.badURL) }, pictures: NoPictures())
    let copy = SourceEntry(id: "shore", title: "A newer title", url: URL(string: address), html: html, archived: true, progress: 0.8)
    let result = try await importPage.bringIn(copy, from: source, token: "sample", previous: nil)
    #expect(result.id == old.id && !result.added)
    #expect(library.items().count == 1)
    var catalog = SourceCatalog()
    catalog.record(result, entry: copy, from: source)
    let reference = try #require(catalog.references.values.first)
    let reading = try await importPage.bringIn(copy, from: source, token: "sample", previous: reference, reading: true)
    #expect(abs(reading.progress - 0.41) < 0.001)
    try library.setPosition(id: old.id, chapter: 0, fraction: 0.52)
    let changed = try await importPage.bringIn(copy, from: source, token: "sample", previous: reference)
    #expect(abs(changed.progress - 0.52) < 0.001)
    catalog.record(changed, entry: copy, from: source)
    let savedReference = try #require(catalog.references.values.first)
    #expect(savedReference.progress == reference.progress, "A pull must not acknowledge a local change that hasn't been sent")
    let repeated = try await importPage.bringIn(copy, from: source, token: "sample", previous: savedReference)
    #expect(abs(repeated.progress - 0.52) < 0.001)
    #expect(library.existingItem(id: old.id)?.archived == 0)

    // Reconnecting reads everything again. The place was never the provider's to move.
    try library.setPosition(id: old.id, chapter: 0, fraction: 0.41)
    let reconnected = try await importPage.bringIn(copy, from: source, token: "sample", previous: reference)
    #expect(abs(reconnected.progress - 0.41) < 0.001)

    // An article the provider brought in still follows it until it's read here.
    let theirs = SourceEntry(id: "dune", title: "Dunes", url: URL(string: "https://shore.example/dunes"), html: html, progress: 0.2)
    let added = try await importPage.bringIn(theirs, from: source, token: "sample", previous: nil)
    catalog.record(added, entry: theirs, from: source)
    let again = try await importPage.bringIn(theirs, from: source, token: "sample",
                                             previous: catalog.references[catalog.key(theirs, from: source)])
    catalog.record(again, entry: theirs, from: source)
    let followed = try #require(catalog.references[catalog.key(theirs, from: source)])
    let ahead = SourceEntry(id: "dune", title: "Dunes", url: theirs.url, html: html, progress: 0.7)
    let pulled = try await importPage.bringIn(ahead, from: source, token: "sample", previous: followed)
    #expect(added.added && abs(pulled.progress - 0.7) < 0.001)
}

@Test func aReaderNewsletterWithoutAnExternalURLStillSavesItsTextOffline() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let library = try Library.open(data: folder.path)
    let source = SourceConnection(kind: .readwise, name: "Reader")
    let importPage = SourceImporter(library: library, send: { request in
        #expect(request.url?.host == "readwise.io")
        return Data(#"{"results":[{"id":"letter01","title":"Low water","source_url":"mailto:letters@example.org","category":"email","html_content":"<p>The familiar coast looks entirely different at low tide. On the other side of the harbor the ferry is preparing to leave for the islands.</p>"}]}"#.utf8)
    }, pictures: NoPictures())
    let page = try await importPage.page(for: source, token: "sample")
    let letter = try #require(page.entries.first)
    let saved = try await importPage.bringIn(letter, from: source, token: "sample", previous: nil)
    var index = SourceCatalog()
    index.record(saved, entry: letter, from: source)
    #expect(index.channels[saved.id] == .newsletter)
    let book = try library.book(id: saved.id)
    #expect(book.source?.url == "https://read.readwise.io/read/letter01")
    #expect(book.chapters.first?.text.contains("ferry") == true)
}

@Test func providerTokensAndSignedDownloadLinksNeverEnterTheLibraryIndex() throws {
    var index = SourceCatalog()
    let link = SourceConnection(kind: .readwise, name: "Reader")
    let document = SourceEntry(id: "doc", title: "Reading", url: nil, format: .epub,
                               fileURL: URL(string:"https://example.org/book?signature=private"), progress: 0.44)
    index.record(.init(id: "book", added: true, progress: 0.44), entry: document, from: link)
    #expect(!String(decoding: try JSONEncoder().encode(index), as: UTF8.self).contains("signature"))
    #expect(index.references.values.first?.readerID == "doc")
    let chapters = SourceLibrary.position(1.0, chapters: 3)
    #expect(chapters.chapter == 2 && chapters.fraction == 1)
    #expect(SourceLibrary.position(0.5, chapters: 3).chapter == 1)
}
