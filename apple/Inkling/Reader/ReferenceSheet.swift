#if os(iOS)
import InklingCore
import SwiftUI

enum ReadingReference: Hashable, Identifiable {
    case note(chapter: Int, number: Int)
    case page(URL, label: String)

    var id: Self { self }
}

/// A note stays on the stack while the reader follows its sources. Closing
/// the sheet at any depth returns to the original line.
struct ReferenceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Shelf.self) private var shelf
    let reference: ReadingReference
    let book: Book?
    @State private var path: [URL] = []
    @State private var noteHeight: CGFloat = 124

    private var detents: Set<PresentationDetent> {
        if typeSize >= .xxxLarge { return [.large] }
        if case .note = reference, path.isEmpty {
            return [.height(min(max(noteHeight + 64, 150), 350)), .large]
        }
        return [.medium, .large]
    }

    var body: some View {
        NavigationStack(path: $path) {
            content(reference)
                .navigationDestination(for: URL.self) { url in
                    content(.page(url, label: ""))
                }
        }
        .presentationDetents(detents)
    }

    private func content(_ item: ReadingReference) -> some View {
        let look = shelf.look.scaled(for: typeSize)
        let type = PageTypography(look)
        return Group {
            switch item {
            case let .note(chapter, number):
                ScrollView {
                    if let text = note(chapter: chapter, number: number) {
                        Text(Self.inline(text))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 16)
                            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { noteHeight = $0 }
                            .accessibilityIdentifier("reference-note")
                    } else {
                        Text("This note isn’t in the saved copy.").padding()
                    }
                }
            case let .page(url, label):
                LinkedPage(url: url, label: label)
                    .id(url)
            }
        }
        .font(Font(Fonts.reading(look.face, size: type.size)))
        .lineSpacing(max(2, type.size * (type.lineHeight - 1.25)))
        .foregroundStyle(Color(palette.ink))
        .tint(Color(palette.navigation))
        .background(Color(palette.ground).ignoresSafeArea())
        .environment(\.openURL, OpenURLAction { url in
            guard SharedArticle(url.absoluteString) != nil else { return .discarded }
            path.append(url)
            return .handled
        })
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Group {
                    switch item {
                    case let .note(_, number):
                        Text("Note \(number)")
                    case .page(let url, _):
                        Text(url.host() ?? url.absoluteString)
                    }
                }
                .lineLimit(1)
                .truncationMode(.middle)
                .font(.inter(15, weight: .medium, relativeTo: .subheadline))
                .foregroundStyle(Color(palette.ink))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Close")
                .accessibilityIdentifier("close-reference")
            }
        }
    }

    private func note(chapter: Int, number: Int) -> String? {
        guard let book, book.chapters.indices.contains(chapter) else { return nil }
        let prefix = "[^\(number)]: "
        let line = book.chapters[chapter].text.split(separator: "\n").first { $0.hasPrefix(prefix) }
        return line.map { String($0.dropFirst(prefix.count)) }
    }

    nonisolated static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

/// Read the saved copy first, even offline. Looking at a page never sets
/// opened, changes its archive status, saves images or starts a reading timer.
private struct LinkedPage: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    let url: URL
    let label: String
    @State private var loaded: Excerpt?
    @State private var failed = false
    @State private var attempt = 0
    @State private var saving = false
    @State private var saveError: String?

    private var isSaved: Bool {
        shelf.item(loaded?.id ?? articleIdentifier(url: url.absoluteString)) != nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let title = loaded?.title ?? (label.isEmpty ? nil : label) {
                    Text(title)
                        .font(.serif(25, weight: .semibold, relativeTo: .title2))
                        .lineSpacing(1)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("preview-title")
                }
                if let loaded {
                    if let author = loaded.author, !author.isEmpty {
                        Text(author)
                            .font(.inter(14, relativeTo: .subheadline))
                            .foregroundStyle(Color(palette.muted))
                    }
                    ForEach(loaded.paragraphs.indices, id: \.self) { index in
                        Text(loaded.paragraphs[index])
                            .textSelection(.enabled)
                            .accessibilityIdentifier(index == 0 ? "preview-body" : "preview-paragraph-\(index)")
                    }
                } else if failed {
                    Text(url.absoluteString)
                        .font(.inter(14, relativeTo: .subheadline))
                        .foregroundStyle(Color(palette.muted))
                        .textSelection(.enabled)
                    Text("This page couldn’t be previewed.")
                    Button("Try again") { failed = false; attempt += 1 }
                        .font(.inter(16, weight: .semibold))
                        .frame(minHeight: 44)
                        .foregroundStyle(Color(palette.navigation))
                        .accessibilityIdentifier("preview-retry")
                } else {
                    ProgressView().accessibilityLabel("Loading preview")
                        .frame(maxWidth: .infinity, minHeight: 60)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                if let saveError {
                    Text(saveError)
                        .font(.inter(14, relativeTo: .footnote))
                        .foregroundStyle(Color(palette.muted))
                }
                actions
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 10)
            .background(Color(palette.ground))
        }
        .task(id: attempt) { await load() }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button {
                UIApplication.shared.open(url)
            } label: {
                Label("Open", systemImage: "arrow.up.right.square")
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Color(palette.segment), in: .capsule)
                    .contentShape(.capsule)
            }
            .accessibilityIdentifier("preview-open")
            Button { save() } label: {
                Group {
                    if saving {
                        ProgressView().accessibilityLabel("Saving")
                    } else if isSaved {
                        Label("Saved", systemImage: "checkmark")
                    } else {
                        Label("Save", systemImage: "bookmark")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(.capsule)
                .foregroundStyle(Color(isSaved ? palette.navigation : palette.ground))
                .background(isSaved ? Color(palette.navigation).opacity(0.13) : Color(palette.navigation), in: .capsule)
            }
            .accessibilityIdentifier("preview-save")
            .disabled(isSaved || saving || (loaded == nil && !failed))
        }
        .font(.inter(16, weight: .semibold, relativeTo: .body))
        .buttonStyle(InklingPressStyle())
    }

    private func load() async {
        guard loaded == nil else { return }
        let library = shelf.library
        let id = articleIdentifier(url: url.absoluteString)
        do {
            let result: Excerpt
            if shelf.item(id) != nil {
                result = try await Shelf.offMain { try Excerpt(book: library.book(id: id), page: nil) }
            } else {
                let session = ArticlePage.ephemeralSession()
                defer { session.invalidateAndCancel() }
                let page = try await ArticlePage.load(url, session: session, preview: true)
                try Task.checkCancellation()
                result = try await Shelf.offMain {
                    let book = try previewArticle(url: page.url.absoluteString, html: page.html)
                    return Excerpt(book: book, page: page)
                }
            }
            if !Task.isCancelled { loaded = result }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    private func save() {
        guard !saving, !isSaved else { return }
        saving = true
        saveError = nil
        Task {
            defer { saving = false }
            do {
                if let page = loaded?.page {
                    _ = try await shelf.save(page: page)
                } else {
                    _ = try await shelf.save(link: url.absoluteString)
                    failed = false
                    await load()
                }
            } catch {
                saveError = Shelf.words(error)
            }
        }
    }
}

/// A short excerpt of the publisher’s prose, never a generated summary.
private nonisolated struct Excerpt: Sendable {
    let id: String
    let title: String
    let author: String?
    let paragraphs: [AttributedString]
    let page: ArticlePage?

    init(book: Book, page: ArticlePage?) {
        id = book.id
        title = book.title
        author = book.author
        self.page = page
        var prose: [AttributedString] = []
        var length = 0
        for line in (book.chapters.first?.text ?? "").split(separator: "\n") {
            if line.hasPrefix("[^") && line.contains("]: ") { break }
            guard !line.hasPrefix("#"), !line.hasPrefix("!["), !line.hasPrefix("|"), line != book.title else { continue }
            let raw = String(line.prefix(4_096)).replacing(#/\[\^[0-9]+\]/#, with: "")
            var paragraph = ReferenceSheet.inline(raw)
            let room = 820 - length
            if paragraph.characters.count > room {
                let end = paragraph.characters.index(paragraph.startIndex, offsetBy: room)
                let cut = paragraph.characters[..<end].lastIndex(of: " ") ?? end
                paragraph = AttributedString(paragraph[..<cut]) + AttributedString("…")
            }
            prose.append(paragraph)
            length += paragraph.characters.count
            if length > 700 || prose.count == 3 { break }
        }
        if prose.isEmpty, let summary = book.source?.excerpt { prose.append(AttributedString(summary)) }
        self.paragraphs = prose
    }
}
#endif
