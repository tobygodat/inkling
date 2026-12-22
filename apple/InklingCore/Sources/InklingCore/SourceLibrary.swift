import Foundation

public nonisolated struct SourceLibrary: Sendable {
    public struct Imported: Sendable {
        public let id: String
        public let added: Bool
        public let progress: Float

        public init(id: String, added: Bool, progress: Float) {
            self.id = id
            self.added = added
            self.progress = progress
        }
    }

    public let library: Library
    public init(library: Library) { self.library = library }

    public static func position(_ progress: Double, chapters: UInt32) -> (chapter: UInt32, fraction: Float) {
        let count = max(1, chapters)
        let at = (progress.isFinite ? max(0, min(1, progress)) : 0) * Double(count)
        let chapter = min(count - 1, UInt32(at))
        return (chapter, Float(at - Double(chapter)))
    }

    public func existing(_ url: URL) -> Imported? {
        guard let item = library.existingItem(id: articleIdentifier(url: url.absoluteString)) else { return nil }
        return .init(id: item.id, added: false, progress: item.progress)
    }

    public func insert(_ entry: SourceEntry, from source: SourceConnection, pictures: Fetcher,
                       file: URL? = nil) throws -> Imported {
        let input: SourceInput
        switch entry.format {
        case .article:
            guard let link = entry.url, let url = SourceAddress.cleaned(link.absoluteString) else {
                throw SourceFailure("This entry doesn’t have a public web address.")
            }
            if let stored = existing(url) ?? existing(link) { return stored }
            guard let html = entry.html, !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw SourceFailure("This page had no readable text.")
            }
            input = .page(url: url.absoluteString, html: Self.wrap(html, entry: entry, source: source))
        case .pdf, .epub:
            guard let file, file.isFileURL else { throw SourceFailure("This file isn’t available for download.") }
            input = .file(path: file.path)
        case .highlights:
            throw SourceFailure("Save highlights to the notebook.")
        }
        let new = try library.importSource(input: input, progress: Float(entry.progress ?? 0),
                                           archived: entry.archived, fetcher: pictures)
        return .init(id: new.item.id, added: new.added, progress: new.item.progress)
    }

    private static func wrap(_ html: String, entry: SourceEntry, source: SourceConnection) -> String {
        let beginning = html.prefix(8192)
        if beginning.range(of: "<html", options: .caseInsensitive) != nil ||
            beginning.range(of: "<!doctype", options: .caseInsensitive) != nil { return html }
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }
        let title = escape(entry.title)
        let byline = entry.author.map { "<meta name=\"citation_author\" content=\"\(escape($0))\">" } ?? ""
        let publisher = source.kind.subscription ? "<meta property=\"og:site_name\" content=\"\(escape(source.name))\">" : ""
        let body = html.contains("<") ? html : "<p>\(escape(html))</p>"
        return """
        <!doctype html><html><head><title>\(title)</title><meta name="citation_title" content="\(title)">
        \(byline)\(publisher)</head><body><article class="instapaper_body">\(body)</article></body></html>
        """
    }
}
