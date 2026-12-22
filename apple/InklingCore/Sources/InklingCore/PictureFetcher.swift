import Foundation

/// Fetches an article's pictures over HTTPS while `Library.saveArticle` runs, which is always off
/// the main thread. A picture that fails, or that takes longer than `timeout`, is left out.
public final class PictureFetcher: Fetcher {
    public static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    private let session: URLSession
    private let timeout: TimeInterval

    public init(session: URLSession = .shared, timeout: TimeInterval = 15) {
        self.session = session
        self.timeout = timeout
    }

    public func fetch(url: String) -> Data? {
        guard let address = SharedArticle(url)?.url else { return nil }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        var request = URLRequest(url: address)
        request.timeoutInterval = timeout
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let task = session.dataTask(with: request) { data, response, _ in
            if let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) {
                box.data = data
            }
            done.signal()
        }
        task.resume()
        guard done.wait(timeout: .now() + timeout) == .success else {
            task.cancel()
            return nil
        }
        return box.data
    }

    /// Carries the answer out of URLSession's callback; the semaphore orders the two accesses.
    private final class Box: @unchecked Sendable {
        var data: Data?
    }
}
