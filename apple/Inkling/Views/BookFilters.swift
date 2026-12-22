import InklingCore
import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

#if os(iOS)
/// What the Library shows on iPhone: everything active, books currently being read,
/// finished books, or archived Library items.
enum BookFilter: String, CaseIterable, Identifiable, Hashable {
    case all, reading, finished, archived

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All"
        case .reading: "Reading"
        case .finished: "Finished"
        case .archived: "Archived"
        }
    }
}

/// Library status filters on iPhone, matching Inbox's underline bar and Dynamic Type fallback.
struct BookFilterPicker: View {
    @Binding var filter: BookFilter
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                ForEach(BookFilter.allCases) { option in
                    if option != .all { Spacer(minLength: 8) }
                    let selected = filter == option
                    Button {
                        filter = option
                    } label: {
                        Text(option.title)
                            .font(.inter(14, weight: .semibold, relativeTo: .subheadline))
                            .foregroundStyle(Color(selected ? palette.navigation : palette.muted))
                            .fixedSize()
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                            .overlay(alignment: .bottom) {
                                if selected {
                                    Capsule()
                                        .fill(Color(palette.navigation))
                                        .frame(width: 34, height: 2.5)
                                        .matchedGeometryEffect(id: reduceMotion ? option : .all, in: selection)
                                        .transition(reduceMotion ? .opacity : .identity)
                                }
                            }
                    }
                    .buttonStyle(InklingPressStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("library-filter-\(option.rawValue)")
                }
            }
            .background(alignment: .bottom) { Color(palette.hairline).frame(height: 0.5) }
            .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy, value: filter)

            Menu {
                Picker("Filter", selection: $filter) {
                    ForEach(BookFilter.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                Label(filter.title, systemImage: "line.3.horizontal.decrease")
                    .foregroundStyle(Color(palette.navigation))
                    .font(.inter(15, weight: .medium, relativeTo: .body))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            }
            .accessibilityIdentifier("library-filter-menu")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library-filter")
        .selectionFeedback(trigger: filter)
    }
}
#endif

extension Shelf {
    #if os(iOS)
    /// Library items for the chosen filter. Active filters read `books` (books plus any
    /// source-routed articles); Archived reads `archivedLibrary`.
    func library(_ filter: BookFilter) -> [Item] {
        switch filter {
        case .all: books
        case .reading: books.filter(\.inProgress)
        case .finished: books.filter(\.isFinished)
        case .archived: archivedLibrary
        }
    }
    #endif

    /// Whether `item` belongs to the Library (EPUBs, PDFs, or source-routed articles).
    func isLibraryItem(_ item: Item) -> Bool {
        #if os(iOS)
        item.kind != .article || sources.routesToLibrary(item)
        #else
        item.kind != .article || books.contains(where: { $0.id == item.id })
        #endif
    }

    /// Marks an item finished or unread through its saved reading position, persisting
    /// across launches without archiving it or erasing highlights.
    func setFinished(_ item: Item, _ finished: Bool) {
        let current = self.item(item.id) ?? item
        let chapter = finished ? max(0, Int(current.chapters) - 1) : 0
        let fraction = finished ? 1.0 : 0.0
        #if os(iOS)
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        #else
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #endif
        withAnimation(reduceMotion ? nil : InklingMotion.snappy) {
            keepPlace(current.id, chapter: chapter, fraction: fraction)
            flushPlacesAsync()
        }
    }
}
