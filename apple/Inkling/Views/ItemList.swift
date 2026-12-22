import InklingCore
import SwiftUI

/// A section's items in one list, in titled groups when there are several, under an optional
/// header. Archive, or bringing an item back from the Archive, is a swipe on iPhone and on the
/// context menu and the Item menu on both.
struct ItemList<Empty: View, Header: View>: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    #if os(macOS)
    @Environment(\.appearsActive) private var active
    #endif
    let groups: [(title: String, items: [Item])]
    let empty: Empty
    let header: Header

    init(groups: [(title: String, items: [Item])], @ViewBuilder empty: () -> Empty, @ViewBuilder header: () -> Header = { EmptyView() }) {
        self.groups = groups
        self.empty = empty()
        self.header = header()
    }

    var body: some View {
        @Bindable var navigator = navigator
        Group {
            if groups.allSatisfy(\.items.isEmpty) {
                VStack(spacing: 0) {
                    #if os(iOS)
                    if Header.self != EmptyView.self {
                        header
                            .padding(.top, Space.tight)
                            .padding(.bottom, Space.near)
                            .padding(.horizontal, Space.page)
                    }
                    #endif
                    empty
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(Color(palette.ground))
            } else {
                #if os(macOS)
                List(selection: $navigator.selection) { rows }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                #else
                List { rows }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                #endif
            }
        }
        .background(Color(palette.ground))
        #if os(macOS)
        .safeAreaInset(edge: .top, spacing: 0) {
            if Header.self != EmptyView.self {
                VStack(spacing: 0) {
                    header
                        .padding(.horizontal, 14)
                        .padding(.top, 8)
                        .padding(.bottom, 10)
                    Divider().overlay(Color(palette.hairline))
                }
                .background(Color(palette.ground))
            }
        }
        #endif
        #if os(iOS)
        .contentMargins(.bottom, Space.end, for: .scrollContent)
        .refreshable {
            if shelf.account.signedIn {
                await shelf.account.syncNowAsync()
            }
            await shelf.sources.refresh()
        }
        #endif
    }

    @ViewBuilder private var rows: some View {
        #if os(iOS)
        if Header.self != EmptyView.self {
            header
                .listRowBackground(Color(palette.ground))
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: Space.tight, leading: Space.page, bottom: Space.near, trailing: Space.page))
        }
        #endif
        ForEach(groups.filter { !$0.items.isEmpty }, id: \.title) { group in
            if group.title.isEmpty {
                let firstID = group.items.first?.id
                ForEach(group.items, id: \.id) { item in
                    row(item, hideTopSeparator: item.id == firstID)
                }
            } else {
                SwiftUI.Section {
                    ForEach(group.items, id: \.id) { row($0) }
                } header: {
                    Text(group.title)
                        .font(.inter(.small, weight: .semibold, mac: 13))
                        .foregroundStyle(Color(palette.muted))
                }
            }
        }
    }

    private func row(_ item: Item, hideTopSeparator: Bool = false) -> some View {
        #if os(macOS)
        ItemRow(item: item)
            .tag(item.id)
            .contextMenu { actions(item) }
            .listRowSeparatorTint(Color(palette.hairline))
            .listRowBackground(selection(item))
            .background(QuietSelection())
        #else
        Button {
            navigator.open(item)
        } label: {
            ItemRow(item: item)
        }
        .buttonStyle(InklingRowPressStyle())
        .listRowBackground(Color(palette.ground))
        .listRowSeparatorTint(Color(palette.hairline))
        .listRowSeparator(hideTopSeparator ? .hidden : .automatic, edges: .top)
        .listRowInsets(EdgeInsets(top: 0, leading: Space.page, bottom: 0, trailing: Space.page))
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if item.archived == 0 && shelf.isLibraryItem(item) {
                Button(
                    item.isFinished ? "Mark as Unread" : "Mark as Finished",
                    systemImage: item.isFinished ? "book.closed" : "checkmark.circle"
                ) {
                    shelf.setFinished(item, !item.isFinished)
                }
                .tint(Color(palette.isDark ? palette.segment : palette.ink))
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if item.archived == 0 {
                Button("Archive", systemImage: "archivebox") { shelf.setArchived(item, true) }
                    .tint(Color(palette.isDark ? palette.segment : palette.ink))
            } else {
                Button("Bring Back", systemImage: "arrow.uturn.backward") { shelf.setArchived(item, false) }
                    .tint(Color(palette.isDark ? palette.segment : palette.ink))
            }
        }
        .contextMenu { actions(item) }
        .accessibilityIdentifier("item-\(item.title)")
        #endif
    }

    #if os(macOS)
    /// The chosen row in Inkling's own colours, so the reader stays the loudest thing on screen:
    /// a faint wash of Ink while the window is active, Segment while it isn't.
    @ViewBuilder private func selection(_ item: Item) -> some View {
        if navigator.selection == item.id {
            RoundedRectangle(cornerRadius: 8)
                .fill(active ? Color(palette.ink).opacity(0.08) : Color(palette.segment))
                .padding(.horizontal, 8)
        } else {
            Color.clear
        }
    }
    #endif

    @ViewBuilder private func actions(_ item: Item) -> some View {
        #if os(iOS)
        if item.kind == .article && !item.newsletter {
            Button("Restore images and notes", systemImage: "arrow.clockwise") {
                Task {
                    do { try await shelf.restoreArticle(item) }
                    catch { shelf.failure = Shelf.words(error) }
                }
            }
        }
        if shelf.isLibraryItem(item) {
            Button(
                item.isFinished ? "Mark as Unread" : "Mark as Finished",
                systemImage: item.isFinished ? "book.closed" : "checkmark.circle"
            ) {
                shelf.setFinished(item, !item.isFinished)
            }
            Divider()
        }
        #endif
        if item.archived == 0 {
            Button("Archive", systemImage: "archivebox") { shelf.setArchived(item, true) }
        } else {
            Button("Bring Back", systemImage: "arrow.uturn.backward") { shelf.setArchived(item, false) }
        }
    }
}

#if os(iOS)
struct ArchiveUndo: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.palette) private var palette

    var body: some View {
        let id = shelf.lastArchiveID
        Group {
            if let item = shelf.item(id), item.archived > 0, !shelf.asker.composing, !navigator.reading,
               !navigator.editingText, navigator.section != .writing {
                HStack(spacing: Space.row) {
                    Text("Archived “\(item.title)”")
                        .font(.inter(.body))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Button {
                        shelf.setArchived(item, false)
                    } label: {
                        Text("Undo")
                            .font(.inter(.body, weight: .semibold))
                            .frame(minWidth: 54, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(InklingPressStyle())
                    .accessibilityIdentifier("undo-archive")
                }
                .padding(.leading, Space.inset)
                .padding(.trailing, Space.near)
                .padding(.vertical, Space.tight)
                .foregroundStyle(Color(palette.surface))
                .background(Color(palette.ink), in: .rect(cornerRadius: Corner.card))
                .padding(.horizontal, Space.inset)
                .padding(.bottom, navigator.searching ? Space.near : PhoneTabDock.reservedHeight + Space.near)
                .transition(.opacity)
            }
        }
        .task(id: id) {
            guard let id else { return }
            do { try await Task.sleep(for: .seconds(voiceOver ? 20 : 6)) } catch { return }
            if shelf.lastArchiveID == id { shelf.lastArchiveID = nil }
        }
    }
}
#endif

#if os(macOS)
/// Turns off the system's accent-coloured selection on the table under a List, which keeps
/// the List's selection and its arrow keys; the row draws its own.
private struct QuietSelection: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            var view = superview
            while let next = view, !(next is NSTableView) { view = next.superview }
            (view as? NSTableView)?.selectionHighlightStyle = .none
        }
    }
}
#endif
