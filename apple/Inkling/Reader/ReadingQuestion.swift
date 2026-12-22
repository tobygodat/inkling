import Foundation
import InklingCore

struct ReadingQuestion {
    let question: String
    let instruction: String
    let context: AskAbout?
    let sampled: Bool
    let citations: [Citation]
}

#if os(iOS)
extension ReaderModel {
    var readingOffset: Int {
        guard !rendered.chapters.isEmpty else { return 0 }
        return anchor?.character ?? character(chapter: chapter, fraction: fraction)
    }

    var canRecap: Bool {
        guard let start = rendered.prose.first?.location else { return false }
        return readingOffset > start
    }

    func request(_ suggestion: AskSuggestion, selection: NSRange?) -> ReadingQuestion? {
        guard rendered.chapters.indices.contains(chapter) else { return nil }
        let text = rendered.text.string as NSString
        // A deliberate selection may include the article title.
        let chapters = selection == nil || suggestion == .recap ? rendered.prose : rendered.chapters
        var context: AskAbout?
        let scope: ReadingScope
        let question: String
        let instruction: String
        switch suggestion {
        case .explain:
            let start = min(max(readingOffset, chapters[chapter].location), text.length)
            let passage = selection ?? NSRange(location: start, length: min(1200, text.length - start))
            guard passage.length > 0 else { return nil }
            scope = .selection(passage)
            if selection != nil {
                let chapterRange = rendered.prose[rendered.chapter(at: passage.location)]
                let lower = max(chapterRange.location, passage.location - 450)
                let upper = min(NSMaxRange(chapterRange), NSMaxRange(passage) + 450)
                if upper > lower {
                    let surrounding = NSRange(location: lower, length: min(4_000, upper - lower))
                    let words = text.substring(with: text.rangeOfComposedCharacterSequences(for: surrounding))
                    context = AskAbout(label: item.title, text: words)
                }
            }
            question = selection == nil ? "Explain this passage." : "Explain this selection."
            instruction = "Explain the cited words in context, in plain language. Use a concrete example if helpful."
        case .summarize:
            scope = selection.map(ReadingScope.selection) ?? .chapter(chapter)
            let subject = selection != nil ? "selection" : (item.kind == .article ? "article" : "chapter")
            question = "Summarize this \(subject)."
            instruction = "Give the main idea and its most important supporting points. Use only the provided text."
        case .recap:
            scope = .recap(before: readingOffset)
            question = "Recap what I’ve read so far."
            instruction = "Help me pick up where I left off. Focus on the latest ideas and how they connect. Use only these earlier passages. Do not reveal, predict or refer to anything later."
        default: return nil
        }

        var sources: [Citation] = []
        let excerpts = scope.excerpts(in: text, chapters: chapters)
        for span in excerpts.ranges {
            guard let passage = rendered.passage(for: span, made: 0), !passage.words.isEmpty else { continue }
            let title = chapters.count > 1 ? rendered.titles[Int(passage.chapter)] : ""
            sources.append(Citation(n: UInt32(sources.count + 1), item: item.id, title: item.title, place: title,
                                    chapter: passage.chapter, start: passage.start, end: passage.end, words: passage.words))
        }
        guard !sources.isEmpty else { return nil }
        return ReadingQuestion(question: question, instruction: instruction, context: context, sampled: excerpts.sampled, citations: sources)
    }
}
#endif
