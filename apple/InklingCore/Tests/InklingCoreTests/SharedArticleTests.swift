import Foundation
import Testing
@testable import InklingCore

@Test func onlyASingleUnambiguousWebLinkCanBeShared() throws {
    let url = try #require(SharedArticle(" https://EXAMPLE.org/read/me?x=7#middle\n"))
    #expect(url.url.absoluteString == "https://example.org/read/me?x=7")
    #expect(SharedArticle.fromText("A good read\nhttps://example.org/read/me?x=7#bottom") == url)
    #expect(SharedArticle.fromText("https://one.example https://two.example") == nil)
    #expect(SharedArticle.fromText("An article with no URL") == nil)
    for invalid in ["https://", "file:///private/tmp/foo", "javascript:alert(1)", "data:text/plain,Hello",
                    "https://person:password@example.org", "https://example.org/\nhttps://other.example/",
                    "inkling://secret", "https://example.org/ article"] {
        #expect(SharedArticle(invalid) == nil)
    }
}

@Test func aFailedImportStaysQueuedAndAcknowledgingOneLinkKeepsTheOthers() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let queue = SharedArticleQueue(folder: folder)
    let first = try #require(SharedArticle("https://example.org/read#start"))
    let second = try #require(SharedArticle("https://example.org/else"))
    #expect(try queue.pending().isEmpty)
    try queue.enqueue(first)
    try queue.enqueue(second)
    try queue.enqueue(#require(SharedArticle("https://example.org/read#end")))
    let relaunched = SharedArticleQueue(folder: folder)
    #expect(try Set(relaunched.pending()) == [first, second])
    try relaunched.remove(second)
    #expect(try queue.pending() == [first])
    try queue.remove(first)
    #expect(try queue.pending().isEmpty)
}
