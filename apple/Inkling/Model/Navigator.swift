import InklingCore
import Observation
import SwiftUI

#if os(iOS)
/// Profile and its destinations push onto the same stack as the originating list.
enum PhoneRoute: Hashable {
    case profile
    case destination(PinnedShortcut)
    case newsletters
    case sourceItems(String)
    case notebooks
    case notebook(String)
    case reader(String)
    case document(String)

    /// Something to read or write, which opens above the lists rather than among them.
    var isPage: Bool {
        switch self {
        case .reader, .document: true
        default: false
        }
    }
}
#endif

/// Where the reader or writer is in the app: the section, the item or document chosen in it,
/// and what is presented.
@Observable
final class Navigator {
    var section: Section = .inbox
    var filter: InboxFilter = .all
    #if os(iOS)
    var bookFilter: BookFilter = .all
    #endif
    /// The item open in the reader on the Mac, which the list highlights.
    var selection: String?
    /// The document open in Writing on the Mac, which the documents list highlights.
    var document: String?
    #if os(macOS)
    /// The tab Settings should open on, until it has.
    var settingsTab: SettingsTab?
    #endif
    #if os(iOS)
    var narrowing = InboxNarrowing()
    private var paths: [TabSlot: [PhoneRoute]] = [:]
    @ObservationIgnored let travel = PageTravel()
    @ObservationIgnored weak var sources: Sources?
    /// Shortcuts pinned by the user onto the bottom tab bar (persisted in UserDefaults).
    var pinnedShortcuts: [PinnedShortcut] = Navigator.loadPinnedShortcuts()
    /// Active pinned shortcut when the user tapped one directly from the tab bar.
    var activeShortcut: PinnedShortcut?
    /// Per-tab paper scheme, palette and immersive state so switching away from a reading tab
    /// and back restores the exact scheme, harmonized dock palette and bars on frame 0 with zero flitter.
    var schemesBySlot: [TabSlot: ColorScheme] = [:]
    var palettesBySlot: [TabSlot: Palette] = [:]
    /// The tabs whose page is out from under its list, so the bars around it take its paper.
    private var pagesOut: Set<TabSlot> = []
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
    /// The tabs whose list has its search open.
    private var searches: Set<TabSlot> = []
    /// The search on screen has the bottom bar's place. Under a page it stays open and gives it back.
    var searching: Bool { isSearchOpen(in: activeTabSlot) && activePath.last?.isPage != true }
    /// A committed open, independent of appear/disappear callbacks during a back swipe.
    private(set) var pageOpenCount = 0
    #else
    /// The open reader's or writer's paper, so the Ask dock matches it.
    var macDetailPalette: Palette?
    /// The Ask bar folds to a short pill while the page scrolls on and expands on a scroll back.
    var askFolded = false
    #endif
    /// A passage to show once its item's reader opens: a citation tapped in Ask.
    var passage: (id: String, passage: Passage)?
    /// The reader has put its bars away, so the tabs go too.
    var immersed: Bool {
        #if os(iOS)
        pagesOut.contains(activeTabSlot) && barsBySlot[activeTabSlot]?.hidden == true
        #else
        false
        #endif
    }
    var savingLink = false
    var addingBook = false
    /// Light or Dark as the open reader's or writer's paper is, so the bars and the status bar match it on iPhone.
    var readerScheme: ColorScheme? {
        #if os(iOS)
        pagesOut.contains(activeTabSlot) ? schemesBySlot[activeTabSlot] : nil
        #else
        nil
        #endif
    }

    #if os(iOS)
    private static let pinnedDefaultsKey = "inkling.tabShortcuts"
    static let maxPinnedShortcuts = 3

    var tabSlots: [TabSlot] {
        Section.sidebar.map(TabSlot.section) + pinnedShortcuts.map(TabSlot.shortcut)
    }

    var activeTabSlot: TabSlot {
        if let activeShortcut { return .shortcut(activeShortcut) }
        return .section(section)
    }

    func isActiveSlot(_ slot: TabSlot) -> Bool { activeTabSlot == slot }

    var activePath: [PhoneRoute] { path(for: activeTabSlot) }

    func path(for slot: TabSlot) -> [PhoneRoute] {
        paths[slot] ?? []
    }

    func setPath(_ newPath: [PhoneRoute], for slot: TabSlot) {
        guard path(for: slot) != newPath else { return }
        paths[slot] = newPath.isEmpty ? nil : newPath
        travel.go(toPage: newPath.last?.isPage == true, in: slot)
    }

    /// The part of the path under any page.
    func lists(for slot: TabSlot) -> [PhoneRoute] {
        path(for: slot).prefix { !$0.isPage }
    }

    /// Changes the lists and leaves any page open above them.
    func setLists(_ lists: [PhoneRoute], for slot: TabSlot) {
        setPath(lists + path(for: slot).drop { !$0.isPage }, for: slot)
    }

    func isReading(_ itemId: String, in slot: TabSlot) -> Bool {
        path(for: slot).contains(.reader(itemId))
    }

    func isTopReader(_ itemID: String, in slot: TabSlot) -> Bool {
        path(for: slot).last == .reader(itemID)
    }

    func isSearchOpen(in slot: TabSlot) -> Bool { searches.contains(slot) }

    func setSearch(open: Bool, in slot: TabSlot) {
        guard isSearchOpen(in: slot) != open else { return }
        if open { searches.insert(slot) } else { searches.remove(slot) }
    }

    func isAtRoot(slot: TabSlot) -> Bool { path(for: slot).isEmpty }

    func popToRoot(slot: TabSlot) { setPath([], for: slot) }

    /// Goes back from `itemID`, wherever it was opened from.
    func leaveReader(_ itemID: String, in slot: TabSlot) {
        guard isTopReader(itemID, in: slot) else { return }
        setPath(path(for: slot).dropLast(), for: slot)
    }

    func openProfile() {
        guard activePath.isEmpty else { return }
        setPath([.profile], for: activeTabSlot)
    }

    /// Who may send newsletters, from the Inbox's own stack.
    func openNewsletters() {
        guard activePath.isEmpty else { return }
        setPath([.newsletters], for: activeTabSlot)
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
        paths[slot] = nil
        schemesBySlot[slot] = nil
        palettesBySlot[slot] = nil
        barsBySlot[slot] = nil
        pagesOut.remove(slot)
        searches.remove(slot)
        travel.forget(slot)
    }

    private static func loadPinnedShortcuts() -> [PinnedShortcut] {
        let defaults = UserDefaults.standard
        // Give existing installations Appearance plus both previous pins. An explicit
        // unpin in the new layout must survive a restart, including an empty list.
        let saved = defaults.stringArray(forKey: pinnedDefaultsKey)
        let old = defaults.stringArray(forKey: "inkling.pinnedTabs") ?? []
        let raw = saved ?? ([PinnedShortcut.appearance.rawValue] + old)
        var pins: [PinnedShortcut] = []
        for pin in raw.compactMap(PinnedShortcut.init(rawValue:)) where !pins.contains(pin) {
            pins.append(pin)
            if pins.count == maxPinnedShortcuts { break }
        }
        return pins
    }

    private static func savePinnedShortcuts(_ shortcuts: [PinnedShortcut]) {
        UserDefaults.standard.set(shortcuts.map(\.rawValue), forKey: pinnedDefaultsKey)
    }

    // MARK: Per-tab paper

    /// The active tab's paper palette when a reader or writer is open, so the dock
    /// harmonizes with Sepia, Sage, Dusk and Night paper.
    var activePalette: Palette? {
        pagesOut.contains(activeTabSlot) ? palettesBySlot[activeTabSlot] : nil
    }

    func setPage(out: Bool, in slot: TabSlot) {
        guard pagesOut.contains(slot) != out else { return }
        withAnimation(InklingMotion.reduced) {
            if out { pagesOut.insert(slot) } else { pagesOut.remove(slot) }
        }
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
        let route = [PhoneRoute.document(id)]
        if activePath != route {
            pageOpenCount += 1
            setPath(route, for: .section(.writing))
        }
    }

    /// A citation in a reader reached from Profile or a shortcut stays with
    /// that stack. Reopening one of its readers goes back to the original.
    private func openHere(_ id: String) -> Bool {
        var path = activePath
        guard activeShortcut != nil || path.contains(.profile) else { return false }
        if let index = path.firstIndex(of: .reader(id)) {
            path.removeSubrange((index + 1)...)
        } else {
            path.append(.reader(id))
        }
        setPath(path, for: activeTabSlot)
        return true
    }
    #endif

    /// Opens `item` in its own section's reader, at `passage` when one is given. On iPhone,
    /// Profile and a pinned shortcut open it on their own stack instead.
    func open(_ item: Item, at passage: Passage? = nil) {
        self.passage = passage.map { (item.id, $0) }
        #if os(iOS)
        if !isTopReader(item.id, in: activeTabSlot) { pageOpenCount += 1 }
        if openHere(item.id) { return }
        #endif
        #if os(iOS)
        let home: Section = (sources?.routesToLibrary(item) ?? (item.kind != .article)) ? .library : .inbox
        #else
        let home: Section = item.kind == .article ? .inbox : .library
        #endif
        section = home
        #if os(iOS)
        setPath([.reader(item.id)], for: .section(home))
        #else
        selection = item.id
        #endif
    }
}
