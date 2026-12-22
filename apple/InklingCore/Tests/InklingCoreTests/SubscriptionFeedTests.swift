import Foundation
import Testing
@testable import InklingCore

@Test func lessWrongSubscriptionsResolveTheChosenProfileOrTopic() async throws {
    let send: SourceTransport = { request in
        #expect(request.url?.host == "www.lesswrong.com")
        return Data(#"{"_id":"aaaaaaaaaaaaaaaaa","slug":"wrong"},{"_id":"r7qAjcbfhj2256EHH","userId":"XchweonPm2TC7EJES","name":"Akrasia","slug":"akrasia"},{"_id":"piR3ZKGHEp6vqTo87","slug":"brendan-long","createdAt":"2009"}"#.utf8)
    }
    let feed = SubscriptionFeed(send: send)
    let topic = try await feed.resolve("https://www.lesswrong.com/w/akrasia", kind: .topic)
    #expect(topic.absoluteString == "https://www.lesswrong.com/feed.xml?view=tagRelevance&tagId=r7qAjcbfhj2256EHH")
    let author = try await feed.resolve("brendan-long", kind: .author)
    #expect(author.absoluteString == "https://www.lesswrong.com/feed.xml?userId=piR3ZKGHEp6vqTo87")
    let substack = try await feed.resolve("coast.substack.com/p/an-essay", kind: .substack)
    #expect(substack.absoluteString == "https://coast.substack.com/feed")
    await #expect(throws: SourceFailure.self) { try await feed.resolve("https://bad.example/w/akrasia", kind: .topic) }
    await #expect(throws: SourceFailure.self) { try await feed.resolve("unknown", kind: .topic) }
}

@Test func feedsKeepThePostAndResolveLinksWithoutFollowingPrivateOrDuplicateAddresses() async throws {
    let rss = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/"><channel><title>A &amp; B</title>
        <item><title>Old town</title><dc:creator>J. Taylor</dc:creator><link>/sea?utm_source=feed</link>
        <description><![CDATA[<p>Shore.</p>]]></description></item>
        <item><title>Duplicate</title><link>https://tide.example/sea</link></item>
        <item><title>Inside</title><link>http://127.0.0.1/index</link></item>
        <item><title>Mail</title><link>mailto:test@example.org</link></item>
        </channel></rss>
        """
    let feed = SubscriptionFeed { request in
        if request.url?.path == "/news" { return Data(rss.utf8) }
        return Data(#"<html><head><link type='application/rss+xml' href="/news" rel="alternate"></head></html>"#.utf8)
    }
    let found = try await feed.read(try #require(URL(string: "https://tide.example/page")))
    #expect(found.address.path == "/news")
    #expect(found.name == "A & B")
    #expect(found.entries.count == 1)
    #expect(found.entries.first?.author == "J. Taylor")
    #expect(found.entries.first?.url?.absoluteString == "https://tide.example/sea")
    let atom = SubscriptionFeed { _ in Data(#"<feed xmlns="http://www.w3.org/2005/Atom"><title>A</title><entry><link href="/self" rel="self"/><link href="/wake" rel="alternate"/><author><name>Ada</name></author><title>Wake</title><content type="html">&lt;p&gt;Well.&lt;/p&gt;</content></entry></feed>"#.utf8) }
    let result = try await atom.read(found.address)
    #expect(result.entries.first?.author == "Ada")
    #expect(result.entries.first?.url?.path == "/wake")
    #expect(result.entries.first?.html?.contains("Well.") == true)
    let invalid = SubscriptionFeed { _ in Data("<html><title>Not a feed</title></html>".utf8) }
    await #expect(throws: SourceFailure.self) { try await invalid.read(found.address) }
}

@Test func sourceIdentityDropsTrackingOnlyAndRejectsLocalDestinations() throws {
    let web = try #require(SourceAddress.cleaned("https://SITE.Example/post?q=beach&utm_source=yes&fbclid=x#abc"))
    #expect(web.absoluteString == "https://site.example/post?q=beach")
    for link in ["https://127.0.0.1", "http://10.0.0.1/x", "https://localhost/", "https://[::1]/p",
                 "file:///private/tmp", "https://user:secret@a.com", "https://127.1/a", "https://example.local", "https://169.254.169.254"] {
        #expect(SourceAddress.cleaned(link) == nil)
    }
}
