import Foundation
import InklingCore

#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension NSAttributedString.Key {
    nonisolated static let narrationHeading = Self("InklingNarrationHeading")
    nonisolated static let narrationSkip = Self("InklingNarrationSkip")
}

nonisolated struct NarrationSegment: Sendable {
    let range: NSRange
    let spoken: String
    let pause: Double
    fileprivate let spans: [NarrationSpan]

    /// A synthesized word may stand for part of a printed price or date. Keep the
    /// cue on that token until its entire expansion has been read.
    func sourceRange(for word: NSRange) -> NSRange {
        guard let first = spans.first, let last = spans.last,
              word.location >= 0, word.length > 0, word.location < Int(last.spokenEnd),
              word.length <= Int(last.spokenEnd) - word.location,
              let left = spans.first(where: { Int($0.spokenEnd) > word.location }),
              let right = spans.last(where: { Int($0.spokenStart) < NSMaxRange(word) }),
              left.start <= right.start else { return range }
        let origin = range.location - Int(first.start)
        var start = origin + Int(left.start), end = origin + Int(right.end)
        if left.end - left.start == left.spokenEnd - left.spokenStart {
            start += max(0, word.location - Int(left.spokenStart))
        }
        if right.end - right.start == right.spokenEnd - right.spokenStart {
            end -= max(0, Int(right.spokenEnd) - NSMaxRange(word))
        }
        return NSRange(location: start, length: end - start)
    }
}

/// Only the current paragraph crosses the Rust boundary. Cap even an unbroken
/// chapter, and cache already split sentences for playback and short seeks.
@MainActor
final class NarrationPlan {
    private let text: NSAttributedString
    private let words: NSString
    private var cached: [NarrationSegment] = []
    private let limit = 2_048

    init(_ text: NSAttributedString) {
        self.text = text
        words = text.string as NSString
    }

    func next(from offset: Int) -> NarrationSegment? {
        if let i = cached.firstIndex(where: { NSMaxRange($0.range) == offset }), i + 1 < cached.count {
            return cached[i + 1]
        }
        var start = max(0, offset)
        if start < words.length {
            let cluster = words.rangeOfComposedCharacterSequence(at: start)
            if start != cluster.location { start = NSMaxRange(cluster) }
        }
        while start < words.length {
            let span = NSRange(location: start, length: min(limit, words.length - start))
            let newline = words.rangeOfCharacter(from: .newlines, range: span)
            let complete = newline.location != NSNotFound || NSMaxRange(span) == words.length
            let end = complete ? min(newline.location, NSMaxRange(span)) : boundary(in: span, backwards: true)
            if end > start {
                cached = segments(in: NSRange(location: start, length: end - start), complete: complete)
                // Re-read a sentence clipped by the excerpt limit with fresh lookahead.
                if !complete, cached.count > 1 { cached.removeLast() }
                if let first = cached.first { return first }
            }
            start = newline.location == NSNotFound ? end : NSMaxRange(newline)
        }
        return nil
    }

    func previous(before offset: Int) -> NarrationSegment? {
        // The first cached sentence may have started at a selection in its middle.
        if let i = cached.firstIndex(where: { $0.range.location == offset }), i > 1 { return cached[i - 1] }
        var end = min(offset, words.length)
        if end >= 0, end < words.length { end = words.rangeOfComposedCharacterSequence(at: end).location }
        while end > 0 {
            let span = NSRange(location: max(0, end - limit), length: min(limit, end))
            let newline = words.rangeOfCharacter(from: .newlines, options: .backwards, range: span)
            let start = newline.location != NSNotFound ? NSMaxRange(newline) : span.location == 0 ? 0 : boundary(in: span, backwards: false)
            if start < end {
                let complete = end == words.length || words.rangeOfCharacter(from: .newlines, range: NSRange(location: end, length: 1)).location == end
                cached = segments(in: NSRange(location: start, length: end - start), complete: complete)
                if let last = cached.last { return last }
            }
            end = newline.location == NSNotFound ? start : newline.location
        }
        return nil
    }

    private func boundary(in span: NSRange, backwards: Bool) -> Int {
        let space = words.rangeOfCharacter(from: .whitespaces, options: backwards ? .backwards : [], range: span)
        if space.location != NSNotFound {
            return backwards ? NSMaxRange(space) : space.location
        }
        let cluster = words.rangeOfComposedCharacterSequence(at: backwards ? NSMaxRange(span) : span.location)
        if backwards { return cluster.location > span.location ? cluster.location : NSMaxRange(cluster) }
        return NSMaxRange(cluster) < NSMaxRange(span) ? NSMaxRange(cluster) : cluster.location
    }

    private func segments(in span: NSRange, complete: Bool) -> [NarrationSegment] {
        let line = NSMutableString(string: words.substring(with: span))
        text.enumerateAttributes(in: span, options: [.longestEffectiveRangeNotRequired]) { attributes, part, _ in
            let link = attributes[.link] as? URL
            let control = attributes[.attachment] != nil || link.map(Renderer.isOwn) == true
            guard control || attributes[.narrationSkip] != nil || link?.scheme == "inkling-note" else { return }
            // An attachment is a hard break. A raised note disappears in place,
            // retaining one UTF-16 unit per unit on the page so later offsets still match.
            let masked = String(repeating: control ? "\n" : "\u{2063}", count: part.length)
            line.replaceCharacters(in: NSRange(location: part.location - span.location, length: part.length), with: masked)
        }
        let phrases = narrationPhrases(text: line as String)
        return phrases.enumerated().compactMap { index, phrase in
            guard let first = phrase.spans.first, let last = phrase.spans.last else { return nil }
            let range = NSRange(location: span.location + Int(first.start), length: Int(last.end - first.start))
            let heading = text.attribute(.narrationHeading, at: range.location, effectiveRange: nil) != nil
            let paragraphEnd = complete && index == phrases.count - 1
            let pause = paragraphEnd ? (heading ? 0.55 : 0.28) : 0.10
            return NarrationSegment(range: range, spoken: phrase.spoken, pause: pause, spans: phrase.spans)
        }
    }
}
