#if os(iOS)
import InklingCore
import SwiftUI

struct SourceItems: View {
    let id: String
    @Environment(\.palette) private var palette
    @Environment(Shelf.self) private var shelf
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var options = false
    @State private var selected = ""
    private var sources: Sources { shelf.sources }

    var body: some View {
        if let source = sources.connection(id) {
            let members = sources.catalog.references.values.filter { $0.connection == id }
            let labels = Dictionary(grouping: members, by: \.itemID).mapValues { $0.flatMap(\.tags) }
            let tags = Set(labels.values.joined()).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            let items = shelf.items.filter { item in
                guard let names = labels[item.id], selected.isEmpty || names.contains(selected) else { return false }
                return query.isEmpty || ([item.title, item.author ?? "", item.site ?? ""] + names)
                    .contains { $0.localizedStandardContains(query) }
            }
            let active = items.filter { $0.archived == 0 }
            let archived = items.filter { $0.archived != 0 }
            ItemList(groups: [(archived.isEmpty ? "" : "Saved", active), ("Archived", archived)]) {
                EmptyState(query.isEmpty && selected.isEmpty ? "No saved items here" : "No results",
                           systemImage: query.isEmpty ? source.kind.symbol : "magnifyingglass")
            } header: {
                VStack(alignment: .leading, spacing: 0) {
                    if sources.working == id {
                        HStack { ProgressView().controlSize(.small); Text(sources.status) }
                            .font(.inter(14, relativeTo: .subheadline))
                            .frame(minHeight: 44)
                    } else if let issue = source.problem {
                        Text(issue).font(.inter(14, relativeTo: .subheadline))
                            .padding(.vertical, 8)
                    }
                    HStack {
                        if !tags.isEmpty {
                            Menu {
                                Picker("Collection or tag", selection: $selected) {
                                    Text("All").tag("")
                                    ForEach(tags, id: \.self) { Text($0).tag($0) }
                                }
                            } label: {
                                Label(selected.isEmpty ? "All tags" : selected, systemImage: "tag")
                                    .lineLimit(1).frame(minHeight: 44)
                            }
                            .accessibilityIdentifier("source-tags")
                        }
                        Spacer(minLength: 8)
                        if source.kind.refreshable {
                            Button("Refresh", systemImage: "arrow.clockwise") {
                                Task { await sources.refresh(id) }
                            }
                            .disabled(sources.busy)
                            .accessibilityIdentifier("source-refresh")
                            .frame(minHeight: 44)
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.inter(15, weight: .medium, relativeTo: .subheadline))
                    .tint(Color(palette.navigation))
                    if source.kind == .readwise || source.kind == .raindrop { ImportedHighlightLink(inline: true) }
                }
            }
            .navigationTitle(source.name)
            .phoneSearch(text: $query, prompt: "Titles, authors and tags")
            .toolbar {
                if source.kind.refreshable {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Source settings", systemImage: "slider.horizontal.3") { options = true }
                            .accessibilityIdentifier("source-settings")
                            .disabled(sources.busy)
                    }
                }
            }
            .sheet(isPresented: $options) {
                SourceSettings(source: source).environment(\.palette, palette)
            }
        } else {
            Color.clear.onAppear { dismiss() }
        }
    }
}

private struct SourceSettings: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State var source: SourceConnection
    @State private var problem: String?
    @State private var confirming = false

    var body: some View {
        NavigationStack {
            Form {
                SwiftUI.Section {
                    DestinationPicker(label: "New items", selection: $source.destination)
                    Toggle("Update on open", isOn: $source.automatic).tint(palette.switchTint)
                    if source.kind == .readwise {
                        Toggle("Send progress to Reader", isOn: $source.sendProgress).tint(palette.switchTint)
                    }
                } footer: {
                    if source.kind == .readwise {
                        Text("Reader accepts progress for articles and EPUBs. To export your highlights, connect Readwise in Account & Feeds.")
                    }
                }
                .listRowBackground(Color(palette.surface))
                SwiftUI.Section {
                    Button(source.kind.subscription ? "Unfollow" : "Disconnect") { confirming = true }
                        .tint(Color(palette.ink))
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("source-disconnect")
                    if let problem { Text(problem).font(.inter(14, relativeTo: .subheadline)) }
                } footer: {
                    Text("Saved items and highlights stay in Inkling.")
                        .accessibilityIdentifier("disconnect-explanation")
                }
                .listRowBackground(Color(palette.surface))
            }
            .scrollContentBackground(.hidden)
            .background(Color(palette.ground))
            .font(.inter(16, relativeTo: .body))
            .navigationTitle(source.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { shelf.sources.configure(source); dismiss() }
                }
            }
            .confirmationDialog("Stop importing from \(source.name)?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Stop importing") {
                    Task {
                        do { try await shelf.sources.disconnect(source); dismiss() }
                        catch { problem = Sources.explain(error) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .modifier(SourceFormDetents(shortForm: source.kind != .readwise))
        .tint(Color(palette.navigation))
    }
}

struct ImportedHighlightLink: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @Environment(Navigator.self) private var navigator
    var inline = false

    var body: some View {
        let count = shelf.sources.markCount
        if count > 0 {
            Button {
                navigator.setPath(navigator.activePath + [.notebooks], for: navigator.activeTabSlot)
            } label: {
                SourceLine(title: "Imported highlights", symbol: "quote.opening",
                           detail: count == 1 ? "1 highlight" : "\(count) highlights")
            }
            .buttonStyle(InklingRowPressStyle())
            .padding(.horizontal, inline ? 0 : 20)
            .background(Color(palette.ground))
            .accessibilityIdentifier("imported-highlights")
        }
    }
}

struct ImportedHighlights: View {
    var title = "Imported highlights"
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @State private var query = ""

    var body: some View {
        let groups = shelf.sources.catalog.notebooks.values.filter { book in
            query.isEmpty || book.title.localizedStandardContains(query) || book.author?.localizedStandardContains(query) == true
                || book.marks.contains { $0.text.localizedStandardContains(query) || $0.note?.localizedStandardContains(query) == true }
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(groups) { book in
                    NavigationLink(value: PhoneRoute.notebook(book.id)) {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(book.title).font(.serif(19, weight: .semibold, relativeTo: .headline))
                                Text([book.author, book.marks.count == 1 ? "1 highlight" : "\(book.marks.count) highlights"]
                                    .compactMap { $0 }.joined(separator: " · "))
                                    .font(.inter(13, relativeTo: .footnote)).foregroundStyle(Color(palette.muted))
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color(palette.muted))
                        }
                        .multilineTextAlignment(.leading)
                        .contentShape(.rect)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(InklingRowPressStyle())
                    Divider().overlay(Color(palette.hairline))
                }
                if groups.isEmpty { EmptyState("No results", systemImage: "magnifyingglass") }
            }
            .padding(.horizontal, 20)
        }
        .background(Color(palette.ground))
        .foregroundStyle(Color(palette.ink))
        .navigationTitle(title)
        .phoneSearch(text: $query, prompt: "Books, highlights and notes")
    }
}

struct NotebookView: View {
    let id: String
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette

    var body: some View {
        if let book = shelf.sources.catalog.notebooks[id] {
            let item = shelf.savedCopy(of: book)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    Text(book.title).font(.serif(25, weight: .semibold, relativeTo: .title2))
                    if let name = book.author { Text(name).font(.inter(15, relativeTo: .body)).foregroundStyle(Color(palette.muted)) }
                    if let item {
                        Button("Read in Inkling", systemImage: "book") { navigator.open(item) }
                            .frame(minHeight: 44).tint(Color(palette.navigation))
                    } else if let url = book.url, SourceAddress.allowed(url) {
                        Link(destination: url) { Label("Open source", systemImage: "arrow.up.right") }
                            .frame(minHeight: 44).tint(Color(palette.navigation))
                    }
                    ImportedPassages(marks: book.marks, item: item) { passage in
                        if let item { navigator.open(item, at: passage) }
                    }
                }
                .padding(22)
            }
            .foregroundStyle(Color(palette.ink))
            .background(Color(palette.ground))
            .navigationTitle("Highlights")
        }
    }

}

extension Shelf {
    func importedNotebooks(for item: Item) -> [SourceNotebook] {
        sources.catalog.notebooks.values.filter { book in
            if let row = sources.catalog.references[book.id] { return row.itemID == item.id }
            guard book.title == item.title else { return false }
            return savedCopy(of: book)?.id == item.id
        }.sorted { $0.id < $1.id }
    }

    func savedCopy(of book: SourceNotebook) -> Item? {
        if let row = sources.catalog.references[book.id] { return item(row.itemID) }
        if let link = book.url, let cleaned = SourceAddress.cleaned(link.absoluteString),
           let item = item(articleIdentifier(url: cleaned.absoluteString)) { return item }
        guard book.author != nil else { return nil }
        let candidates = items.filter { $0.title == book.title && $0.author == book.author }
        return candidates.count == 1 ? candidates[0] : nil
    }
}

struct ImportedPassages: View {
    @Environment(Shelf.self) private var shelf
    let marks: [SourceMark]
    let item: Item?
    let open: (Passage) -> Void
    @State private var copy: Book?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(marks, id: \.id) { mark in
                ImportedPassage(mark: mark, copy: copy, open: open)
            }
        }
        .task(id: item?.id) {
            guard let item else { copy = nil; return }
            let library = shelf.library
            copy = try? await Shelf.offMain { try library.book(id: item.id) }
        }
    }
}

private struct ImportedPassage: View {
    @Environment(\.palette) private var palette
    let mark: SourceMark
    let copy: Book?
    let open: (Passage) -> Void
    @State private var passage: Passage?

    var body: some View {
        Divider().overlay(Color(palette.hairline))
        VStack(alignment: .leading, spacing: 9) {
            if let passage {
                Button { open(passage) } label: {
                    HStack(spacing: 12) {
                        quote
                        Image(systemName: "arrow.up.right").font(.footnote.weight(.medium))
                            .foregroundStyle(Color(palette.navigation))
                    }
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(InklingRowPressStyle())
                .accessibilityIdentifier("imported-passage")
                .accessibilityHint("Go to this passage in the saved copy")
                .contextMenu { Button("Copy", systemImage: "doc.on.doc") { Pasteboard.copy(mark.text) } }
            } else {
                quote.textSelection(.enabled)
            }
            if let note = mark.note {
                Label(note, systemImage: "note.text")
                    .font(.inter(15, relativeTo: .body))
                    .foregroundStyle(Color(palette.muted))
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 12)
        .task(id: copy?.id) {
            guard let copy else { return }
            passage = try? await Shelf.offMain { mark.passage(in: copy) }
        }
    }

    private var quote: some View {
        Text(mark.text)
            .font(.serif(18, relativeTo: .body))
            .lineSpacing(4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
