import CryptoKit
import Foundation
import InklingCore

/// Owns no reading position, selection, or audio player. Playback uses a separate
/// cursor over the same rendered text and derives exactly the same segment keys.
@MainActor
final class NarrationBook: BookRenderSource {
    let bookID: String
    let rendered: Rendered
    private let voices: NarrationVoices
    private let textID: String
    private var cached: (profile: NarrationProfile, fingerprint: String)?
    private var plan: NarrationPlan?

    init(id: String, rendered: Rendered, voices: NarrationVoices) {
        bookID = id
        self.rendered = rendered
        self.voices = voices
        textID = rendered.narrationID.isEmpty ? SHA256.hash(data: Data(rendered.text.string.utf8)).base64 : rendered.narrationID
    }

    var chapterCount: Int { rendered.chapters.count }
    var fingerprint: String {
        let profile = voices.profile(for: bookID)
        if let cached, cached.profile == profile { return cached.fingerprint }
        let identity = profile.fingerprint(of: textID)
        cached = (profile, identity)
        return identity
    }

    func length(chapter: Int) -> Int? {
        rendered.chapters.indices.contains(chapter) ? rendered.chapters[chapter].length : nil
    }

    func next(chapter: Int, offset: Int) -> BookRenderPiece? {
        guard let length = length(chapter: chapter), offset >= 0, offset < length else { return nil }
        let profile = voices.profile(for: bookID)
        if plan?.profile != profile { plan = NarrationPlan(rendered.text, profile: profile) }
        let bounds = rendered.chapters[chapter]
        guard let segment = plan?.next(from: bounds.location + offset),
              segment.range.location < NSMaxRange(bounds) else { return nil }
        let end = NSMaxRange(segment.range) - bounds.location
        let take = segment.take
        if segment.needsSystem { return BookRenderPiece(key: take.key, nextOffset: end, synthesize: nil) }
        return BookRenderPiece(key: take.key, nextOffset: end) { [source = voices.source] in
            try await source.synthesize(take)
        }
    }

    /// Opening a render from disk must not call Shelf.open, which changes Keep Reading.
    static func reopen(id: String, shelf: Shelf, voices: NarrationVoices) async -> NarrationBook? {
        guard let item = shelf.item(id) else { return nil }
        let library = shelf.library, folder = shelf.libraryFolder
        let look = shelf.look
        let set = Typesetting(face: look.face, size: 19, lineHeight: 1.6, titleSize: 32,
                              palette: shelf.palette(for: look.tone), column: CGFloat(look.pageWidth))
        let byline = Self.byline(for: item)
        guard let rendered = try? await Shelf.offMain({
            let book = try library.narrationBook(id: id)
            return Renderer.render(book, set: set, folder: folder, byline: byline)
        }), !Task.isCancelled else { return nil }
        return NarrationBook(id: id, rendered: rendered, voices: voices)
    }

    static func byline(for item: Item) -> String? {
        guard item.kind == .article else { return nil }
        return [item.author, item.site, item.minutes.map { "\($0) min" }].compactMap(\.self).joined(separator: "  ·  ")
    }

    /// Scan only when the cast editor is open. A book with thousands of
    /// dialogue lines must not block scrolling or starting playback.
    @concurrent nonisolated static func speakers(in text: String) async -> [String] {
        var counts: [String: Int] = [:]
        var printed: [String: String] = [:]
        // Use a separate cursor over the plain text on this executor. A fixed
        // slice can cut a tag in half and put half a name on the cast list.
        let narrator = Narrator(voice: .inkling, design: VoiceDesign())
        let profile = NarrationProfile(narrator: narrator, cast: BookCast(enabled: true), readings: [:])
        let plan = NarrationPlan(NSAttributedString(string: text), profile: profile)
        var offset = 0
        while !Task.isCancelled, let part = plan.next(from: offset) {
            offset = NSMaxRange(part.range)
            guard let name = part.speaker else { continue }
            let key = name.lowercased()
            if printed[key] == nil { printed[key] = name }
            counts[key, default: 0] += 1
        }
        return counts.keys.sorted { a, b in
            counts[a] == counts[b] ? a < b : counts[a, default: 0] > counts[b, default: 0]
        }.compactMap { printed[$0] }
    }
}
