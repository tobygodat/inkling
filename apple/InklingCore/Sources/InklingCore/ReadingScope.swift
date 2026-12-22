import Foundation

/// Ranges in TextKit's UTF-16 coordinates. Intersect with the allowed text
/// *before* sampling, so a recap cannot pull in the rest of a book by title.
public enum ReadingScope: Sendable {
    case selection(NSRange)
    case chapter(Int)
    case recap(before: Int)

    public func excerpts(in text: NSString, chapters: [NSRange]) -> (ranges: [NSRange], sampled: Bool) {
        let allowed: NSRange
        switch self {
        case .chapter(let index):
            guard chapters.indices.contains(index) else { return ([], false) }
            allowed = chapters[index]
        case .recap(let end):
            allowed = NSRange(location: 0, length: max(0, end))
        case .selection(let range):
            allowed = range
        }
        func boundary(_ offset: Int) -> Int {
            offset < text.length ? text.rangeOfComposedCharacterSequence(at: offset).location : text.length
        }

        // Keep excerpts readable and citeable. Never round the end of a
        // recap up to complete a word or composed character beyond the cutoff.
        let size = 2_000, limit = 12
        var pieces: [NSRange] = []
        for chapter in chapters {
            let span = NSIntersectionRange(chapter, allowed)
            guard span.length > 0 else { continue }
            let stop = boundary(NSMaxRange(span))
            var start = span.location
            while start < stop {
                var end = min(start + size, stop)
                if end < stop {
                    let tail = NSRange(location: end - 360, length: 360)
                    let paragraph = text.rangeOfCharacter(from: .newlines, options: .backwards, range: tail)
                    let space = paragraph.location != NSNotFound ? paragraph
                        : text.rangeOfCharacter(from: .whitespaces, options: .backwards, range: tail)
                    end = boundary(space.location != NSNotFound ? NSMaxRange(space) : end)
                    guard end > start else { break }
                }
                pieces.append(NSRange(location: start, length: end - start))
                start = end
            }
        }
        // Include the opening and latest passage even in a long book.
        guard pieces.count > limit else { return (pieces, false) }
        return ((0..<limit).map { pieces[$0 * (pieces.count - 1) / (limit - 1)] }, true)
    }
}
