import InklingCore
import Observation
import SwiftUI

#if os(iOS)
/// What Profile pushes: the same destinations a shortcut pins to the tab bar.
typealias HubRoute = PinnedShortcut
#endif

/// Where the reader or writer is in the app: the section, the item or document chosen in it,
/// and what is presented.
@Observable
final class Navigator {
    var section: Section = .inbox
    var filter: InboxFilter = .all
    /// The item open in the reader on the Mac, which the list highlights.
    var selection: String?
    /// The document open in Writing on the Mac, which the documents list highlights.
    var document: String?
    #if os(iOS)
    /// What is open in each tab's stack on iPhone, so a citation or tab re-tap can navigate cleanly.
    var inboxPath: [String] = []
    var libraryPath: [String] = []
    var writingPath: [DocumentRoute] = []
    /// Profile's stack: `HubRoute`s, and the `String` id of a reader opened from one of them.
    var profilePath = NavigationPath()
    /// Shortcuts pinned by the user onto the bottom tab bar (persisted in UserDefaults).
    var pinnedShortcuts: [PinnedShortcut] = Navigator.loadPinnedShortcuts()
    /// Active pinned shortcut when the user tapped one directly from the tab bar.
    var activeShortcut: PinnedShortcut?
    /// What is open in each pinned shortcut's stack, kept per shortcut so each tab returns as it was left.
    var shortcutPaths: [PinnedShortcut: [String]] = [:]
    /// Per-tab paper scheme, palette and immersive state so switching away from a reading tab
    /// and back restores the exact scheme, harmonized dock palette and bars on frame 0 with zero flitter.
    var schemesBySlot: [TabSlot: ColorScheme] = [:]
    var palettesBySlot: [TabSlot: Palette] = [:]
    /// Absence means no reader. The dock can tell a visible reader from a list
    /// even on Auto paper, where neither has a palette override.
    private struct ReaderBars: Equatable {
        let itemID: String
        let hidden: Bool
    }
    private var barsBySlot: [TabSlot: ReaderBars] = [:]
    var reading: Bool { barsBySlot[activeTabSlot] != nil }
    /// Kept per tab because a review can finish while its tab is in the background.
    var reviewingBySlot: [TabSlot: Bool] = [:]
    /// The system's Light or Dark, which the window's scheme hides while a reader's paper overrides it.
    var systemScheme: ColorScheme = .light
    var editingText = false
    #else
    /// The open reader's or writer's paper, so the Ask dock matches it.
    var macDetailPalette: Palette?
    /// The Ask bar folds to a short pill while the page scrolls on and expands on a scroll back.
    var askFolded = false
    #endif
    /// A passage to show once its item's reader opens: a citation the Ask bar was tapped on.
    var passage: (id: String, passage: Passage)?
    /// The reader has put its bars away, so the Ask bar goes too.
    var immersed: Bool {
        #if os(iOS)
        barsBySlot[activeTabSlot]?.hidden == true
        #else
        false
        #endif
    }
    var savingLink = false
    var addingBook = false
    /// Light or Dark as the open reader's or writer's paper is, so the bars and the status bar match it on iPhone.
    var readerScheme: ColorScheme? {
        #if os(iOS)
        schemesBySlot[activeTabSlot]
        #else
        nil
        #endif
    }

    #if os(iOS)
    private static let pinnedDefaultsKey = "inkling.pinnedTabs"
    static let maxPinnedShortcuts = 2

    /// The slots currently shown on the iPhone bottom tab bar: Inbox, Library, Writing, any
    /// user-pinned shortcuts, and Profile on the far right.
    var tabSlots: [TabSlot] {
        [.section(.inbox), .section(.library), .section(.writing)]
            + pinnedShortcuts.map { .shortcut($0) }
            + [.section(.profile)]
    }

    var activeTabSlot: TabSlot {
        if let activeShortcut { return .shortcut(activeShortcut) }
        return .section(section)
    }

    func isActiveSlot(_ slot: TabSlot) -> Bool { activeTabSlot == slot }

    func path(for shortcut: PinnedShortcut) -> [String] {
        shortcutPaths[shortcut] ?? []
    }

    func setPath(_ path: [String], for shortcut: PinnedShortcut) {
        if shortcutPaths[shortcut] ?? [] != path { shortcutPaths[shortcut] = path }
    }

    /// Whether `itemId`'s reader is still pushed on `slot`'s stack, so a reader leaving the
    /// screen keeps its tab's paper only while a pop or tab switch hasn't taken it away.
    func isReading(_ itemId: String, in slot: TabSlot) -> Bool {
        switch slot {
        case .section(.inbox): inboxPath.contains(itemId)
        case .section(.library): libraryPath.contains(itemId)
        case .section(.profile): profileDepth(of: itemId) != nil
        case .shortcut(let shortcut): path(for: shortcut).contains(itemId)
        default: false
        }
    }

    /// Only the frontmost reader can change this tab's tools or Ask context.
    func isTopReader(_ itemID: String, in slot: TabSlot) -> Bool {
        switch slot {
        case .section(.inbox): inboxPath.last == itemID
        case .section(.library): libraryPath.last == itemID
        case .section(.profile): profileDepth(of: itemID) == profilePath.count
        case .shortcut(let shortcut): path(for: shortcut).last == itemID
        case .section(.writing): false
        }
    }

    /// How many entries of Profile's stack end at `itemId`'s reader, nil when it isn't pushed.
    /// A `NavigationPath` can't be read back, so each prefix is compared against itself with
    /// its last entry swapped for `itemId`.
    private func profileDepth(of itemId: String) -> Int? {
        var rest = profilePath
        while !rest.isEmpty {
            var probe = rest
            probe.removeLast()
            probe.append(itemId)
            if probe == rest { return rest.count }
            rest.removeLast()
        }
        return nil
    }

    func isAtRoot(slot: TabSlot) -> Bool {
        switch slot {
        case .section(.inbox): inboxPath.isEmpty
        case .section(.library): libraryPath.isEmpty
        case .section(.writing): writingPath.isEmpty
        case .section(.profile): profilePath.isEmpty
        case .shortcut(let shortcut): path(for: shortcut).isEmpty
        }
    }

    func popToRoot(slot: TabSlot) {
        switch slot {
        case .section(.inbox): if !inboxPath.isEmpty { inboxPath = [] }
        case .section(.library): if !libraryPath.isEmpty { libraryPath = [] }
        case .section(.writing): if !writingPath.isEmpty { writingPath = [] }
        case .section(.profile): if !profilePath.isEmpty { profilePath = NavigationPath() }
        case .shortcut(let shortcut): setPath([], for: shortcut)
        }
    }

    // MARK: Pins

    func isPinned(_ shortcut: PinnedShortcut) -> Bool {
        pinnedShortcuts.contains(shortcut)
    }

    var canPinMore: Bool { pinnedShortcuts.count < Self.maxPinnedShortcuts }

    /// Adds `shortcut` at the end of the pinned slots; does nothing when it is pinned already or
    /// the bar is full, so the caller decides what to replace.
    func pin(_ shortcut: PinnedShortcut) {
        guard !isPinned(shortcut), canPinMore else { return }
        pinnedShortcuts.append(shortcut)
        Self.savePinnedShortcuts(pinnedShortcuts)
    }

    func unpin(_ shortcut: PinnedShortcut) {
        guard let index = pinnedShortcuts.firstIndex(of: shortcut) else { return }
        pinnedShortcuts.remove(at: index)
        forget(shortcut)
        Self.savePinnedShortcuts(pinnedShortcuts)
    }

    /// Puts `replacement` in `existing`'s slot, keeping the order of the others.
    func replacePin(_ existing: PinnedShortcut, with replacement: PinnedShortcut) {
        guard existing != replacement, isPinned(existing) else { return }
        if isPinned(replacement) {
            pinnedShortcuts.removeAll { $0 == replacement }
            forget(replacement)
        }
        if let index = pinnedShortcuts.firstIndex(of: existing) { pinnedShortcuts[index] = replacement }
        forget(existing)
        Self.savePinnedShortcuts(pinnedShortcuts)
    }

    /// Drops an unpinned shortcut's tab state so a later pin starts fresh.
    private func forget(_ shortcut: PinnedShortcut) {
        if activeShortcut == shortcut { activeShortcut = nil }
        let slot = TabSlot.shortcut(shortcut)
        shortcutPaths[shortcut] = nil
        schemesBySlot[slot] = nil
        palettesBySlot[slot] = nil
        barsBySlot[slot] = nil
    }

    private static func loadPinnedShortcuts() -> [PinnedShortcut] {
        let raw = UserDefaults.standard.stringArray(forKey: pinnedDefaultsKey) ?? []
        return Array(raw.compactMap(PinnedShortcut.init(rawValue:)).prefix(maxPinnedShortcuts))
    }

    private static func savePinnedShortcuts(_ shortcuts: [PinnedShortcut]) {
        UserDefaults.standard.set(shortcuts.map(\.rawValue), forKey: pinnedDefaultsKey)
    }

    // MARK: Per-tab paper

    /// The active tab's paper palette when a reader or writer is open, so the dock
    /// harmonizes with Sepia, Sage, Dusk and Night paper.
    var activePalette: Palette? {
        palettesBySlot[activeTabSlot]
    }

    func setReaderScheme(_ scheme: ColorScheme?, for slot: TabSlot) {
        if schemesBySlot[slot] != scheme { schemesBySlot[slot] = scheme }
    }

    func setReaderScheme(_ scheme: ColorScheme?, for section: Section) {
        setReaderScheme(scheme, for: .section(section))
    }

    func setPaperPalette(_ palette: Palette?, for slot: TabSlot) {
        if palettesBySlot[slot] != palette { palettesBySlot[slot] = palette }
    }

    func setPaperPalette(_ palette: Palette?, for section: Section) {
        setPaperPalette(palette, for: .section(section))
    }

    func showReader(_ itemID: String, in slot: TabSlot, hidden: Bool, scheme: ColorScheme?, palette: Palette?) {
        guard isTopReader(itemID, in: slot) else { return }
        let bars = ReaderBars(itemID: itemID, hidden: hidden)
        if barsBySlot[slot] != bars { barsBySlot[slot] = bars }
        setReaderScheme(scheme, for: slot)
        setPaperPalette(palette, for: slot)
    }

    /// SwiftUI can send a departing page's onDisappear after the next
    /// book has taken over the same tab. Only the owner can clear it.
    func dismissReader(_ itemID: String, in slot: TabSlot) {
        guard barsBySlot[slot]?.itemID == itemID, !isReading(itemID, in: slot) else { return }
        barsBySlot[slot] = nil
        setReaderScheme(nil, for: slot)
        setPaperPalette(nil, for: slot)
    }

    /// The active tab is in an inline review, so the dock steps aside.
    var reviewing: Bool { reviewingBySlot[activeTabSlot] == true }

    func setReviewing(_ on: Bool, for section: Section) {
        let slot = TabSlot.section(section)
        if (reviewingBySlot[slot] == true) != on { reviewingBySlot[slot] = on }
    }

    /// Opens document `id` as the Writing tab's only editor, even before that tab has mounted.
    func openDocument(_ id: String) {
        activeShortcut = nil
        section = .writing
        document = id
        let route = [DocumentRoute(id: id)]
        if writingPath != route { writingPath = route }
    }

    /// Profile and a pinned shortcut keep what they open on their own stack, popping back to it
    /// when it is open already, so one item never has two readers on a tab.
    private func openHere(_ id: String) -> Bool {
        if let activeShortcut {
            var path = path(for: activeShortcut)
            if let index = path.firstIndex(of: id) { path.removeSubrange((index + 1)...) } else { path.append(id) }
            setPath(path, for: activeShortcut)
            return true
        }
        guard section == .profile else { return false }
        if let depth = profileDepth(of: id) {
            if depth < profilePath.count { profilePath.removeLast(profilePath.count - depth) }
        } else {
            profilePath.append(id)
        }
        return true
    }
    #endif

    /// Opens `item` in its own section's reader, at `passage` when one is given. On iPhone,
    /// Profile and a pinned shortcut open it on their own stack instead.
    func open(_ item: Item, at passage: Passage? = nil) {
        self.passage = passage.map { (item.id, $0) }
        #if os(iOS)
        if openHere(item.id) { return }
        #endif
        let home: Section = item.kind == .article ? .inbox : .library
        section = home
        #if os(iOS)
        if home == .inbox {
            if inboxPath.last != item.id { inboxPath = [item.id] }
        } else if libraryPath.last != item.id {
            libraryPath = [item.id]
        }
        #else
        selection = item.id
        #endif
    }
}
