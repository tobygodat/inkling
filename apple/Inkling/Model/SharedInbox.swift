#if os(iOS)
import Foundation
import InklingCore
import Observation

/// The app alone fetches pages and mutates the library. A failed save or a
/// termination in the middle leaves the pending link for the next activation.
@Observable
final class SharedInbox {
    struct Failure: Identifiable {
        var id: URL { article.url }
        let article: SharedArticle
        let reason: String
    }

    private(set) var importing: URL?
    private(set) var failures: [Failure] = []
    @ObservationIgnored private var running = false
    @ObservationIgnored private var rescan = false
    @ObservationIgnored private let queue: SharedArticleQueue?

    init() {
        let environment = ProcessInfo.processInfo.environment
        // A snapshot on a developer's phone must never consume their shared links.
        let shareTest = Bundle.main.bundleIdentifier == "com.tobygodat.inkling.native.snaps"
            && environment["INKLING_TEST_SHARE"] == "1"
        if environment["INKLING_DATA_DIR"] != nil && !shareTest {
            queue = nil
        } else {
            queue = SharedArticleQueue.shared()
        }
    }

    func receive(in shelf: Shelf) async {
        guard let queue else { return }
        guard !running else { rescan = true; return }
        running = true
        defer { importing = nil; running = false }
        repeat {
            rescan = false
            do {
                let links = try await Shelf.offMain { try queue.pending() }
                var failed: [Failure] = []
                for article in links {
                    guard shelf.foreground else { return }
                    importing = article.url
                    do {
                        _ = try await shelf.save(link: article.url.absoluteString, shared: true)
                        try await Shelf.offMain { try queue.remove(article) }
                    } catch {
                        failed.append(Failure(article: article, reason: Shelf.words(error)))
                    }
                }
                failures = failed
            } catch {
                shelf.failure = "Your shared links couldn’t be opened. \(Shelf.words(error))"
            }
        } while rescan && shelf.foreground
    }

    func discard(_ article: SharedArticle, in shelf: Shelf) async {
        guard let queue, !running else { return }
        do {
            try await Shelf.offMain { try queue.remove(article) }
            failures.removeAll { $0.article == article }
        } catch {
            shelf.failure = Shelf.words(error)
        }
    }
}
#endif
