import InklingCore
import SwiftUI

/// One section's screen: the Inbox and the Library with search at the top, Writing's documents,
/// or Profile.
struct SectionView: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif
    let section: Section
    @State private var query = ""
    #if os(iOS)
    @State private var filtering = false
    #endif

    var body: some View {
        content
            .navigationTitle(section.title)
            #if os(iOS)
            .phoneListPage(root: .section(section))
            #endif
            .toolbar {
                if section == .inbox || section == .library {
                    ToolbarItem(placement: .primaryAction) { AddMenu(section: section) }
                        #if os(iOS)
                        .sharedBackgroundVisibility(.hidden)
                        #endif
                }
            }
            #if os(iOS)
            .onAppear { shelf.asker.place = .screen(section) }
            #endif
    }

    @ViewBuilder private var content: some View {
        switch section {
        case .writing:
            #if os(iOS)
            DocumentListView(query: query)
                .phoneSearch(text: $query, prompt: "Draft titles and excerpts")
            #else
            DocumentListView()
            #endif
        case .inbox:
            inbox
        case .library:
            library
        case .profile:
            #if os(iOS)
            ProfileView()
            #else
            ProfileSettingsView()
            #endif
        }
    }

    private var library: some View {
        #if os(macOS)
        ItemList(groups: [("", Self.found(shelf.books, query))], empty: {
            libraryEmpty()
        }, header: {
            SearchField(query: $query, prompt: "Titles and authors")
        })
        #else
        FilterPages(selection: \.bookFilter, name: "library-filter", title: \.title) {
        } page: { filter in
            ItemList(groups: [("", Self.found(shelf.library(filter), query))]) { libraryEmpty(filter) }
        }
        .phoneSearch(text: $query, prompt: "Titles and authors")
        #endif
    }

    private var noResults: some View {
        EmptyState(
            "No Results for “\(query)”",
            systemImage: "magnifyingglass",
            description: "Check the spelling or try a new search."
        )
    }

    #if os(iOS)
    @ViewBuilder private func libraryEmpty(_ filter: BookFilter) -> some View {
        if !query.isEmpty {
            noResults
        } else {
            switch filter {
            case .all:
                EmptyState(
                    "Your library is empty",
                    systemImage: "books.vertical",
                    description: "Add an EPUB or a PDF with text."
                ) {
                    Button("Add a Book") { navigator.addingBook = true }
                        .buttonStyle(InklingPrimaryButtonStyle())
                }
            case .reading:
                EmptyState(
                    "Nothing in progress",
                    systemImage: "book",
                    description: "Books you start reading appear here until you finish them."
                ) {
                    if !shelf.books.isEmpty {
                        Button("Show All") { navigator.bookFilter = .all }
                            .buttonStyle(InklingPrimaryButtonStyle())
                            .accessibilityIdentifier("library-show-all")
                    }
                }
            case .finished:
                EmptyState(
                    "No finished books",
                    systemImage: "checkmark.circle",
                    description: "Finish reading a book, or mark one as finished, and it stays here."
                ) {
                    if !shelf.books.isEmpty {
                        Button("Show All") { navigator.bookFilter = .all }
                            .buttonStyle(InklingPrimaryButtonStyle())
                            .accessibilityIdentifier("library-show-all")
                    }
                }
            case .archived:
                EmptyState(
                    "No archived books",
                    systemImage: "archivebox",
                    description: "Swipe a book to archive it. You can bring it back anytime."
                ) {
                    if !shelf.books.isEmpty {
                        Button("Show All") { navigator.bookFilter = .all }
                            .buttonStyle(InklingPrimaryButtonStyle())
                            .accessibilityIdentifier("library-show-all")
                    }
                }
            }
        }
    }
    #else
    @ViewBuilder private func libraryEmpty() -> some View {
        if !query.isEmpty {
            noResults
        } else {
            EmptyState(
                "Your library is empty",
                systemImage: "books.vertical",
                description: "Add an EPUB or a PDF with text."
            ) {
                Button("Add a Book") { navigator.addingBook = true }
                    .buttonStyle(InklingPrimaryButtonStyle())
            }
        }
    }
    #endif

    private var inbox: some View {
        #if os(macOS)
        @Bindable var navigator = navigator
        return ItemList(groups: [("", Self.found(shelf.inbox(navigator.filter), query))]) {
            inboxEmpty(navigator.filter)
        } header: {
            VStack(spacing: 10) {
                SearchField(query: $query, prompt: "Titles, authors and sites")
                InklingSegmentedControl(selection: $navigator.filter, options: InboxFilter.allCases, title: \.title, compact: true)
                    .accessibilityIdentifier("inbox-filter")
                if sendersWait(navigator.filter) { WaitingSendersLink() }
            }
        }
        #else
        // Searched once for every word's list.
        let items = Self.found(shelf.inbox.filter(navigator.narrowing.keeps), query)
        return FilterPages(selection: \.filter, name: "inbox-filter", title: \.title) {
            ChosenFilters()
        } page: { filter in
            ItemList(groups: [("", shelf.inbox(filter, of: items))]) {
                inboxEmpty(filter)
            } header: {
                if receiving { SharedLinkStatus() }
                if sendersWait(filter) { WaitingSendersLink() }
            }
        }
        .phoneSearch(text: $query, prompt: "Titles, authors and sites")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Filter", systemImage: "line.3.horizontal.decrease") { filtering = true }
                    .tint(Color(navigator.narrowing.isOn ? palette.navigation : palette.ink))
                    .accessibilityAddTraits(navigator.narrowing.isOn ? .isSelected : [])
                    .accessibilityIdentifier("filter")
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .sheet(isPresented: $filtering) { InboxFilters().environment(\.palette, palette) }
        #endif
    }

    #if os(iOS)
    /// A link shared to the app is on its way, or couldn't be had.
    private var receiving: Bool { shelf.sharedInbox.importing != nil || !shelf.sharedInbox.failures.isEmpty }
    #endif

    private func sendersWait(_ filter: InboxFilter) -> Bool {
        query.isEmpty && (filter == .all || filter == .newsletters) && !shelf.account.waitingSenders.isEmpty
    }

    @ViewBuilder private func inboxEmpty(_ filter: InboxFilter) -> some View {
        #if os(iOS)
        let receiving = receiving, narrowed = navigator.narrowing.isOn, unfinished = filter == .inProgress
        let description = "Choose Inkling in the share sheet or save a link here to read offline."
        #else
        let receiving = false, narrowed = false, unfinished = false
        let description = "Save a link and it waits here, newest first, until you’re done with it."
        #endif
        if !query.isEmpty {
            noResults
        } else if narrowed {
            EmptyState("Nothing matches", systemImage: "line.3.horizontal.decrease") {
                #if os(iOS)
                Button("Clear Filters") { navigator.narrowing = InboxNarrowing() }
                    .buttonStyle(InklingPrimaryButtonStyle())
                    .accessibilityIdentifier("clear-filters")
                #endif
            }
        } else if receiving, filter == .all {
            Color.clear
        } else if unfinished {
            EmptyState(
                "No unfinished articles",
                systemImage: "book",
                description: "Articles you start reading appear here until you finish them."
            ) {
                Button("Show All") { navigator.filter = .all }
                    .buttonStyle(InklingPrimaryButtonStyle())
            }
        } else if filter == .saved || (filter == .all && !shelf.account.signedIn) {
            EmptyState("Nothing to read yet", systemImage: "tray", description: description) {
                Button("Save a Link") { navigator.savingLink = true }
                    .buttonStyle(InklingPrimaryButtonStyle())
            }
        } else {
            EmptyState(
                shelf.account.signedIn ? "All caught up" : "Newsletters and feeds",
                systemImage: "tray",
                description: shelf.account.signedIn
                    ? "New posts from your feeds and newsletters arrive here on sync."
                    : "Sign in with Google in Profile to follow feeds and receive newsletters here."
            ) {
                if !shelf.account.signedIn {
                    Button("Open Profile") {
                        #if os(macOS)
                        openSettings()
                        #else
                        navigator.openProfile()
                        #endif
                    }
                    .buttonStyle(InklingPrimaryButtonStyle())
                    .accessibilityIdentifier("inbox-settings")
                }
            }
        }
    }

    /// The items whose title, author, site or summary hold `query`.
    static func found(_ items: [Item], _ query: String) -> [Item] {
        let words = query.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return items }
        return items.filter { item in
            [item.title, item.author, item.site, item.excerpt].compactMap(\.self).contains { $0.localizedStandardContains(words) }
        }
    }
}

#if os(macOS)
/// Search at the top of the Mac's list column, in Inkling's own field.
private struct SearchField: View {
    @Environment(\.palette) private var palette
    @Binding var query: String
    let prompt: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color(palette.muted))
            TextField(prompt, text: $query, prompt: palette.prompt(prompt))
                .labelsHidden()
                .textFieldStyle(.plain)
                .font(.inter(13, relativeTo: .body))
            if !query.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(palette.muted))
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 30, maxHeight: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(palette.segment)))
        .accessibilityIdentifier("search")
    }
}
#else
extension View {
    func phoneListPage(root: TabSlot?, depth: Int = 0) -> some View {
        modifier(PhoneListPage(root: root, depth: depth))
    }

    func phoneSearch(text: Binding<String>, prompt: String) -> some View {
        modifier(PhoneSearch(text: text, prompt: prompt))
    }
}

private struct PhoneListPage: ViewModifier {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(Navigator.self) private var navigator
    @Environment(\.phoneSlot) private var slot
    let root: TabSlot?
    let depth: Int

    func body(content: Content) -> some View {
        let covered = reduceMotion && navigator.lists(for: slot).count > depth
        let fade = covered ? nil : InklingMotion.reduced.delay(0.12)
        // UIKit fades the list and footer separately on a cross-fade. Keep rows
        // outside the footer's bounds even on the intermediate frames.
        VStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(TabArrival(root: depth == 0))
                .clipped()
            PhonePageFooter(folds: false)
                .opacity(covered ? 0 : 1)
                .animation(fade, value: covered)
        }
        .background(Color(palette.ground).ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: root == nil ? nil : .title)
        .toolbar {
            if let root {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: ProfileButton.gap) {
                        ProfileButton()
                        Text(root.title)
                            .font(.serif(.page))
                            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                            .foregroundStyle(Color(palette.ink))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("page-heading")
                            .modifier(TabArrival(root: true, moves: false))
                    }
                    .opacity(covered ? 0 : 1)
                    .animation(fade, value: covered)
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
    }
}

/// A tab's own part of its page comes in from the side of the tab before it. The portrait, search
/// and add aren't in it: every list has them in the same place, so they seem to stay.
private struct TabArrival: ViewModifier {
    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.phoneSlot) private var slot
    @Environment(\.layoutDirection) private var layoutDirection
    let root: Bool
    var moves = true
    /// False only until a tab's first visit draws, which then comes in like any other.
    @State private var drawn = false

    func body(content: Content) -> some View {
        let here = navigator.isActiveSlot(slot) && (drawn || !root)
        let slots = navigator.tabSlots
        // Kept up while the tab is hidden, so it waits on the side it will come from.
        let after = (slots.firstIndex(of: slot) ?? 0) > (slots.firstIndex(of: navigator.activeTabSlot) ?? 0)
        let side: CGFloat = after == (layoutDirection == .leftToRight) ? 16 : -16
        content
            .animation(!here ? nil : reduceMotion ? InklingMotion.reduced : InklingMotion.touch) { $0.opacity(here ? 1 : InklingMotion.arriving) }
            .animation(here ? InklingMotion.place : nil) { $0.modifier(Shift(x: here || reduceMotion || !moves ? 0 : side)) }
            .onAppear { drawn = true }
    }
}

/// Keep the query and its close button on the same page as the results.
/// The system's bottom search toolbar can disappear on an interactive pop.
private struct PhoneSearch: ViewModifier {
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @Environment(\.phoneSlot) private var slot
    @Binding var text: String
    let prompt: String
    @State private var presented = false
    @FocusState private var typing: Bool

    func body(content: Content) -> some View {
        // The field must survive a switch between the list and its empty state.
        ZStack { content }
            .safeAreaInset(edge: .top, spacing: 0) {
                if presented { searchBar }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Search", systemImage: "magnifyingglass") { presented = true }
                }
                .sharedBackgroundVisibility(.hidden)
            }
            .toolbarVisibility(presented ? .hidden : .visible, for: .navigationBar)
            .onChange(of: presented) {
                navigator.setSearch(open: presented, in: slot)
                typing = presented
            }
            .onAppear { navigator.setSearch(open: presented, in: slot) }
            .onDisappear {
                typing = false
                navigator.setSearch(open: false, in: slot)
            }
    }

    private var searchBar: some View {
        HStack(spacing: Space.near) {
            HStack(spacing: Space.near) {
                Image(systemName: "magnifyingglass")
                    .accessibilityHidden(true)
                TextField("Search", text: $text, prompt: palette.prompt(prompt))
                    .textFieldStyle(.plain)
                    .font(.inter(.reading))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($typing)
                    .accessibilityIdentifier("list-search")
                if !text.isEmpty {
                    Button {
                        text = ""
                        typing = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color(palette.muted))
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(InklingPressStyle())
                    .accessibilityLabel("Clear text")
                }
            }
            .padding(.leading, Space.row)
            .padding(.trailing, text.isEmpty ? Space.row : 0)
            .frame(minHeight: 44)
            .background(Color(palette.segment), in: .capsule)
            Button {
                text = ""
                presented = false
            } label: {
                Image(systemName: "xmark")
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .buttonStyle(InklingPressStyle())
            .glassEffect(.regular.interactive())
            .accessibilityLabel("Close search")
            .accessibilityIdentifier("close-search")
        }
        .foregroundStyle(Color(palette.ink))
        .padding(.horizontal, Space.inset)
        .padding(.vertical, Space.tight)
        .background(Color(palette.ground))
    }
}
#endif

/// Save Link in the Inbox, Add Book in the Library.
struct AddMenu: View {
    @Environment(Navigator.self) private var navigator
    let section: Section

    var body: some View {
        Button(section == .inbox ? "Save Link" : "Add Book", systemImage: "plus") {
            if section == .inbox { navigator.savingLink = true } else { navigator.addingBook = true }
        }
        .accessibilityIdentifier("add")
    }
}

/// What has been archived, newest first. Bringing one back puts it in the Inbox or the Library.
struct ArchiveView: View {
    @Environment(Shelf.self) private var shelf
    @Environment(\.palette) private var palette
    @State private var query = ""

    var body: some View {
        ItemList(groups: [("", SectionView.found(shelf.archive, query))]) {
            if !query.isEmpty {
                EmptyState(
                    "No Results for “\(query)”",
                    systemImage: "magnifyingglass",
                    description: "Check the spelling or try a new search."
                )
            } else {
                EmptyState(
                    "Nothing archived",
                    systemImage: "archivebox",
                    description: "Swipe a row, or choose Done at the end of an article, and it moves here."
                )
            }
        }
        .navigationTitle("Archive")
        #if os(iOS)
        .phoneSearch(text: $query, prompt: "Titles, authors and sites")
        #else
        .searchable(text: $query, prompt: palette.prompt("Titles, authors and sites"))
        #endif
    }
}

/// Every highlight, grouped by what it was made in; choosing one opens it there.
struct HighlightsView: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @State var query = ""
    private let prompt = "Passages, titles, authors and sites"

    typealias Highlights = (item: Item, passages: [Passage])

    static func found(_ groups: [Highlights], _ query: String) -> [Highlights] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return groups }
        return groups.compactMap { group in
            let item = group.item
            if [item.title, item.author, item.site].compactMap(\.self).contains(where: { $0.localizedStandardContains(words) }) {
                return group
            }
            let hits = group.passages.filter { $0.words.localizedStandardContains(words) }
            return hits.isEmpty ? nil : (item, hits)
        }
    }

    static func preview(_ words: String, _ query: String) -> String {
        guard !query.isEmpty, let match = words.localizedStandardRange(of: query) else { return words }
        let before = words[..<match.lowerBound].suffix(28)
        let start = before.lastIndex(where: \.isNewline).map { words.index(after: $0) } ?? before.startIndex
        return start == words.startIndex ? words : "…" + words[start...].prefix(650)
    }

    static func quote(_ passage: Passage, from item: Item) -> String {
        func literal(_ text: String) -> String {
            var result = ""
            for c in text {
                if "\\*[]_`<>#|~".contains(c) || (result.isEmpty && "-+=".contains(c)) { result.append("\\") }
                result.append(c.isNewline ? " " : c)
            }
            return result
        }
        let author = [item.author, item.site].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        let credit = (author.map { literal($0) + ", " } ?? "") + "*\(literal(item.title))*"
        let paragraphs = passage.words.split(whereSeparator: \.isNewline).map { "> " + literal(String($0)) }
        return (paragraphs + ["> — \(credit)"]).joined(separator: "\n>\n")
    }

    var body: some View {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let groups = Self.found(shelf.allHighlights(), words)
        Group {
            if groups.isEmpty && !words.isEmpty {
                EmptyState("No Results for “\(words)”", systemImage: "magnifyingglass")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if groups.isEmpty {
                EmptyState(
                    "No highlights yet",
                    systemImage: PinnedShortcut.highlights.symbol
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(groups, id: \.item.id) { group in
                        SwiftUI.Section {
                            ForEach(group.passages, id: \.self) { passage in
                                Button {
                                    navigator.open(group.item, at: passage)
                                } label: {
                                    Text(Self.preview(passage.words, words))
                                        .font(.serif(.reading, mac: 16))
                                        .foregroundStyle(Color(palette.ink))
                                        .lineSpacing(3)
                                        .lineLimit(5)
                                        .padding(.vertical, Space.near.mac(6))
                                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                #if os(iOS)
                                .buttonStyle(InklingRowPressStyle())
                                #else
                                .buttonStyle(.plain)
                                #endif
                                .accessibilityIdentifier("saved-passage")
                                .contextMenu {
                                    Button("Copy Quote", systemImage: "doc.on.doc") {
                                        Pasteboard.copy(Self.quote(passage, from: group.item))
                                    }
                                }
                                .accessibilityAction(named: "Copy Quote") {
                                    Pasteboard.copy(Self.quote(passage, from: group.item))
                                }
                                .listRowBackground(Color(palette.ground))
                                .listRowSeparatorTint(Color(palette.hairline))
                            }
                        } header: {
                            Text(group.item.title)
                                .font(.inter(.small, weight: .semibold, mac: 13))
                                .foregroundStyle(Color(palette.muted))
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                #if os(iOS)
                .contentMargins(.bottom, Space.end, for: .scrollContent)
                #endif
            }
        }
        .background(Color(palette.ground))
        .navigationTitle("Highlights")
        #if os(iOS)
        .phoneSearch(text: $query, prompt: prompt)
        #else
        .safeAreaInset(edge: .top) {
            SearchField(query: $query, prompt: prompt)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
        #endif
    }
}

/// Calm, centered empty state in Inkling's Inter typography on Ground.
struct EmptyState<Actions: View>: View {
    @Environment(\.palette) private var palette
    let title: String
    let systemImage: String
    let description: String?
    let actions: Actions

    init(
        _ title: String,
        systemImage: String,
        description: String? = nil,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
        self.actions = actions()
    }

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title)
                    .font(.inter(.title, weight: .semibold, mac: 18))
                    .foregroundStyle(Color(palette.ink))
            } icon: {
                Image(systemName: systemImage)
                    .symbol(.page, weight: .light, mac: 36)
                    .foregroundStyle(Color(palette.muted))
            }
        } description: {
            if let description {
                Text(description)
                    .font(.inter(.body, mac: 14))
                    .foregroundStyle(Color(palette.muted))
            }
        } actions: {
            actions
        }
    }
}

extension EmptyState where Actions == EmptyView {
    init(_ title: String, systemImage: String, description: String? = nil) {
        self.init(title, systemImage: systemImage, description: description) {
            EmptyView()
        }
    }
}
