import Foundation
import InklingCore
#if os(iOS)
import UIKit
#endif

/// Only the page itself is requested for a preview. Images are fetched on Save.
nonisolated struct ArticlePage: Sendable {
    let url: URL
    let html: String

    static func ephemeralSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config)
    }

    @concurrent static func load(_ url: URL, session: URLSession, preview: Bool = false) async throws -> ArticlePage {
        guard let address = SharedArticle(url.absoluteString) else { throw SaveError("This link isn’t a web address.") }
        var request = URLRequest(url: address.url, timeoutInterval: preview ? 10 : 20)
        request.setValue(PictureFetcher.userAgent, forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, let page = http.url, SharedArticle(page.absoluteString) != nil else {
            throw SaveError("This page couldn’t be reached.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw SaveError("The site returned an error (\(http.statusCode)).")
        }
        if let type = response.mimeType, !["text/html", "application/xhtml+xml", "text/plain"].contains(type) {
            throw SaveError("This link doesn’t lead to a web page.")
        }
        let limit = (preview ? 6 : 25) * 1_024 * 1_024
        let tooLarge = SaveError("This page is too large to load here.")
        guard response.expectedContentLength <= limit else { throw tooLarge }
        var data = Data(capacity: max(0, Int(response.expectedContentLength)))
        for try await byte in bytes {
            guard data.count < limit else { throw tooLarge }
            data.append(byte)
        }
        let encoding = response.textEncodingName.flatMap { name in
            let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            return cf == kCFStringEncodingInvalidId ? nil : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
        } ?? .utf8
        guard let html = String(data: data, encoding: encoding) ?? String(data: data, encoding: .isoLatin1) else {
            throw SaveError("The page couldn’t be read as text.")
        }
        return ArticlePage(url: page, html: html)
    }
}

#if os(iOS)
extension Shelf {
    /// Restore in place. A redirect must not create a duplicate, move an
    /// archived item into the inbox, or mark the article as opened.
    func restoreArticle(_ item: Item) async throws {
        guard item.kind == .article, !item.newsletter, restoringArticles.insert(item.id).inserted else { return }
        defer { restoringArticles.remove(item.id) }
        let library = library
        let (source, original) = try await Self.offMain {
            let book = try library.book(id: item.id)
            return (book.source?.url, try library.savedHtml(id: item.id))
        }
        guard let source, let address = SharedArticle(source),
              articleIdentifier(url: source) == item.id else { throw SaveError("This article has no web source.") }
        let session = ArticlePage.ephemeralSession()
        defer { session.finishTasksAndInvalidate() }
        let html: String
        if let original { html = original }
        else { html = try await ArticlePage.load(address.url, session: session).html }
        let restored = try await Self.offMain {
            try library.saveArticle(url: source, html: html, fetcher: PictureFetcher(session: session, timeout: 6))
        }
        if restored.words != item.words { readerCache.discard(item.id) }
        ThumbnailStore.shared.retryMissing()
        reload()
        if restored.picture != item.picture || restored.icon != item.icon { account.syncSoon() }
    }

    func restoreMissingArtwork() async {
        let background = UIApplication.shared.beginBackgroundTask(withName: "Restore article images")
        defer { if background != .invalid { UIApplication.shared.endBackgroundTask(background) } }
        let missing = items.filter { $0.kind == .article && !$0.newsletter && ($0.icon == nil || $0.picture == nil) }
        await withTaskGroup(of: Void.self) { group in
            for (index, item) in missing.enumerated() {
                if index >= 3 { await group.next() }
                group.addTask { try? await self.restoreArticle(item) }
            }
        }
    }
}
#endif
