#if os(iOS)
import InklingCore
import SwiftUI
import UIKit

/// Custom native SwiftUI bottom dock for iPhone:
/// - One sleek Liquid Glass Ask pill floating above an open, icon-only tab row directly on the ground
///   (no double-stacked glass bubbles, no cluttered icon labels).
/// - Only the active tab sits inside a tactile Liquid Glass pill (`GlassEffectContainer` + `glassEffectID`).
/// - Profile on the trailing edge plus user-pinnable shortcuts from Profile (Highlights, Archive,
///   Appearance, AI Provider, Account & Feeds).
/// - Horizontal swipe-across-tab-bar scrubbing with selection haptics and long-press quick menus.
/// - Hides smoothly in the immersive reader, during inline review, or while the Ask composer or
///   keyboard is up.
struct PhoneTabDock: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var activePill
    @GestureState private var scrubSlot: TabSlot? = nil
    @State private var lastScrubEnd: ContinuousClock.Instant?
    @State private var barWidth: CGFloat = 0
    @State private var hapticCount = 0

    /// Total vertical height reserved by the floating dock above the home indicator.
    static let reservedHeight: CGFloat = 102
    /// A reader leaves the dock one row, the Ask bar beside the tabs, so more of the page shows.
    private static let rowHeight: CGFloat = 48
    private static let compactSlotWidth: CGFloat = 40

    private var oneRow: Bool { navigator.reading }

    private var effectivePalette: Palette {
        navigator.activePalette ?? palette
    }

    private var glassRim: Color {
        effectivePalette.isDark
            ? Color.white.opacity(0.11)
            : Color(effectivePalette.hairline).opacity(0.65)
    }

    private var shown: Bool {
        !navigator.immersed
            && !shelf.asker.composing
            && !navigator.reviewing
            && !navigator.editingText
    }

    private var highlightedSlot: TabSlot {
        scrubSlot ?? navigator.activeTabSlot
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(
                stops: [
                    .init(color: Color(effectivePalette.ground).opacity(0), location: 0.0),
                    .init(color: Color(effectivePalette.ground).opacity(0.4), location: 0.12),
                    .init(color: Color(effectivePalette.ground).opacity(0.85), location: 0.22),
                    .init(color: Color(effectivePalette.ground), location: 0.30),
                    .init(color: Color(effectivePalette.ground), location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            // Inside the frame, so the fade runs on to the screen's edge under the home indicator.
            .ignoresSafeArea(edges: .bottom)
            .frame(height: (oneRow ? Self.rowHeight : Self.reservedHeight) + 48)
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            (oneRow ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))) {
                askPill
                iconTabRow
                    .frame(width: oneRow ? CGFloat(navigator.tabSlots.count) * Self.compactSlotWidth : nil)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 2)
            .frame(maxWidth: 420)
            .offset(y: shown ? 0 : (reduceMotion ? 0 : Self.reservedHeight + 52))
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
        }
        .environment(\.palette, effectivePalette)
        .environment(\.colorScheme, effectivePalette.isDark ? .dark : .light)
        .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.bars, value: shown)
        .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy, value: navigator.readingSlots)
        .sensoryFeedback(.selection, trigger: hapticCount)
    }

    private var askPill: some View {
        AskBar(short: oneRow)
            .frame(minHeight: 46)
            .glassEffect(
                .regular.tint(Color(effectivePalette.surface).opacity(effectivePalette.isDark ? 0.36 : 0.44)).interactive(),
                in: Capsule()
            )
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(glassRim, lineWidth: 0.5)
            }
    }

    /// Clean, open, icon-only tab row sitting directly on the ground, with only the active icon
    /// framed inside a sliding pill (inspired by the redesigned ChatGPT mobile bottom bar).
    private var iconTabRow: some View {
        let slots = navigator.tabSlots
        // A still scroll view gives the tabs' context menus a UIKit home: UIKit adds the menu's
        // gravity-well anchor to that view, and in the root UIHostingController.view it breaks the
        // hierarchy (iOS 26.5 never lifts the menu). A custom `preview:` there leaves the menu dead.
        return ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(slots) { slot in
                        slotButton(for: slot)
                    }
                }
            }
            .containerRelativeFrame(.horizontal)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isTabBar)
            .accessibilityLabel("Tab Bar")
            .accessibilityIdentifier("tab-bar")
        }
        .scrollDisabled(true)
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy, value: highlightedSlot)
        .frame(height: 46)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .simultaneousGesture(
            DragGesture(minimumDistance: 14, coordinateSpace: .local)
                .updating($scrubSlot) { value, state, transaction in
                    transaction.animation = reduceMotion ? InklingMotion.reduced : InklingMotion.snappy
                    guard abs(value.translation.width) > abs(value.translation.height) * 1.15,
                          barWidth > 0, !slots.isEmpty else { return }
                    let fraction = min(max(value.location.x / barWidth, 0), 0.9999)
                    let index = Int(fraction * CGFloat(slots.count))
                    let candidate = slots[min(max(index, 0), slots.count - 1)]
                    if state != candidate {
                        state = candidate
                    }
                }
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) * 1.15,
                          barWidth > 0, !slots.isEmpty else { return }
                    let fraction = min(max(value.location.x / barWidth, 0), 0.9999)
                    let index = Int(fraction * CGFloat(slots.count))
                    let target = slots[min(max(index, 0), slots.count - 1)]
                    lastScrubEnd = ContinuousClock.continuous.now
                    commitScrub(target)
                }
        )
        .onChange(of: scrubSlot) { oldValue, newValue in
            if let newValue, newValue != (oldValue ?? navigator.activeTabSlot) {
                hapticCount += 1
            }
        }
    }

    private func slotButton(for slot: TabSlot) -> some View {
        let selected = highlightedSlot == slot
        let isActive = navigator.activeTabSlot == slot
        let activeWeight: Font.Weight = slot.activeSymbol == slot.symbol ? .bold : .semibold
        return Button {
            guard scrubSlot == nil else { return }
            commitTap(slot)
        } label: {
            let icon = ZStack(alignment: .topTrailing) {
                Image(systemName: selected ? slot.activeSymbol : slot.symbol)
                    .font(.system(size: slot == .section(.library) ? 18.5 : 19.5, weight: selected ? activeWeight : (slot == .section(.library) ? .medium : .regular)))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(Color(selected ? effectivePalette.ink : effectivePalette.muted))
                if slot == .section(.profile) && shelf.account.syncStopped {
                    Circle()
                        .fill(Color(effectivePalette.ink))
                        .frame(width: 6, height: 6)
                        .offset(x: 6, y: -3)
                }
            }
            Group {
                if selected {
                    icon
                        .frame(maxWidth: 62)
                        .frame(height: 38)
                        .glassEffect(
                            .regular.tint(Color(effectivePalette.segment).opacity(effectivePalette.isDark ? 0.52 : 0.9)),
                            in: Capsule()
                        )
                        // One shared ID morphs the pill across; Reduce Motion gives each tab its
                        // own so the new pill fades in where it stands instead.
                        .glassEffectID(reduceMotion ? slot.id : "active-tab", in: activePill)
                        .glassEffectTransition(reduceMotion ? .materialize : .matchedGeometry)
                } else {
                    icon
                        .frame(maxWidth: 62)
                        .frame(height: 38)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(InklingPressStyle(scale: scrubSlot == nil ? 0.94 : 1.0, pressedOpacity: scrubSlot == nil ? 0.86 : 1.0))
        .contentShape(.contextMenuPreview, Capsule())
        .contextMenu {
            quickMenu(for: slot)
        }
        .accessibilityLabel(slot.title)
        .accessibilityIdentifier(accessibilityId(for: slot))
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            Label(slot.title, systemImage: slot.activeSymbol)
        }
    }

    private func accessibilityId(for slot: TabSlot) -> String {
        switch slot {
        case .section(let section): "tab-\(section.rawValue)"
        case .shortcut(let shortcut): "tab-pin-\(shortcut.rawValue)"
        }
    }

    /// Long-press quick actions on every tab slot, including pinning/unpinning shortcuts.
    @ViewBuilder private func quickMenu(for slot: TabSlot) -> some View {
        switch slot {
        case .section(.inbox):
            Button("Save Link…", systemImage: "plus") {
                navigator.activeShortcut = nil
                navigator.section = .inbox
                navigator.savingLink = true
            }
            Divider()
            ForEach(InboxFilter.allCases) { filter in
                Button {
                    navigator.activeShortcut = nil
                    navigator.section = .inbox
                    navigator.popToRoot(slot: .section(.inbox))
                    navigator.filter = filter
                } label: {
                    if navigator.filter == filter {
                        Label(filter.title, systemImage: "checkmark")
                    } else {
                        Text(filter.title)
                    }
                }
            }
        case .section(.library):
            Button("Add Book…", systemImage: "plus") {
                navigator.activeShortcut = nil
                navigator.section = .library
                navigator.addingBook = true
            }
            if !shelf.books.isEmpty {
                Divider()
                ForEach(shelf.books.prefix(3), id: \.id) { book in
                    Button(book.title, systemImage: "book.closed") {
                        navigator.activeShortcut = nil
                        navigator.section = .library
                        navigator.open(book)
                    }
                }
            }
        case .section(.writing):
            Button("New Document", systemImage: "square.and.pencil") {
                let id = shelf.createDocument()
                navigator.openDocument(id)
            }
            if !shelf.docs.isEmpty {
                Divider()
                ForEach(shelf.docs.prefix(3), id: \.id) { doc in
                    Button(doc.title.isEmpty ? "Untitled" : doc.title, systemImage: "doc.text") {
                        navigator.openDocument(doc.id)
                    }
                }
            }
        case .section(.profile):
            if shelf.account.signedIn {
                Button("Sync Now", systemImage: "arrow.triangle.2.circlepath") {
                    shelf.account.syncNow()
                }
                Divider()
            }
            Menu("Pin to Tab Bar", systemImage: "pin") {
                ForEach(PinnedShortcut.allCases) { shortcut in
                    if navigator.isPinned(shortcut) {
                        Button {
                            withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy) {
                                navigator.unpin(shortcut)
                            }
                        } label: {
                            Label(shortcut.title, systemImage: "checkmark")
                        }
                    } else if navigator.canPinMore {
                        Button {
                            withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy) {
                                navigator.pin(shortcut)
                            }
                        } label: {
                            Label(shortcut.title, systemImage: shortcut.symbol)
                        }
                    } else {
                        Menu {
                            ForEach(navigator.pinnedShortcuts) { existing in
                                Button("Replace \(existing.title)", systemImage: "arrow.left.arrow.right") {
                                    withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy) {
                                        navigator.replacePin(existing, with: shortcut)
                                    }
                                }
                            }
                        } label: {
                            Label(shortcut.title, systemImage: shortcut.symbol)
                        }
                    }
                }
            }
        case .shortcut(let shortcut):
            Button("Remove from Tab Bar", systemImage: "pin.slash") {
                withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy) {
                    navigator.unpin(shortcut)
                }
            }
            let unpinned = PinnedShortcut.allCases.filter { !navigator.isPinned($0) }
            if !unpinned.isEmpty {
                Menu("Replace with…", systemImage: "arrow.left.arrow.right") {
                    ForEach(unpinned) { replacement in
                        Button {
                            withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.snappy) {
                                navigator.replacePin(shortcut, with: replacement)
                            }
                        } label: {
                            Label(replacement.title, systemImage: replacement.symbol)
                        }
                    }
                }
            }
        }
    }

    private func commitTap(_ slot: TabSlot) {
        if let lastScrubEnd, lastScrubEnd.duration(to: ContinuousClock.continuous.now) < .milliseconds(150) {
            return
        }
        if navigator.activeTabSlot == slot {
            guard !navigator.isAtRoot(slot: slot) else { return }
            navigator.popToRoot(slot: slot)
            hapticCount += 1
            return
        }
        hapticCount += 1
        switchTo(slot)
    }

    private func commitScrub(_ slot: TabSlot) {
        guard slot != navigator.activeTabSlot else { return }
        switchTo(slot)
    }

    private func switchTo(_ slot: TabSlot) {
        switch slot {
        case .section(let section):
            navigator.activeShortcut = nil
            navigator.section = section
        case .shortcut(let shortcut):
            navigator.activeShortcut = shortcut
        }
    }
}
#endif
