import Foundation

public nonisolated enum SourceChannel: String, Codable, Sendable {
    case feed, newsletter
}

/// Provider responses and signed file URLs live only for the duration of an import.
public nonisolated struct SourceEntry: Sendable, Equatable {
    public enum Format: String, Sendable { case article, pdf, epub, highlights }
    public let id: String
    public let title: String
    public let url: URL?
    public var format: Format
    public var channel: SourceChannel?
    public var author: String?
    public var html: String?
    public var fileURL: URL?
    public var collection: String?
    public var tags: [String]
    public var archived: Bool
    public var progress: Double?
    public var highlights: [SourceMark]

    public init(id: String, title: String, url: URL?, format: Format = .article,
                author: String? = nil, html: String? = nil, fileURL: URL? = nil,
                collection: String? = nil, tags: [String] = [], archived: Bool = false,
                progress: Double? = nil, highlights: [SourceMark] = []) {
        self.id = id
        self.title = title
        self.url = url
        self.format = format
        self.author = author
        self.html = html
        self.fileURL = fileURL
        self.collection = collection
        self.tags = tags
        self.archived = archived
        self.progress = progress
        self.highlights = highlights
    }
}

public nonisolated struct SourceMark: Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let text: String
    public let note: String?
    public let made: Date?

    public init(id: String, text: String, note: String? = nil, made: Date? = nil) {
        self.id = id
        self.text = text
        self.note = note
        self.made = made
    }

    /// Reader and Kindle positions are not byte offsets into Inkling's saved
    /// Markdown. Only offer a jump when the quotation identifies one passage.
    public func passage(in book: Book) -> Passage? {
        guard !text.isEmpty else { return nil }
        var match: Passage?
        for (index, chapter) in book.chapters.enumerated() {
            guard !Task.isCancelled else { return nil }
            let body = chapter.text
            guard let range = body.range(of: text, options: .literal) else { continue }
            guard match == nil,
                  body.range(of: text, options: .literal, range: body.index(after: range.lowerBound)..<body.endIndex) == nil
            else { return nil }
            let offset = UInt64(body[..<range.lowerBound].utf8.count)
            match = Passage(chapter: UInt32(index), start: offset, end: offset + UInt64(text.utf8.count), words: text, made: 0)
        }
        return match
    }
}

public nonisolated struct SourcePage: Sendable {
    public let entries: [SourceEntry]
    public let next: String?

    public init(entries: [SourceEntry], next: String? = nil) {
        self.entries = entries
        self.next = next
    }
}

public typealias SourceTransport = @Sendable (URLRequest) async throws -> Data
