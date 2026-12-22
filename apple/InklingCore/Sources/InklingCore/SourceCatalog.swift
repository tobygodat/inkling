import CryptoKit
import Foundation

public nonisolated enum SourceKind: String, Codable, Sendable, CaseIterable {
    case readwise, notion, raindrop, bookmarks, rss, substack, lessWrong, files, share, newsletters, feeds

    public var needsToken: Bool { [.readwise, .notion, .raindrop].contains(self) }
    public var subscription: Bool { [.rss, .lessWrong, .substack].contains(self) }
    public var refreshable: Bool { needsToken || subscription }

    public var title: String {
        switch self {
        case .readwise: "Readwise & Kindle"
        case .notion: "Notion"
        case .raindrop: "Raindrop.io"
        case .bookmarks: "Instapaper & bookmarks"
        case .rss: "RSS & Atom"
        case .substack: "Substack"
        case .lessWrong: "LessWrong"
        case .files: "Books & PDFs"
        case .share: "Shared links"
        case .newsletters: "Email newsletters"
        case .feeds: "Account feeds"
        }
    }
}

public nonisolated enum SourceDestination: String, CaseIterable, Codable, Sendable {
    case automatic, inbox, library
}

/// A resumed traversal keeps the original start time. Changes that arrived
/// while the iPhone was away will still appear in the next incremental pull.
public nonisolated struct SourceCheckpoint: Codable, Sendable, Equatable {
    public let cursor: String
    public let started: Date

    public init(next: String, started: Date) {
        self.cursor = next
        self.started = started
    }
}

public nonisolated struct SourceConnection: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public var name: String
    public let kind: SourceKind
    public var address: String?
    public var destination: SourceDestination
    public var automatic = true
    public var sendProgress = false
    public var since: Date?
    public var marksSince: Date?
    public var documents: SourceCheckpoint?
    public var highlights: SourceCheckpoint?
    public var retryReaderIDs: Set<String>?
    public var lastCheck: Date?
    public var problem: String?
    public var lastAdded = 0

    public init(kind: SourceKind, name: String, address: String? = nil, destination: SourceDestination = .automatic) {
        self.kind = kind
        self.name = name
        self.address = address
        self.destination = destination
        self.id = kind.subscription ? kind.rawValue + "-" + SourceCatalog.digest(address ?? name) : kind.rawValue
    }
}

public nonisolated struct SourceReference: Codable, Sendable {
    public let connection: String
    public let itemID: String
    public let readerID: String?
    public var progress: Float
    public var tags: [String]
    /// Whether this source added the item. A place in anything else is only the reader's to move.
    public var added: Bool?
}

public nonisolated struct SourceNotebook: Identifiable, Codable, Sendable {
    public let id: String
    public var title: String
    public var author: String?
    public var url: URL?
    public var collection: String?
    public var marks: [SourceMark]
}

/// Device-local filing preferences and source IDs are separate from the
/// synced text. Reconnecting can't replace a book or echo a Kindle highlight.
public nonisolated struct SourceCatalog: Codable, Sendable {
    public var connections: [SourceConnection] = []
    public var destinations: [String: SourceDestination] = [:]
    public private(set) var channels: [String: SourceChannel] = [:]
    public var references: [String: SourceReference] = [:]
    public var notebooks: [String: SourceNotebook] = [:]
    public var defaults: [String: SourceDestination] = [:]

    public init() {}

    private static func file(_ folder: URL) -> URL { folder.appending(path: "sources.json") }

    public static func load(at folder: URL) throws -> Self {
        do { return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file(folder))) }
        catch CocoaError.fileReadNoSuchFile { return Self() }
    }

    public func save(at folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: Self.file(folder), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    fileprivate static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public func key(_ entry: SourceEntry, from source: SourceConnection) -> String {
        Self.digest(source.id + "\n" + entry.id)
    }

    public func items(for connection: String) -> Set<String> {
        Set(references.values.lazy.filter { $0.connection == connection }.map(\.itemID))
    }

    public func tags(for connection: String, item: String) -> [String] {
        references.values.filter { $0.connection == connection && $0.itemID == item }.flatMap(\.tags)
    }

    public mutating func record(_ result: SourceLibrary.Imported, entry: SourceEntry, from source: SourceConnection) {
        let id = key(entry, from: source)
        let tags = ([entry.collection].compactMap { $0 } + entry.tags)
        let readerID = source.kind == .readwise && entry.format != .pdf ? entry.id : nil
        // Only the provider's matching position acknowledges a local edit.
        // A refresh can succeed after an outbound progress update failed.
        let matchesReader = entry.progress.map { abs(Float($0) - result.progress) < 0.001 } ?? false
        let prior = references[id]
        let baseline = source.kind == .readwise && prior?.itemID == result.id && !matchesReader
            ? prior?.progress ?? result.progress : result.progress
        references[id] = SourceReference(connection: source.id, itemID: result.id, readerID: readerID,
                                          progress: baseline, tags: tags,
                                          added: result.added || (prior?.itemID == result.id && prior?.added == true))
        if result.added {
            destinations[result.id] = source.destination
            channels[result.id] = entry.channel ?? (source.kind.subscription ? .feed : nil)
        }
    }

    public mutating func collect(_ entry: SourceEntry, from source: SourceConnection) {
        guard !entry.highlights.isEmpty else { return }
        let id = key(entry, from: source)
        var old = notebooks[id]?.marks ?? []
        var indices = Dictionary(old.indices.map { (old[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
        for mark in entry.highlights {
            if let position = indices[mark.id] { old[position] = mark }
            else {
                indices[mark.id] = old.count
                old.append(mark)
            }
        }
        notebooks[id] = SourceNotebook(id: id, title: entry.title, author: entry.author,
                                      url: entry.url, collection: entry.collection, marks: old)
    }
}
