import Foundation
import InklingCore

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

extension Shelf {
    /// Asks the sites of saved articles, once each, for the icon or the words an article was saved
    /// without. One at a time, and it stops while there is no connection. A headless run asks nobody
    /// unless it says so.
    func finishArticles() async {
        let environment = ProcessInfo.processInfo.environment
        guard !finishingArticles, environment["INKLING_DATA_DIR"] == nil || environment["INKLING_FINISH_ARTICLES"] == "1" else { return }
        finishingArticles = true
        defer { finishingArticles = false }
        let library = library
        guard let unfinished = try? await Self.offMain({ library.unfinishedArticles() }), !unfinished.isEmpty else { return }
        let session = ArticlePage.ephemeralSession()
        defer { session.finishTasksAndInvalidate() }
        for article in unfinished {
            guard let address = SharedArticle(article.url) else { continue }
            var html = ""
            do { html = try await ArticlePage.load(address.url, session: session).html }
            catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(error.code) { return }
            catch {}
            let page = html
            guard (try? await Self.offMain {
                try library.finishArticle(id: article.id, html: page, fetcher: PictureFetcher(session: session, timeout: 6))
            }) == true else { continue }
            let words = item(article.id)?.words
            ThumbnailStore.shared.retryMissing()
            reloadImportedItems()
            if item(article.id)?.words != words { readerCache.discard(article.id) }
            account.syncSoon()
        }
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
}
#endif
