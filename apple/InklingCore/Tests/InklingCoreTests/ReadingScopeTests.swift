import Foundation
import Testing
@testable import InklingCore

@Test func aRecapStopsAtTheVisibleLineAndNeverIncludesTheNextChapterLink() throws {
    let first = "An earlier idea. "
    let link = "Next: The ending\n"
    let second = String(repeating: "A naïve reader 🌊. ", count: 2400)
    let seen = first + link + second
    let text = (seen + "The secret ending.\nDone") as NSString
    let chapters = [NSRange(location: 0, length: first.utf16.count),
                    NSRange(location: (first + link).utf16.count, length: second.utf16.count + 19)]
    let recap = ReadingScope.recap(before: seen.utf16.count).excerpts(in: text, chapters: chapters)
    #expect(recap.sampled)
    let words = recap.ranges.map(text.substring(with:)).joined()
    #expect(!words.contains("ending"))
    #expect(!words.contains("�"))
    #expect(words.hasPrefix(first))
    #expect(words.hasSuffix("reader 🌊. "))
    #expect(words.utf16.count <= 24_000)
    #expect(ReadingScope.recap(before: 0).excerpts(in: text, chapters: chapters).ranges.isEmpty)
    let summary = ReadingScope.chapter(1).excerpts(in: text, chapters: chapters)
    #expect(summary.ranges.map(text.substring(with:)).joined().hasSuffix("The secret ending.\n"))
    #expect(summary.ranges.allSatisfy { $0.location >= chapters[1].location })
    let range = text.range(of: "naïve reader 🌊")
    let selected = ReadingScope.selection(range).excerpts(in: text, chapters: chapters)
    #expect(!selected.sampled)
    #expect(selected.ranges == [range])
}

@Test func citationsStartOnWordsAndCoverTheSelectedPassage() throws {
    let paragraph = String(repeating: "These are the words of the book. 🌱 ", count: 87)
    let text = String(repeating: paragraph + "\n", count: 3) as NSString
    let chapter = NSRange(location: 0, length: text.length)
    let excerpts = ReadingScope.chapter(0).excerpts(in: text, chapters: [chapter])
    #expect(!excerpts.sampled)
    let pieces = excerpts.ranges
    #expect(pieces.map(text.substring(with:)).joined() == text as String)
    #expect(pieces.allSatisfy { $0.length <= 2000 })
    for piece in pieces.dropFirst() {
        #expect(CharacterSet.whitespacesAndNewlines.contains(try #require(UnicodeScalar(text.character(at: piece.location - 1)))))
    }
}
