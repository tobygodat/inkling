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
    nonisolated static let narrationStress = Self("InklingNarrationStress")
}

nonisolated struct NarrationSegment: Sendable {
    let range: NSRange
    let spoken: String
    let speaker: String?
    let take: NarrationTake
    fileprivate let spans: [NarrationSpan]

    var needsSystem: Bool {
        take.voice == .system || spoken.range(of: #"[\p{Letter}&&[^\p{Latin}]]"#, options: .regularExpression) != nil
    }

    /// A synthesized word may stand for part of a printed price, date or name.
    /// Keep the cue on the printed token until the whole expansion has been read.
    func sourceRange(for word: NSRange) -> NSRange {
        guard let first = spans.first, let last = spans.last,
              word.location >= 0, word.length > 0, word.location < Int(last.spokenEnd),
              word.length <= Int(last.spokenEnd) - word.location,
              let left = spans.first(where: { Int($0.spokenEnd) > word.location }),
              let right = spans.last(where: { Int($0.spokenStart) < NSMaxRange(word) }),
              left.start <= right.start else { return range }
        let origin = range.location - Int(first.start)
        var start = origin + Int(left.start), end = origin + Int(right.end)
        if left.verbatim { start += max(0, word.location - Int(left.spokenStart)) }
        if right.verbatim { end -= max(0, Int(right.spokenEnd) - NSMaxRange(word)) }
        return NSRange(location: start, length: end - start)
    }
}

/// Use the same paragraph and its neighbours for playback, a seek, and a
/// restarted book render. Cache only the current bounded run of sentences.
nonisolated final class NarrationPlan {
    let text: NSAttributedString
    let profile: NarrationProfile
    private let words: NSString
    private var cached: [NarrationSegment] = []
    private var window = NSRange()
    private var line = NSRange()
    private var contentEnd = 0
    private let limit = 2_048

    init(_ text: NSAttributedString, profile: NarrationProfile) {
        self.text = text
        self.profile = profile
        words = text.string as NSString
    }

    func next(from offset: Int) -> NarrationSegment? {
        var wanted = max(0, offset)
        guard wanted < words.length else { return nil }
        let cluster = words.rangeOfComposedCharacterSequence(at: wanted)
        if wanted != cluster.location { wanted = NSMaxRange(cluster) }
        while wanted < words.length {
            read(around: wanted)
            if let part = cached.first(where: { NSMaxRange($0.range) > wanted }) {
                return part.range.location < wanted ? remainder(part, from: wanted) : part
            }
            wanted = NSMaxRange(window)
        }
        return nil
    }

    func previous(before offset: Int) -> NarrationSegment? {
        var end = min(offset, words.length)
        while end > 0 {
            read(around: end - 1)
            if let last = cached.last(where: { $0.range.location < end }) { return last }
            end = window.location
        }
        return nil
    }

    /// A jump or a restored chapter cursor must find the same sentence, speaker
    /// and audio key as uninterrupted playback. Anchor every window to the
    /// printed line, never to the cursor. Keep only its bounds and one plan.
    private func read(around position: Int) {
        guard !NSLocationInRange(position, window) else { return }
        if !NSLocationInRange(position, line) {
            var start = 0, end = 0
            words.getLineStart(&start, end: &end, contentsEnd: &contentEnd,
                               for: NSRange(location: position, length: 0))
            line = NSRange(location: start, length: end - start)
        }
        var start = line.location, end = contentEnd
        if end - start > limit {
            // A break can move up to 512 units earlier, so two consecutive
            // boundaries are at most 2,048 UTF-16 units apart.
            let stride = limit - 512
            var index = (position - start) / stride
            start = boundary(at: line.location + index * stride)
            end = boundary(at: line.location + (index + 1) * stride)
            while position >= end, end < contentEnd {
                index += 1
                start = end
                end = boundary(at: line.location + (index + 1) * stride)
            }
        }
        let complete = end == contentEnd
        let through = complete ? NSMaxRange(line) : end
        window = NSRange(location: start, length: through - start)
        cached = end > start ? segments(in: NSRange(location: start, length: end - start), complete: complete) : []
    }

    private func boundary(at position: Int) -> Int {
        if position == line.location { return position }
        if position >= contentEnd { return contentEnd }
        let probe = NSRange(location: position - 512, length: 512)
        // Keep the reporting clause attached to “Are you sure?” she asked.
        let sentence = words.range(of: #"[.!?…][”’"»)]?\s+(?=[\p{Lu}“‘"«])"#, options: .regularExpression, range: probe)
        if sentence.location != NSNotFound { return NSMaxRange(sentence) }
        let space = words.rangeOfCharacter(from: .whitespaces, options: .backwards, range: probe)
        if space.location != NSNotFound { return NSMaxRange(space) }
        return words.rangeOfComposedCharacterSequence(at: position).location
    }

    /// Starting in a sentence keeps its attribution, even if its opening quote
    /// is off screen. Never cut a number or pronunciation expansion in half.
    private func remainder(_ part: NarrationSegment, from offset: Int) -> NarrationSegment {
        guard let first = part.spans.first else { return part }
        let origin = part.range.location - Int(first.start)
        var spans = Array(part.spans.drop(while: { origin + Int($0.end) <= offset }))
        guard let left = spans.first else { return part }
        let delta = left.verbatim ? UInt32(max(0, offset - origin - Int(left.start))) : 0
        let cut = left.spokenStart + delta
        spans[0].start += delta
        spans[0].spokenStart = cut
        for i in spans.indices {
            spans[i].spokenStart -= cut
            spans[i].spokenEnd -= cut
        }
        let start = origin + Int(spans[0].start)
        let rest = (part.spoken as NSString).substring(from: Int(cut))
        let old = part.take
        let take = NarrationTake(stressed(rest, spans: spans, origin: origin), voice: old.voice, design: old.design,
                                 pace: old.pace, gainDB: old.gainDB, pauseMS: old.pauseMS)
        return NarrationSegment(range: NSRange(location: start, length: NSMaxRange(part.range) - start),
                                spoken: rest, speaker: part.speaker, take: take, spans: spans)
    }

    private func masked(_ span: NSRange) -> String {
        let line = NSMutableString(string: words.substring(with: span))
        text.enumerateAttributes(in: span, options: [.longestEffectiveRangeNotRequired]) { attributes, part, _ in
            let link = attributes[.link] as? URL
            let control = attributes[.attachment] != nil || link.map(Renderer.isOwn) == true
            guard control || attributes[.narrationSkip] != nil || link?.scheme == "inkling-note" else { return }
            let masked = String(repeating: control ? "\n" : "\u{2063}", count: part.length)
            line.replaceCharacters(in: NSRange(location: part.location - span.location, length: part.length), with: masked)
        }
        return line as String
    }

    private func segments(in span: NSRange, complete: Bool) -> [NarrationSegment] {
        let before = NSRange(location: max(0, span.location - 480), length: min(480, span.location))
        let after = NSRange(location: NSMaxRange(span), length: min(480, words.length - NSMaxRange(span)))
        let phrases = narrationReading(text: masked(span), before: masked(before), after: masked(after),
                                       cast: profile.usesCast, readings: profile.readings)
        return phrases.enumerated().compactMap { index, phrase in
            guard let first = phrase.spans.first, let last = phrase.spans.last else { return nil }
            let range = NSRange(location: span.location + Int(first.start), length: Int(last.end - first.start))
            let heading = text.attribute(.narrationHeading, at: range.location, effectiveRange: nil) != nil
            var pause = phrase.pauseMs
            if complete, heading, index == phrases.count - 1 { pause = max(820, pause) }
            let neural = stressed(phrase.spoken, spans: phrase.spans, origin: span.location)
            let take = profile.take(for: phrase, text: neural, pause: pause)
            return NarrationSegment(range: range, spoken: phrase.spoken, speaker: phrase.speaker, take: take, spans: phrase.spans)
        }
    }

    /// Use the engine's word stress only for short, explicit emphasis. Many
    /// content words already have primary stress, so let one nearby word
    /// recede as well. The markup never enters the page or system utterance.
    private func stressed(_ spoken: String, spans: [NarrationSpan], origin: Int) -> String {
        guard profile.narrator.voice != .system, let first = spans.first, let last = spans.last else { return spoken }
        let range = NSRange(location: origin + Int(first.start), length: Int(last.end - first.start))
        var marked = false
        text.enumerateAttribute(.narrationStress, in: range) { value, _, stop in
            if value != nil { marked = true; stop.pointee = true }
        }
        guard marked else { return spoken }
        let line = NSMutableString(string: spoken)
        var words: [(range: NSRange, word: String, stressed: Bool)] = []
        for span in spans where span.verbatim {
            let offset = Int(span.spokenStart)
            let token = line.substring(with: NSRange(location: offset, length: Int(span.spokenEnd) - offset))
            let word = token.trimmingCharacters(in: .punctuationCharacters)
            guard !word.isEmpty, word.allSatisfy({ $0.isASCII && $0.isLetter }),
                  word.count == 1 || word != word.uppercased() else { continue }
            let start = (token as NSString).range(of: word).location
            let focus = text.attribute(.narrationStress, at: origin + Int(span.start) + start, effectiveRange: nil) != nil
            words.append((NSRange(location: offset + start, length: word.utf16.count), word, focus))
        }
        var softer: Set<Int> = []
        for i in words.indices where words[i].stressed {
            for j in [i + 1, i - 1, i + 2, i - 2] where words.indices.contains(j) {
                let neighbor = words[j]
                guard !neighbor.stressed, neighbor.word.count >= 3,
                      !["the", "was", "and", "for", "but", "are"].contains(neighbor.word.lowercased()) else { continue }
                let start = NSMaxRange(words[min(i, j)].range)
                let gap = NSRange(location: start, length: words[max(i, j)].range.location - start)
                guard line.rangeOfCharacter(from: .punctuationCharacters, options: [], range: gap).location == NSNotFound else { continue }
                softer.insert(j)
                break
            }
        }
        for i in words.indices.reversed() where words[i].stressed || softer.contains(i) {
            let (range, word, focus) = words[i]
            line.replaceCharacters(in: range, with: "[\(word)](\(focus ? "+2" : "-1"))")
        }
        return line as String
    }
}
