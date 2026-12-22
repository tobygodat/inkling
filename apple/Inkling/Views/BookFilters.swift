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

/// One filter above a list. The chosen one is ink blue and semibold.
struct FilterLabel: View {
    @Environment(\.palette) private var palette
    let title: String
    let selected: Bool

    var body: some View {
        // Both weights are laid out, so choosing one never moves its neighbours.
        ZStack {
            Text(title)
                .font(.inter(.body, weight: .semibold))
                .foregroundStyle(Color(palette.navigation))
                .opacity(selected ? 1 : 0)
            Text(title)
                .font(.inter(.body, weight: .medium))
                .foregroundStyle(Color(palette.muted))
                .opacity(selected ? 0 : 1)
        }
        .animation(InklingMotion.touch, value: selected)
        .fixedSize()
        .frame(minHeight: 44)
        // A short word takes its touch from the space beside it, so the words stay evenly apart.
        .contentShape([.interaction, .accessibility], WideEnough())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}

nonisolated private struct WideEnough: Shape {
    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: min(0, (rect.width - 44) / 2), dy: 0))
    }
}

/// Library status filters on iPhone, matching Inbox's row and Dynamic Type fallback.
struct BookFilterPicker: View {
    @Binding var filter: BookFilter
    @Environment(\.palette) private var palette

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                ForEach(BookFilter.allCases) { option in
                    if option != .all { Spacer(minLength: 8) }
                    let selected = filter == option
                    Button {
                        filter = option
                    } label: {
                        FilterLabel(title: option.title, selected: selected)
                    }
                    .buttonStyle(InklingPressStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("library-filter-\(option.rawValue)")
                }
            }
            Menu {
                Picker("Filter", selection: $filter) {
                    ForEach(BookFilter.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                Label(filter.title, systemImage: "line.3.horizontal.decrease")
                    .foregroundStyle(Color(palette.navigation))
                    .font(.inter(.body, weight: .medium))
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
        withAnimation(reduceMotion ? nil : InklingMotion.place) {
            keepPlace(current.id, chapter: chapter, fraction: fraction)
            flushPlacesAsync()
        }
    }
}
