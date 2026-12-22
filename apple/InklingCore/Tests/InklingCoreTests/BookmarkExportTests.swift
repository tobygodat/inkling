import Foundation
import Testing
@testable import InklingCore

@Test func parsesInstapaperCSVWithBOMFoldersArchiveTagsAndMultilineQuotes() throws {
    let csv = """
    \u{FEFF}URL,Title,Selection,Folder,Timestamp,Tags
    https://EXAMPLE.org/essays/craft#top,"Craft, ""Care"", and Clarity","Line one with , comma
    Line two with ""quoted"" text",Unread,1711929600,"design, writing"
    https://example.org/done,"Finished Piece","",Archive,1711929700,history
    https://example.org/deep,"Deep Work\r
    Notes","",Essays,1711929800,"focus, Reading, focus"
    https://example.org/fav,"Favorite Essay","",Starred,1711929900,"[]"
    https://example.org/json-tags,"Tagged Essay","",Essays,1711929950,"[""swift"", ""craft""]"
    https://example.org/untitled,"","",Unread,1711930000,""
    javascript:alert(1),"Bookmarklet","",Unread,1711930100,""
    https://user:secret@example.org/private,"Credentialed","",Unread,1711930200,""
    not-a-url,"Bad Row","",Unread,1711930300,""
    """

    let entries = try BookmarkExport.parse(Data(csv.utf8))
    #expect(entries.count == 6)

    #expect(entries[0].url?.absoluteString == "https://example.org/essays/craft")
    #expect(entries[0].title == #"Craft, "Care", and Clarity"#)
    #expect(entries[0].collection == nil)
    #expect(entries[0].archived == false)
    #expect(entries[0].tags == ["design", "writing"])
    #expect(entries[0].format == .article)

    #expect(entries[1].url?.absoluteString == "https://example.org/done")
    #expect(entries[1].title == "Finished Piece")
    #expect(entries[1].collection == nil)
    #expect(entries[1].archived == true)
    #expect(entries[1].tags == ["history"])

    #expect(entries[2].url?.absoluteString == "https://example.org/deep")
    #expect(entries[2].title == "Deep Work Notes")
    #expect(entries[2].collection == "Essays")
    #expect(entries[2].archived == false)
    #expect(entries[2].tags == ["focus", "Reading"])

    #expect(entries[3].url?.absoluteString == "https://example.org/fav")
    #expect(entries[3].collection == "Starred")
    #expect(entries[3].archived == false)
    #expect(entries[3].tags.isEmpty)

    #expect(entries[4].url?.absoluteString == "https://example.org/json-tags")
    #expect(entries[4].collection == "Essays")
    #expect(entries[4].tags == ["swift", "craft"])

    #expect(entries[5].url?.absoluteString == "https://example.org/untitled")
    #expect(entries[5].title == "https://example.org/untitled")
    #expect(entries[5].collection == nil)
    #expect(entries[5].archived == false)
}

@Test func parsesRaindropCSVWithNestedFoldersAndHTMLInsideExcerpts() throws {
    let csv = """
    id,title,note,excerpt,url,folder,tags,created
    101,"Swift Concurrency","See <a href=""https://fake.example/not-a-bookmark"">quote</a>
    second note line","An excerpt with ""quotes"" and, commas",https://swift.example/concurrency,"Reading / Swift","swift, ios, Swift",2026-01-10T12:00:00Z
    102,"Unsorted Item","","",https://swift.example/unsorted,"",reading,2026-01-11T12:00:00Z
    103,"Explicit Unsorted","","",https://swift.example/unsorted-2,Unsorted,"",2026-01-12T12:00:00Z
    104,"Short Row"
    105,"Unsafe File","","",file:///etc/passwd,System,"",2026-01-13T12:00:00Z
    """

    let entries = try BookmarkExport.parse(Data(csv.utf8))
    #expect(entries.count == 3)

    #expect(entries[0].url?.absoluteString == "https://swift.example/concurrency")
    #expect(entries[0].title == "Swift Concurrency")
    #expect(entries[0].collection == "Reading / Swift")
    #expect(entries[0].tags == ["swift", "ios"])
    #expect(entries[0].archived == false)

    #expect(entries[1].url?.absoluteString == "https://swift.example/unsorted")
    #expect(entries[1].collection == nil)
    #expect(entries[1].tags == ["reading"])

    #expect(entries[2].url?.absoluteString == "https://swift.example/unsorted-2")
    #expect(entries[2].collection == nil)
    #expect(entries[2].tags.isEmpty)
}

@Test func parsesNetscapeHTMLBookmarksWithNestedFoldersEntitiesIconsAndUnsafeLinks() throws {
    let icon = String(repeating: "A", count: 4_096)
    let html = """
    <!DOCTYPE NETSCAPE-Bookmark-file-1>
    <!-- <A HREF="https://commented.example/ignored">Should Not Appear</A> -->
    <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
    <TITLE>Bookmarks</TITLE>
    <H1>Bookmarks</H1>
    <script>var s = '<a href="https://script.example/ignored">No</a>';</script>
    <DL><p>
        <DT><A HREF="https://root.example/home?a=1&amp;b=2" ADD_DATE="1700000000" ICON="data:image/png;base64,\(icon)">Root &amp; Home</A>
        <DT><H3 ADD_DATE="1700000000" PERSONAL_TOOLBAR_FOLDER="true">Bookmarks Bar</H3>
        <DL><p>
            <DT><A HREF="javascript:(function(){alert(1)})()">Bookmarklet</A>
            <DT><A HREF="chrome://settings">Settings</A>
            <DT><A HREF="place:sort=8&amp;maxResults=10">Most Visited</A>
            <DT><A HREF="https://bar.example/one" TAGS="news, tech &amp; craft">One &mdash; First&#39;s &#x201C;Pick&#x201D;</A>
            <DT><H3 FOLDED>Design &amp; Craft</H3>
            <DL><p>
                <DT><A HREF='https://nested.example/two'>Two <b>Bold</b></A>
            </DL><p>
        </DL><p>
        <DT><H3>Empty Folder</H3>
        <DL><p>
        </DL><p>
        <DT><H3>Unsorted</H3>
        <DL><p>
            <DT><A HREF="https://unsorted.example/zero">Unsorted Link</A>
        </DL><p>
        <DT><H3>Reading List</H3>
        <DD>Saved for weekend reading
        <DL><p>
            <DT><A HREF="https://reading.example/three"></A>
        </DL><p>
    </DL><p>
    """

    let entries = try BookmarkExport.parse(Data(html.utf8))
    #expect(entries.count == 5)

    #expect(entries[0].url?.absoluteString == "https://root.example/home?a=1&b=2")
    #expect(entries[0].title == "Root & Home")
    #expect(entries[0].collection == nil)
    #expect(entries[0].archived == false)

    #expect(entries[1].url?.absoluteString == "https://bar.example/one")
    #expect(entries[1].title == "One \u{2014} First's \u{201C}Pick\u{201D}")
    #expect(entries[1].collection == "Bookmarks Bar")
    #expect(entries[1].tags == ["news", "tech & craft"])

    #expect(entries[2].url?.absoluteString == "https://nested.example/two")
    #expect(entries[2].title == "Two Bold")
    #expect(entries[2].collection == "Bookmarks Bar / Design & Craft")

    #expect(entries[3].url?.absoluteString == "https://unsorted.example/zero")
    #expect(entries[3].title == "Unsorted Link")
    #expect(entries[3].collection == nil)

    #expect(entries[4].url?.absoluteString == "https://reading.example/three")
    #expect(entries[4].title == "https://reading.example/three")
    #expect(entries[4].collection == "Reading List")
}

@Test func parsesInstapaperAndPocketStyleHTMLSections() throws {
    let html = """
    <!DOCTYPE html>
    <html>
    <head><title>Export</title></head>
    <body>
        <h1>Unread</h1>
        <ol>
            <li><a href="https://example.org/unread" tags="inbox,swift">Unread Story</a></li>
        </ol>
        <h1>Read Archive</h1>
        <ul>
            <li><a href="https://example.org/archived" tags="done">Archived Story</a></li>
        </ul>
        <h1>Longform</h1>
        <ol>
            <li><a href="https://example.org/long">Long Essay</a></li>
        </ol>
    </body>
    </html>
    """

    let entries = try BookmarkExport.parse(Data(html.utf8))
    #expect(entries.count == 3)

    #expect(entries[0].url?.absoluteString == "https://example.org/unread")
    #expect(entries[0].collection == nil)
    #expect(entries[0].archived == false)
    #expect(entries[0].tags == ["inbox", "swift"])

    #expect(entries[1].url?.absoluteString == "https://example.org/archived")
    #expect(entries[1].collection == nil)
    #expect(entries[1].archived == true)
    #expect(entries[1].tags == ["done"])

    #expect(entries[2].url?.absoluteString == "https://example.org/long")
    #expect(entries[2].collection == "Longform")
    #expect(entries[2].archived == false)
}

@Test func parsesPlainTextURLListsAndSkipsMalformedOrUnsafeLines() throws {
    let text = [
        "\u{FEFF}# My reading links",
        "",
        "  https://EXAMPLE.org/first,with,commas#frag  ",
        "http://example.org/second",
        "not a link at all",
        "https://example.org/ bad space",
        "https://one.example https://two.example",
        "javascript:alert(1)",
        "file:///private/tmp/secret",
        "data:text/html,<h1>hi</h1>",
        "inkling://internal",
        "https://alice:hunter2@example.org/secret",
    ].joined(separator: "\r\n")

    let entries = try BookmarkExport.parse(Data(text.utf8))
    #expect(entries.count == 2)
    #expect(entries[0].url?.absoluteString == "https://example.org/first,with,commas")
    #expect(entries[0].title == "https://example.org/first,with,commas")
    #expect(entries[0].collection == nil)
    #expect(entries[0].tags.isEmpty)
    #expect(entries[0].archived == false)
    #expect(entries[1].url?.absoluteString == "http://example.org/second")
}

@Test func deduplicatesAndProducesStableIDsAcrossFormatsAndMergesMetadata() throws {
    let csv = """
    URL,Title,Selection,Folder,Timestamp,Tags
    https://example.org/article#top,"","",Unread,1700000000,swift
    HTTPS://EXAMPLE.ORG/article#bottom,"Real Title","",Archive,1700000001,"reading, Swift"
    https://example.org/article,"Another Title","",Starred,1700000002,favorite
    """
    let html = """
    <!DOCTYPE NETSCAPE-Bookmark-file-1>
    <DL><p>
        <DT><A HREF="https://example.org/article#section">HTML Title</A>
    </DL><p>
    """
    let txt = "https://EXAMPLE.org/article\n"

    let csvEntries = try BookmarkExport.parse(Data(csv.utf8))
    let htmlEntries = try BookmarkExport.parse(Data(html.utf8))
    let txtEntries = try BookmarkExport.parse(Data(txt.utf8))

    let merged = try #require(csvEntries.first)
    #expect(csvEntries.count == 1)
    #expect(merged.title == "Real Title")
    #expect(merged.archived == true)
    #expect(merged.collection == "Starred")
    #expect(merged.tags == ["swift", "reading", "favorite"])
    #expect(!merged.id.isEmpty)
    #expect(merged.id == htmlEntries.first?.id)
    #expect(merged.id == txtEntries.first?.id)
}

@Test func handlesMalformedInputsAndBoundsProcessingSafely() throws {
    #expect(try BookmarkExport.parse(Data()).isEmpty)
    #expect(try BookmarkExport.parse(Data("\u{FEFF}   \r\n\t ".utf8)).isEmpty)

    let invalidUTF8 = Data([0xFF, 0xFE, 0x00, 0x41])
    #expect(throws: BookmarkExport.Error.invalidUTF8) {
        _ = try BookmarkExport.parse(invalidUTF8)
    }

    let oversized = Data(repeating: 0x61, count: BookmarkExport.maxBytes + 1)
    #expect(throws: BookmarkExport.Error.tooLarge) {
        _ = try BookmarkExport.parse(oversized)
    }

    // Unterminated quote at EOF does not loop or lose earlier valid rows.
    let unterminatedCSV = """
    URL,Title,Folder
    https://example.org/ok,"Valid Title",Essays
    https://example.org/cut,"Unterminated quote
    """
    let partial = try BookmarkExport.parse(Data(unterminatedCSV.utf8))
    #expect(partial.count == 2)
    #expect(partial[0].title == "Valid Title")
    #expect(partial[1].title == "Unterminated quote")

    // Sliced Data with non-zero startIndex and UTF-8 BOM parses cleanly.
    let prefixed = Data("XX\u{FEFF}URL,Title,Folder\nhttps://example.org/slice,Sliced,Archive\n".utf8)
    let sliced = prefixed.dropFirst(2)
    let slicedEntries = try BookmarkExport.parse(sliced)
    #expect(slicedEntries.count == 1)
    #expect(slicedEntries[0].title == "Sliced")
    #expect(slicedEntries[0].archived == true)

    // Deeply nested HTML and pathological entity/tag spam stay bounded and linear.
    let deepOpen = String(repeating: "<DT><H3>F</H3><DL><p>", count: 200)
    let deepClose = String(repeating: "</DL><p>", count: 200)
    let ampSpam = String(repeating: "&", count: 5_000)
    let ltSpam = String(repeating: "<", count: 5_000)
    let pathologicalHTML = "<!DOCTYPE NETSCAPE-Bookmark-file-1>\(deepOpen)<DT><A HREF=\"https://example.org/deep\">\(ampSpam)\(ltSpam)</A>\(deepClose)"
    let deepEntries = try BookmarkExport.parse(Data(pathologicalHTML.utf8))
    let deep = try #require(deepEntries.first)
    #expect(deep.url?.absoluteString == "https://example.org/deep")
    #expect((deep.collection?.count ?? 0) <= 256)
    #expect(deep.title.count <= 512)

    // Entry count is bounded by maxEntries.
    var manyLines = ""
    manyLines.reserveCapacity((BookmarkExport.maxEntries + 50) * 32)
    for i in 0..<(BookmarkExport.maxEntries + 50) {
        manyLines.append("https://example.org/p/\(i)\n")
    }
    let bounded = try BookmarkExport.parse(Data(manyLines.utf8))
    #expect(bounded.count == BookmarkExport.maxEntries)
}
