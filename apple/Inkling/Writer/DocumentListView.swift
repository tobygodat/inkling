import InklingCore
import SwiftUI

/// The writer's documents: newest first, with title, a quiet excerpt line, relative date, New
/// document action, delete and undo.
struct DocumentListView: View {
    var query = ""
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @Environment(\.appearsActive) private var active
    #endif

    var body: some View {
        @Bindable var navigator = navigator
        let _ = shelf.excerptVersion
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = search.isEmpty ? shelf.docs : shelf.docs.filter { doc in
            (doc.title.isEmpty ? "Untitled" : doc.title).localizedStandardContains(search)
                || shelf.documentExcerpt(doc.id)?.localizedStandardContains(search) == true
        }
        ZStack(alignment: .bottom) {
            Group {
                if shelf.docs.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing written yet", systemImage: "pencil.line")
                    } description: {
                        Text("Start a new page. Your drafts save automatically as plain Markdown.")
                    } actions: {
                        Button("New Document") { createAndOpen() }
                            .buttonStyle(InklingPrimaryButtonStyle())
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(palette.ground))
                } else if matches.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    #if os(macOS)
                    List(selection: $navigator.document) {
                        ForEach(shelf.docs, id: \.id) { doc in
                            DocumentRow(doc: doc, excerpt: shelf.documentExcerpt(doc.id))
                                .tag(doc.id)
                                .contextMenu {
                                    Button("Delete", systemImage: "trash", role: .destructive) {
                                        delete(doc)
                                    }
                                }
                                .listRowSeparatorTint(Color(palette.hairline))
                                .listRowBackground(selectionBackground(doc))
                                .background(DocumentQuietSelection())
                        }
                    }
                    #else
                    let firstId = matches.first?.id
                    List {
                        ForEach(matches, id: \.id) { doc in
                            Button {
                                navigator.openDocument(doc.id)
                            } label: {
                                DocumentRow(doc: doc, excerpt: shelf.documentExcerpt(doc.id))
                            }
                            .buttonStyle(InklingRowPressStyle())
                            .listRowBackground(Color(palette.ground))
                            .listRowSeparator(doc.id == firstId ? .hidden : .automatic, edges: .top)
                            .listRowSeparatorTint(Color(palette.hairline))
                            .listRowInsets(EdgeInsets(top: 0, leading: Space.page, bottom: 0, trailing: Space.page))
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    delete(doc)
                                }
                            }
                            .accessibilityIdentifier("doc-\(doc.title.isEmpty ? "Untitled" : doc.title)")
                        }
                    }
                    #endif
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color(palette.ground))

            if shelf.canUndoDeleteDocument {
                undoBanner
                    .padding(.horizontal, Space.inset)
                    #if os(iOS)
                    .padding(.bottom, Space.inset)
                    #else
                    .padding(.bottom, 16)
                    #endif
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.place, value: shelf.canUndoDeleteDocument)
        #if os(iOS)
        .contentMargins(.bottom, Space.end, for: .scrollContent)
        .refreshable {
            if shelf.account.signedIn {
                await shelf.account.syncNowAsync()
            }
        }
        #endif
        .navigationTitle("Writing")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Document", systemImage: "square.and.pencil") { createAndOpen() }
                    .accessibilityIdentifier("new-document")
            }
        }
    }

    private var undoBanner: some View {
        HStack(spacing: Space.row) {
            Text("Document deleted")
                .font(.inter(.small, weight: .medium, mac: 13))
                .foregroundStyle(Color(palette.ink))
            Spacer(minLength: 0)
            Button("Undo") {
                if let restored = shelf.undoDeleteDocument() {
                    navigator.document = restored
                }
            }
            .font(.inter(.small, weight: .semibold, mac: 13))
            .foregroundStyle(Color(palette.link))
            .buttonStyle(.plain)
            .accessibilityIdentifier("undo-delete-doc")
        }
        .padding(.horizontal, Space.row.mac(14))
        .padding(.vertical, Space.near.mac(10))
        .background(
            RoundedRectangle(cornerRadius: Corner.card)
                .fill(Color(palette.surface))
                .overlay { RoundedRectangle(cornerRadius: Corner.card).strokeBorder(Color(palette.hairline), lineWidth: 1) }
                .shadow(color: .black.opacity(palette.isDark ? 0.35 : 0.08), radius: 10, y: 4)
        )
    }

    private func createAndOpen() {
        let id = shelf.createDocument()
        #if os(iOS)
        navigator.openDocument(id)
        #else
        navigator.document = id
        #endif
    }

    private func delete(_ doc: DocInfo) {
        let wasSelected = navigator.document == doc.id
        shelf.deleteDocument(doc)
        if wasSelected {
            navigator.document = shelf.docs.first?.id
        }
    }

    #if os(macOS)
    @ViewBuilder private func selectionBackground(_ doc: DocInfo) -> some View {
        if navigator.document == doc.id {
            RoundedRectangle(cornerRadius: 8)
                .fill(active ? Color(palette.ink).opacity(0.08) : Color(palette.segment))
                .padding(.horizontal, 8)
        } else {
            Color.clear
        }
    }
    #endif
}

/// One row in the documents list: title in Source Serif 4 semibold, optional quiet excerpt line,
/// and the day it last changed.
private struct DocumentRow: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    let doc: DocInfo
    let excerpt: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.tight.mac(5)) {
            HStack(alignment: .firstTextBaseline, spacing: Space.near.mac(10)) {
                #if os(iOS)
                TitleText(words: doc.title.isEmpty ? "Untitled" : doc.title, size: .title, ink: doc.title.isEmpty ? palette.muted : palette.ink, lines: 1, route: .document(doc.id))
                    .accessibilityRepresentation { Text(doc.title.isEmpty ? "Untitled" : doc.title) }
                    .alignmentGuide(.firstTextBaseline) { [ascent = TitleText.ascent(size: .title, typeSize: typeSize)] _ in ascent }
                #else
                Text(doc.title.isEmpty ? "Untitled" : doc.title)
                    .font(.serif(18, weight: .semibold, relativeTo: .headline))
                    .foregroundStyle(Color(doc.title.isEmpty ? palette.muted : palette.ink))
                    .lineLimit(1)
                #endif
                Spacer(minLength: 4)
                Text(Self.dayLabel(doc.changedMs))
                    .font(.inter(.small, mac: 12))
                    .foregroundStyle(Color(palette.muted))
                    .monospacedDigit()
            }
            if let excerpt {
                Text(excerpt)
                    .font(.inter(.small, mac: 13))
                    .foregroundStyle(Color(palette.muted))
                    .lineLimit(2)
                    .lineSpacing(2)
            }
        }
        .padding(.vertical, Space.row.mac(13))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private static let sameYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "d MMM"
        return formatter
    }()

    private static let otherYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "d MMM yyyy"
        return formatter
    }()

    static func dayLabel(_ millis: UInt64) -> String {
        let date = Date(timeIntervalSince1970: Double(millis) / 1000.0)
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        let sameYear = cal.component(.year, from: date) == cal.component(.year, from: Date())
        return (sameYear ? sameYearFormatter : otherYearFormatter).string(from: date)
    }
}

#if os(macOS)
private struct DocumentQuietSelection: NSViewRepresentable {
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
