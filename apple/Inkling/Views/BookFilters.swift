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
