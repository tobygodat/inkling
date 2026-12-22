import CryptoKit
import Foundation

/// Keep only cursor digests. Some providers return opaque cursors containing
/// the entire collection map, which should not accumulate across a long run.
public nonisolated struct SourcePages: AsyncSequence, Sendable {
    public typealias Element = SourcePage
    public typealias Fetch = @Sendable (String?) async throws -> SourcePage
    let fetch: Fetch

    public init(_ fetch: @escaping Fetch) { self.fetch = fetch }
    public func makeAsyncIterator() -> Iterator { Iterator(fetch: fetch) }

    public struct Iterator: AsyncIteratorProtocol {
        let fetch: Fetch
        var cursor: String?
        var seen: Set<SHA256.Digest> = []
        var done = false

        public mutating func next() async throws -> SourcePage? {
            guard !done else { return nil }
            try Task.checkCancellation()
            let page = try await fetch(cursor)
            if let next = page.next {
                guard !next.isEmpty, seen.insert(SHA256.hash(data: Data(next.utf8))).inserted else {
                    throw SourceFailure("The source repeated a page. Refresh to try again.")
                }
                cursor = next
            } else {
                done = true
            }
            return page
        }
    }
}

public nonisolated struct SourceProgress: Sendable {
    private let send: SourceTransport
    public init(send: @escaping SourceTransport) { self.send = send }

    @discardableResult
    public func push(_ progress: Float, id: String, source: SourceConnection, token: String) async throws -> Bool {
        guard source.kind == .readwise, source.sendProgress else { return false }
        guard !token.isEmpty, !id.isEmpty, id.count <= 256, progress.isFinite,
              id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }),
              let url = URL(string: "https://readwise.io/api/v3/update/\(id)/") else {
            throw SourceFailure("This document can’t sync its reading position.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["reading_progress": min(1, max(0, progress))])
        _ = try await send(request)
        return true
    }
}

public nonisolated enum SourceNetwork {
    private final class Redirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            let privateRequest = task.originalRequest?.value(forHTTPHeaderField: "Authorization") != nil
            completionHandler(!privateRequest && SourceNetwork.permits(request) ? request : nil)
        }
    }

    static func permits(_ request: URLRequest) -> Bool {
        guard let url = request.url, SourceAddress.allowed(url) else { return false }
        if request.value(forHTTPHeaderField: "Authorization") != nil {
            return url.scheme == "https" && ["readwise.io", "api.raindrop.io", "api.notion.com"].contains(url.host)
        }
        return request.httpMethod == "GET"
    }

    public static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 100
        return URLSession(configuration: config, delegate: Redirects(), delegateQueue: nil)
    }

    public static func transport(in session: URLSession) -> SourceTransport {
        { request in
            guard permits(request) else { throw SourceFailure("This address can’t be imported.") }
            var request = request
            let authenticated = request.value(forHTTPHeaderField: "Authorization") != nil
            if !authenticated { request.setValue(PictureFetcher.userAgent, forHTTPHeaderField: "User-Agent") }
            for attempt in 0...2 {
                try Task.checkCancellation()
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse else { throw SourceFailure("The source didn’t respond.") }
                if http.statusCode == 429 {
                    bytes.task.cancel()
                    let wait = Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 60
                    guard attempt < 2, wait <= 120 else { throw SourceFailure("This source is busy. Try again in a few minutes.") }
                    try await Task.sleep(for: .seconds(max(1, wait)))
                    continue
                }
                guard (200..<300).contains(http.statusCode) else {
                    bytes.task.cancel()
                    if authenticated && [401, 403].contains(http.statusCode) {
                        throw SourceFailure("Check your access token and the permissions for this source.")
                    }
                    if request.url?.host == "api.notion.com", http.statusCode == 404 {
                        throw SourceFailure("Check the Notion database link and give your integration access to it.")
                    }
                    throw SourceFailure("The site returned an error (\(http.statusCode)).")
                }
                let limit = (authenticated ? 64 : 25) * 1024 * 1024
                let tooLarge = SourceFailure("The download is too large for this import.")
                guard response.expectedContentLength <= limit else {
                    bytes.task.cancel()
                    throw tooLarge
                }
                var data = Data(capacity: max(0, Int(response.expectedContentLength)))
                for try await byte in bytes {
                    guard data.count < limit else {
                        bytes.task.cancel()
                        throw tooLarge
                    }
                    data.append(byte)
                }
                return data
            }
            throw SourceFailure("Try again in a few minutes.")
        }
    }
}
