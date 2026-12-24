// Minimal UniFFI type stubs so the original InklingCore Swift files compile
// directly in the macOS differential comparison driver without linking Rust.
import CryptoKit
import Foundation

public nonisolated enum Kind: Sendable, Equatable {
    case article, epub, pdf
}

public nonisolated struct Source: Sendable, Equatable {
    public let url: String
    public let site: String?
    public let published: String?
    public let excerpt: String?
    public init(url: String, site: String? = nil, published: String? = nil, excerpt: String? = nil) {
        self.url = url; self.site = site; self.published = published; self.excerpt = excerpt
    }
}

public nonisolated struct Chapter: Sendable, Equatable {
    public let title: String?
    public let label: String
    public let text: String
    public init(title: String? = nil, label: String, text: String) {
        self.title = title; self.label = label; self.text = text
    }
}

public nonisolated struct Book: Sendable, Equatable {
    public let id: String
    public let title: String
    public let author: String?
    public let kind: Kind
    public let source: Source?
    public let chapters: [Chapter]
    public init(id: String, title: String, author: String?, kind: Kind, source: Source?, chapters: [Chapter]) {
        self.id = id; self.title = title; self.author = author
        self.kind = kind; self.source = source; self.chapters = chapters
    }
}

public nonisolated struct Passage: Sendable, Equatable {
    public let chapter: UInt32
    public let start: UInt64
    public let end: UInt64
    public let words: String
    public let made: UInt64
    public init(chapter: UInt32, start: UInt64, end: UInt64, words: String, made: UInt64) {
        self.chapter = chapter; self.start = start; self.end = end; self.words = words; self.made = made
    }
}

public nonisolated struct Item: Sendable, Equatable {
    public let id: String
    public let title: String
    public let kind: Kind
    public let chapters: UInt32
    public let progress: Float
    public let archived: UInt64
}

public nonisolated enum SourceInput: Sendable {
    case page(url: String, html: String)
    case file(path: String)
}

public nonisolated struct SourceAddition: Sendable {
    public let item: Item
    public let added: Bool
}

public protocol Fetcher: Sendable {
    func fetch(url: String) -> Data?
}

public func articleIdentifier(url: String) -> String {
    let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
    let canon = trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? trimmed
    return SHA256.hash(data: Data(canon.utf8)).map { String(format: "%02x", $0) }.joined()
}

public final class Library: @unchecked Sendable {
    public func items() -> [Item] { [] }
    public func existingItem(id: String) -> Item? { nil }
    public func book(id: String) throws -> Book { throw SourceFailure("stub") }
    public func importSource(input: SourceInput, progress: Float, archived: Bool, fetcher: Fetcher) throws -> SourceAddition {
        throw SourceFailure("stub")
    }
    public func setPosition(id: String, chapter: UInt32, fraction: Float) throws {}
}
