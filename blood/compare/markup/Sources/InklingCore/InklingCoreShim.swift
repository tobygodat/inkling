import Foundation

public enum BookKind: Equatable, Sendable {
    case book
    case article
}

public struct Chapter: Equatable, Sendable {
    public var title: String?
    public var label: String
    public var text: String

    public init(title: String?, label: String, text: String) {
        self.title = title
        self.label = label
        self.text = text
    }
}

public struct BookSource: Equatable, Sendable {
    public var excerpt: String?
    public init(excerpt: String? = nil) { self.excerpt = excerpt }
}

public struct Book: Equatable, Sendable {
    public var id: String
    public var title: String
    public var author: String?
    public var kind: BookKind
    public var source: BookSource?
    public var chapters: [Chapter]

    public init(id: String, title: String, author: String? = nil, kind: BookKind, source: BookSource? = nil, chapters: [Chapter]) {
        self.id = id
        self.title = title
        self.author = author
        self.kind = kind
        self.source = source
        self.chapters = chapters
    }
}

public struct Passage: Equatable, Sendable {
    public var chapter: UInt32
    public var start: UInt64
    public var end: UInt64
    public var words: String
    public var made: UInt64

    public init(chapter: UInt32, start: UInt64, end: UInt64, words: String, made: UInt64) {
        self.chapter = chapter
        self.start = start
        self.end = end
        self.words = words
        self.made = made
    }
}

public struct Look: Equatable, Sendable {
    public var face: String
    public var textSize: UInt16
    public var lineSpacing: UInt16

    public init(face: String = "Georgia", textSize: UInt16 = 21, lineSpacing: UInt16 = 175) {
        self.face = face
        self.textSize = textSize
        self.lineSpacing = lineSpacing
    }
}

public enum Tone: Sendable { case light, dark }

public struct Colors: Equatable, Sendable {
    public var ground: UInt32
    public var surface: UInt32
    public var ink: UInt32
    public var muted: UInt32
    public var hairline: UInt32
    public var segment: UInt32
    public var link: UInt32
    public var selection: UInt32
    public var highlight: UInt32
    public var addedText: UInt32
    public var addedFill: UInt32
    public var addedLine: UInt32
    public var addedCount: UInt32
    public var removedText: UInt32
    public var removedFill: UInt32
    public var removedLine: UInt32

    public static let light = Colors(
        ground: 0xFAF7F2, surface: 0xF2EDE5, ink: 0x1E1B18, muted: 0x6B635B,
        hairline: 0xE2DBD1, segment: 0xEFEAE1, link: 0x255C95, selection: 0xD7E4F4,
        highlight: 0xF7E49C, addedText: 0x1B6E2D, addedFill: 0xE6F5E9,
        addedLine: 0x2A8A3E, addedCount: 0x1B6E2D, removedText: 0xA82424,
        removedFill: 0xFCEAEA, removedLine: 0xC93636
    )

    public static let dark = Colors(
        ground: 0x161514, surface: 0x201E1C, ink: 0xEAE6DF, muted: 0x9B948B,
        hairline: 0x33302D, segment: 0x262421, link: 0x91BFF7, selection: 0x2B3F59,
        highlight: 0x5A4C1F, addedText: 0x6BD482, addedFill: 0x1B3622,
        addedLine: 0x45A85A, addedCount: 0x6BD482, removedText: 0xF28482,
        removedFill: 0x3E1E1E, removedLine: 0xD45252
    )
}

public struct Looks: Sendable {
    public static func open(data: String) -> Looks { Looks() }
    public func colors(tone: Tone) -> Colors { tone == .dark ? .dark : .light }
}
