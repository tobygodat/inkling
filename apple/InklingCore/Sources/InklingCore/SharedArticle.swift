import CryptoKit
import Foundation

/// Only a web address crosses the boundary between the two sandboxes.
public nonisolated struct SharedArticle: Hashable, Sendable {
    public let url: URL

    public init?(_ text: String) {
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.contains(where: \.isWhitespace),
              var parts = URLComponents(string: link),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
        parts.scheme = scheme
        parts.host = host.lowercased()
        parts.fragment = nil
        guard let url = parts.url else { return nil }
        self.url = url
    }

    public static func fromText(_ text: String) -> Self? {
        if let direct = Self(text) { return direct }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let matches = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard matches.count == 1, let match = matches.first, let range = Range(match.range, in: text) else { return nil }
        return Self(String(text[range]))
    }
}

/// A separate atomic file per address lets a share arrive during an import
/// without either process having to read and replace the other's queue.
public nonisolated struct SharedArticleQueue: Sendable {
    private let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    #if os(iOS)
    private static var settings: UserDefaults? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "InklingAppGroup") as? String else { return nil }
        return UserDefaults(suiteName: group)
    }

    /// The extension only needs this preference to name its save action.
    public static var savesToLibrary: Bool {
        get { settings?.bool(forKey: "sharedLinksGoToLibrary") == true }
        set { settings?.set(newValue, forKey: "sharedLinksGoToLibrary") }
    }

    public static func shared() -> Self? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "InklingAppGroup") as? String,
              let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        return Self(folder: root.appending(path: "PendingArticles", directoryHint: .isDirectory))
    }
    #endif

    private func file(_ article: SharedArticle) -> URL {
        let hash = SHA256.hash(data: Data(article.url.absoluteString.utf8))
        return folder.appending(path: hash.map { String(format: "%02x", $0) }.joined() + ".link")
    }

    public func enqueue(_ article: SharedArticle) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(article.url.absoluteString.utf8).write(to: file(article), options: .atomic)
    }

    public func pending() throws -> [SharedArticle] {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
                                                                 options: .skipsHiddenFiles)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        return try files.filter { $0.pathExtension == "link" }.compactMap { url -> (SharedArticle, Date)? in
            let string = try String(contentsOf: url, encoding: .utf8)
            guard let article = SharedArticle(string), file(article).lastPathComponent == url.lastPathComponent else { return nil }
            let date = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast
            return (article, date)
        }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    public func remove(_ article: SharedArticle) throws {
        do { try FileManager.default.removeItem(at: file(article)) }
        catch CocoaError.fileNoSuchFile {}
    }
}
