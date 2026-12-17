import InklingCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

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

    var body: some View {
        content
            .navigationTitle(section.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .toolbar {
                if section == .inbox || section == .library {
                    ToolbarItem(placement: .primaryAction) { AddMenu(section: section) }
                }
            }
            #if os(iOS)
            .onAppear { shelf.asker.place = .screen(section) }
            #endif
    }

    @ViewBuilder private var content: some View {
        switch section {
        case .writing:
            DocumentListView()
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
            libraryEmpty
        }, header: {
            SearchField(query: $query, prompt: "Titles and authors")
        })
        #else
        ItemList(groups: [("", Self.found(shelf.books, query))]) {
            libraryEmpty
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: palette.prompt("Titles and authors"))
        .background(SearchPromptStyle(prompt: "Titles and authors", color: palette.muted))
        .navigationBarTitleDisplayMode(.large)
        #endif
    }

    @ViewBuilder private var libraryEmpty: some View {
        if query.isEmpty {
            EmptyState(
                "Your library is empty",
                systemImage: "books.vertical",
                description: "Add an EPUB or a PDF with text."
            ) {
                Button("Add a Book") { navigator.addingBook = true }
                    .buttonStyle(InklingPrimaryButtonStyle())
            }
        } else {
            EmptyState(
                "No Results for “\(query)”",
                systemImage: "magnifyingglass",
                description: "Check the spelling or try a new search."
            )
        }
    }

    private var inbox: some View {
        @Bindable var navigator = navigator
        let items = Self.found(shelf.inbox(navigator.filter), query)
        return ItemList(groups: [("", items)]) {
            if !query.isEmpty {
                EmptyState(
                    "No Results for “\(query)”",
                    systemImage: "magnifyingglass",
                    description: "Check the spelling or try a new search."
                )
            } else if navigator.filter == .saved || (navigator.filter == .all && !shelf.account.signedIn) {
                EmptyState(
                    "Nothing to read yet",
                    systemImage: "tray",
                    description: "Save a link and it waits here, newest first, until you’re done with it."
                ) {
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
                            navigator.section = .profile
                            #endif
                        }
                        .buttonStyle(InklingPrimaryButtonStyle())
                        .accessibilityIdentifier("inbox-settings")
                    }
                }
            }
        } header: {
            VStack(spacing: 10) {
                #if os(macOS)
                SearchField(query: $query, prompt: "Titles, authors and sites")
                #endif
                FilterPicker(filter: $navigator.filter)
            }
        }
        #if os(iOS)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: palette.prompt("Titles, authors and sites"))
        .background(SearchPromptStyle(prompt: "Titles, authors and sites", color: palette.muted))
        .navigationBarTitleDisplayMode(.large)
        #endif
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
/// Colors the enclosing navigation item's `UISearchTextField` placeholder in Inkling's `muted`
/// token, because SwiftUI's `.searchable(prompt:)` forwards only plain text to `UISearchBar` and
/// UIKit's default placeholder reads below 4.5:1 on the search pill.
private struct SearchPromptStyle: UIViewRepresentable {
    let prompt: String
    let color: UIColor

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.configure(prompt: prompt, color: color)
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {
        probe.configure(prompt: prompt, color: color)
    }

    final class Probe: UIView {
        private var prompt = ""
        private var color: UIColor = .label
        private var attempts = 0
        private var scheduled = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            accessibilityElementsHidden = true
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
                self.scheduleApply()
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func configure(prompt: String, color: UIColor) {
            self.prompt = prompt
            self.color = color
            attempts = 0
            _ = applyNow()
            scheduleApply()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            attempts = 0
            _ = applyNow()
            scheduleApply()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            _ = applyNow()
        }

        private func scheduleApply() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                let applied = self.applyNow()
                if !applied, self.window != nil, self.attempts < 8 {
                    self.attempts += 1
                    self.scheduleApply()
                }
            }
        }

        private func applyNow() -> Bool {
            guard let field = searchField() else { return false }
            let existing = field.attributedPlaceholder
            let currentColor = existing.flatMap {
                $0.length > 0 ? $0.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor : nil
            }
            if existing?.string != prompt || currentColor != color {
                var attributes: [NSAttributedString.Key: Any] = [:]
                if let existing, existing.length > 0 {
                    attributes = existing.attributes(at: 0, effectiveRange: nil)
                }
                attributes[.foregroundColor] = color
                field.attributedPlaceholder = NSAttributedString(string: prompt, attributes: attributes)
            }
            return true
        }

        private func searchField() -> UISearchTextField? {
            var responder: UIResponder? = self
            while let next = responder {
                if let controller = next as? UIViewController,
                   let field = controller.navigationItem.searchController?.searchBar.searchTextField {
                    return field
                }
                responder = next.next
            }
            return nil
        }
    }
}
#endif

/// All · Saved · Newsletters · Feeds.
struct FilterPicker: View {
    @Binding var filter: InboxFilter

    #if os(iOS)
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                ForEach(InboxFilter.allCases) { option in
                    if option != .all { Spacer(minLength: 8) }
                    let selected = filter == option
                    Button {
                        filter = option
                    } label: {
                        Text(option.title)
                            .font(.inter(14, weight: .semibold, relativeTo: .subheadline))
                            .foregroundStyle(Color(selected ? palette.ink : palette.muted))
                            .fixedSize()
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                            .overlay(alignment: .bottom) {
                                if selected {
                                    Capsule()
                                        .fill(Color(palette.ink))
                                        .frame(width: 34, height: 2.5)
                                        .matchedGeometryEffect(id: reduceMotion ? option : .all, in: selection)
                                        .transition(reduceMotion ? .opacity : .identity)
                                }
                            }
                    }
                    .buttonStyle(InklingPressStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .background(alignment: .bottom) { Color(palette.hairline).frame(height: 0.5) }
            .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy, value: filter)
            // A single labelled menu keeps the full names available at large type sizes.
            Menu {
                Picker("Filter", selection: $filter) {
                    ForEach(InboxFilter.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                Label(filter.title, systemImage: "line.3.horizontal.decrease")
                    .font(.inter(15, weight: .medium, relativeTo: .body))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inbox-filter")
        .sensoryFeedback(.selection, trigger: filter)
    }
    #else
    var body: some View {
        InklingSegmentedControl(
            selection: $filter,
            options: InboxFilter.allCases,
            title: \.title,
            compact: true
        )
        .accessibilityIdentifier("inbox-filter")
    }
    #endif
}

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
        .navigationBarTitleDisplayMode(.large)
        #endif
        .searchable(text: $query, prompt: palette.prompt("Titles, authors and sites"))
        #if os(iOS)
        .background(SearchPromptStyle(prompt: "Titles, authors and sites", color: palette.muted))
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
                                        .font(.serif(16, relativeTo: .body))
                                        .foregroundStyle(Color(palette.ink))
                                        .lineSpacing(3)
                                        .lineLimit(5)
                                        .padding(.vertical, 6)
                                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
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
                                .font(.inter(13, weight: .semibold, relativeTo: .subheadline))
                                .foregroundStyle(Color(palette.muted))
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                #if os(iOS)
                .contentMargins(.bottom, PhoneTabDock.reservedHeight + 12, for: .scrollContent)
                #endif
            }
        }
        .background(Color(palette.ground))
        .navigationTitle("Highlights")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: palette.prompt(prompt))
        .background(SearchPromptStyle(prompt: prompt, color: palette.muted))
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
private struct EmptyState<Actions: View>: View {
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
                    .font(.inter(18, weight: .semibold, relativeTo: .title3))
                    .foregroundStyle(Color(palette.ink))
            } icon: {
                Image(systemName: systemImage)
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(Color(palette.muted))
            }
        } description: {
            if let description {
                Text(description)
                    .font(.inter(14, relativeTo: .subheadline))
                    .foregroundStyle(Color(palette.muted))
            }
        } actions: {
            actions
        }
    }
}

private extension EmptyState where Actions == EmptyView {
    init(_ title: String, systemImage: String, description: String? = nil) {
        self.init(title, systemImage: systemImage, description: description) {
            EmptyView()
        }
    }
}
