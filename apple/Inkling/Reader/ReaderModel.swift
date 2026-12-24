import Foundation
import InklingCore
import Observation

/// One open item: its text as drawn, its highlights and the reader's place, kept through the
/// bridge as they change.
@Observable
final class ReaderModel {
    let item: Item
    let narration: Narration
    private(set) var rendered: Rendered
    /// The item's highlights as the shelf keeps them, shared with every other reader of the item.
    var highlights: [Passage] { shelf.highlights(item.id) }
    /// The chapter and how far through it, as the reader scrolls.
    private(set) var chapter: Int
    private(set) var fraction: Double
    /// The formatted place shown in the bar. Stored so the bar only redraws when its words change,
    /// not on every scrolled frame.
    private(set) var placeText: String
    /// Where the text should scroll to once, on opening or when a highlight is chosen.
    var jump: Int?
    /// How far down the line the page started, when `jump` restores a place exactly.
    var jumpWithin: CGFloat = 0
    /// The line at the top of the column as the reader left it: what a redraw in a new look opens
    /// at, so changing the paper or the size never moves the text.
    @ObservationIgnored private(set) var anchor: Anchor?
    #if os(iOS)
    /// How far the title has come into the bar: not at all while the headline is on screen. A book
    /// has no headline of its own, so its title stays there.
    var headed: CGFloat = 0
    var reference: ReadingReference?

    /// Whether `item` opens at its headline.
    static func opensAtTitle(_ item: Item, shelf: Shelf) -> Bool {
        let place = shelf.pendingPlace(for: item.id) ?? (Int(item.chapter), Double(item.fraction))
        return item.kind == .article && place.0 == 0 && place.1 == 0
    }

    func follow(_ url: URL, label: String) {
        if let chapter = Renderer.chapter(of: url) {
            go(toChapter: chapter, .glide)
        } else if url == Renderer.done {
            done?()
        } else if url == Renderer.finish {
            finish?()
        } else if let match = url.absoluteString.wholeMatch(of: #/inkling-(note|location):([0-9]+):([0-9]+)/#),
                  let chapter = Int(match.2), let target = Int(match.3), rendered.chapters.indices.contains(chapter) {
            if match.1 == "note" {
                reference = .note(chapter: chapter, number: target)
            } else if let run = rendered.runs.first(where: { $0.chapter == chapter && $0.source.upperBound > target }) {
                narration.stop()
                motion = .fade
                jumpWithin = 0
                jump = run.rendered.location + run.offset(of: target)
            }
        } else if SharedArticle(url.absoluteString) != nil {
            reference = .page(url, label: label)
        }
    }

    /// Captures the reader page on the GPU for the new paper to spread over.
    @ObservationIgnored var snapshot: (() -> PlatformView?)?
    #else
    /// Draws the text as it is on screen, for the new paper to spread over.
    @ObservationIgnored var snapshot: (() -> PlatformImage?)?
    #endif
    /// Counts the times a finger lands on the text, which hurries a paper still spreading.
    var touches = 0
    /// Whether the text stands at its place yet, which a new paper waits for before it spreads.
    var ready = false
    /// How the text gets to `jump`.
    var motion = Motion.instant
    /// The text selected, for Highlight in the menu bar and for Ask.
    var selection = NSRange()
    /// Whether the bars are out of the way: on iPhone they hide as the reader scrolls on and come
    /// back on a scroll back or a tap.
    var chromeHidden = false
    /// Archives the item and leaves it, from "Done" at its end.
    @ObservationIgnored var done: (() -> Void)?
    /// Marks a book finished without archiving it, from the end-of-book control.
    @ObservationIgnored var finish: (() -> Void)?
    private let shelf: Shelf

    init(item: Item, rendered: Rendered, shelf: Shelf, at anchor: Anchor? = nil, narration: Narration = Narration()) {
        self.item = item
        self.narration = narration
        self.rendered = rendered
        self.shelf = shelf
        narration.attach(id: item.id, rendered: rendered)
        let saved = shelf.pendingPlace(for: item.id)
        let initialChapter = min(saved?.chapter ?? Int(item.chapter), max(rendered.chapters.count - 1, 0))
        let initialFraction = saved?.fraction ?? Double(item.fraction)
        chapter = initialChapter
        fraction = initialFraction
        placeText = Self.formatPlace(item: item, titles: rendered.titles, chapter: initialChapter, fraction: initialFraction)
        jump = rendered.chapters.isEmpty ? nil : anchor?.character ?? character(chapter: initialChapter, fraction: initialFraction)
        jumpWithin = anchor?.within ?? 0
        self.anchor = anchor
        #if os(iOS)
        headed = item.kind == .article && (jump ?? 0) == 0 ? 0 : 1
        #endif
        jump.map(rendered.preparePictures(around:))
    }

    /// The same text drawn in a new paper, which the text on screen takes without moving.
    func recolour(_ rendered: Rendered) {
        self.rendered = rendered
    }

    var progress: Double {
        Self.progress(chapter: chapter, chapters: rendered.chapters.count, fraction: fraction)
    }

    var isFinished: Bool { progress >= 0.98 }

    /// Marks the open item finished or unread without archiving or erasing highlights.
    /// Marking unread returns the page to the start so subsequent scrolls don't re-finish it.
    func setFinished(_ finished: Bool) {
        narration.stop()
        let targetChapter = finished ? max(0, chapters - 1) : 0
        let targetFraction = finished ? 1.0 : 0.0
        chapter = targetChapter
        fraction = targetFraction
        placeText = Self.formatPlace(item: item, titles: rendered.titles, chapter: targetChapter, fraction: targetFraction)
        shelf.setFinished(item, finished)
        #if os(iOS)
        if finished {
            shelf.finishReading(item.id)
        } else if let start = rendered.chapters.first?.location {
            touches += 1
            motion = .fade
            jumpWithin = 0
            jump = start
        }
        #endif
    }

    var minutesLeft: Int? {
        item.minutes.map { max(0, Int((Double($0) * (1 - progress)).rounded(.up))) }
    }

    var highlightRanges: [NSRange] { highlights.compactMap(range(of:)) }

    /// Where each highlight is drawn, found once: one that moved is searched for through the book.
    @ObservationIgnored private var ranges: [Passage: NSRange?] = [:]

    private func range(of passage: Passage) -> NSRange? {
        if let known = ranges[passage] { return known }
        let moved = shelf.library.movedChapter(id: item.id, chapter: passage.chapter)
            .flatMap { rendered.chapters.indices.contains(Int($0.chapter)) ? character(chapter: Int($0.chapter), fraction: Double($0.fraction)) : nil }
        let found = rendered.range(of: passage, from: moved)
        ranges[passage] = .some(found)
        return found
    }

    /// The reader's place from the first character on screen; `atEnd` when the text's end shows.
    func scrolled(to line: Anchor, atEnd: Bool) {
        guard anchor != line else { return }
        anchor = line
        // At a new width the restored line can start earlier than the saved character.
        guard ready else { return }
        // Its file was added while it was open, which divided it into other chapters.
        if let now = shelf.item(item.id), now.chapters != item.chapters { return }
        let character = line.character
        let chapterNow = atEnd ? rendered.chapters.count - 1 : rendered.chapter(at: character)
        let span = rendered.chapters[chapterNow]
        let fractionNow = atEnd ? 1 : min(1, max(0, Double(character - span.location) / Double(max(span.length, 1))))
        guard chapterNow != chapter || Float(fractionNow) != Float(fraction) else { return }
        #if os(iOS)
        if progress < 0.98, Self.progress(chapter: chapterNow, chapters: chapters, fraction: fractionNow) >= 0.98 {
            shelf.finishReading(item.id)
        }
        #endif
        self.chapter = chapterNow
        self.fraction = fractionNow
        let words = Self.formatPlace(item: item, titles: rendered.titles, chapter: chapterNow, fraction: fractionNow)
        if words != placeText { placeText = words }
        shelf.keepPlace(item.id, chapter: chapterNow, fraction: fractionNow)
    }

    private static func progress(chapter: Int, chapters: Int, fraction: Double) -> Double {
        min(1, (Double(chapter) + fraction) / Double(max(chapters, 1)))
    }

    private static func formatPlace(item: Item, titles: [String], chapter: Int, fraction: Double) -> String {
        let progress = Self.progress(chapter: chapter, chapters: titles.count, fraction: fraction)
        return placeLabel(item: item, progress: progress, chapter: titles.indices.contains(chapter) ? titles[chapter] : nil)
    }

    static func placeLabel(item: Item, progress: Double, chapter: String? = nil) -> String {
        let percent = "\(Int((progress * 100).rounded()))%"
        if item.kind == .article {
            if progress >= 0.98 { return "Finished" }
            return item.remainingTime(at: progress) ?? percent
        }
        return chapter.map { "\($0) · \(percent)" } ?? percent
    }

    func character(chapter: Int, fraction: Double) -> Int {
        let span = rendered.chapters[chapter]
        // The stored Float can land just below a line boundary after scaling back to UTF-16.
        return span.location + Int((Double(span.length) * min(max(fraction, 0), 1)).rounded())
    }

    /// The highlight that covers the whole of `selection`, if one does.
    func highlight(covering selection: NSRange) -> Passage? {
        highlights.first { passage in
            range(of: passage).map { NSIntersectionRange($0, selection).length == selection.length && selection.length > 0 } ?? false
        }
    }

    func highlight(_ selection: NSRange) {
        let made = UInt64(Date().timeIntervalSince1970 * 1000)
        guard let passage = rendered.passage(for: selection, made: made), let drawn = range(of: passage) else { return }
        let overlapped = highlights.filter { range(of: $0).map { NSIntersectionRange($0, drawn).length > 0 } ?? false }
        shelf.addHighlight(passage, over: overlapped, for: item.id)
    }

    /// Highlights the selection, or removes the highlight it is inside.
    func toggleHighlight() {
        guard selection.length > 0 else { return }
        if let passage = highlight(covering: selection) { remove(passage) } else { highlight(selection) }
    }

    func remove(_ passage: Passage) {
        shelf.removeHighlight(passage, for: item.id)
    }

    func listen() {
        listen(from: selection)
    }

    func listen(from range: NSRange) {
        let start = range.length > 0 ? range.location : (anchor?.character ?? jump ?? 0)
        narration.start(in: rendered.text, at: start, title: item.title)
    }

    #if os(iOS)
    func ask(about range: NSRange, explain: Bool) {
        let asker = shelf.asker
        asker.place = .reading(self)
        asker.openSelection(range, explain: explain)
    }
    #endif

    func go(to passage: Passage) {
        guard let location = range(of: passage)?.location else { return }
        narration.stop()
        #if os(iOS)
        touches += 1
        #endif
        motion = .fade
        jump = location
    }

    var chapters: Int { rendered.chapters.count }

    /// Goes to the start of chapter `index`, if the book has one.
    func go(toChapter index: Int, _ motion: Motion) {
        guard rendered.chapters.indices.contains(index) else { return }
        narration.stop()
        #if os(iOS)
        touches += 1
        #endif
        self.motion = motion
        jump = rendered.chapters[index].location
    }

    /// How the text moves to a place. A keyboard command jumps, because it is pressed often and
    /// any motion would make it feel slow. "Next: …" glides, because the next chapter is just
    /// below. A chapter chosen from Contents dips out and in, rising from the direction it is in,
    /// because scrolling through pages to get there would only blur. Reduce Motion keeps only the
    /// dip's fade.
    enum Motion {
        case instant, glide, fade
    }

    /// The line's first UTF-16 offset and how far down it the page starts in line heights.
    struct Anchor: Equatable {
        var character: Int
        var within: CGFloat
    }
}
