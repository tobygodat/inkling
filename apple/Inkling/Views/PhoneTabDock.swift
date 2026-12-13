#if os(iOS)
import InklingCore
import SwiftUI
import UIKit

/// Ask above a row of unlabeled tabs. Dragging reveals the destination above the
/// selection until the finger lifts. In a reader both controls share a single row.
struct PhoneTabDock: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @Namespace private var selection
    @GestureState private var scrubSlot: TabSlot? = nil
    @State private var lastScrubEnd: ContinuousClock.Instant?
    @State private var hapticCount = 0
    @State private var settledOneRow = false
    @State private var availableWidth: CGFloat = 0

    private static let tabHeight: CGFloat = 44
    private static let slotWidth: CGFloat = 78
    private static let spacing: CGFloat = 10
    private static let compactSpacing: CGFloat = 8
    private static let bottomPadding: CGFloat = 8
    static let reservedHeight = AskBar.height + spacing + tabHeight + bottomPadding

    /// With both shortcuts pinned, give up the margins before shrinking any touch target.
    private var compactMargin: CGFloat {
        let tabs = CGFloat(navigator.tabSlots.count) * Self.tabHeight
        return (availableWidth - tabs - Self.compactSpacing - AskBar.minimumWidth) / 2
    }

    private var oneRow: Bool { navigator.reading && compactMargin >= 4 }

    private var effectivePalette: Palette {
        navigator.activePalette ?? palette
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
        let hideAsk = scrubSlot != nil && !oneRow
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
            .frame(height: (oneRow ? AskBar.shortHeight + 2 : Self.reservedHeight) + 48)
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            (oneRow ? AnyLayout(HStackLayout(spacing: Self.compactSpacing)) : AnyLayout(VStackLayout(spacing: Self.spacing))) {
                askPill
                    .allowsHitTesting(!hideAsk)
                    .accessibilityHidden(hideAsk)
                iconTabRow
            }
            .padding(.horizontal, oneRow ? min(16, compactMargin) : 16)
            .padding(.bottom, oneRow ? 2 : Self.bottomPadding)
            .frame(maxWidth: 420)
            .opacity(settledOneRow == oneRow ? 1 : 0.45)
            .offset(y: shown ? 0 : (reduceMotion ? 0 : Self.reservedHeight + 52))
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
        }
        // A tab tap can also change layout. Suppress the selection spring for that update
        // so icons never travel through Ask, then fade the controls in at their new positions.
        .transaction(value: oneRow) { transaction in
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
        .onChange(of: oneRow) { _, compact in
            withAnimation(InklingMotion.reduced) { settledOneRow = compact }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
        .environment(\.palette, effectivePalette)
        .environment(\.colorScheme, effectivePalette.isDark ? .dark : .light)
        .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.bars, value: shown)
        .sensoryFeedback(.selection, trigger: hapticCount)
    }

    private var askPill: some View {
        AskBar(short: oneRow)
            .background(effectivePalette.isDark ? Color.black.opacity(0.32) : Color(effectivePalette.surface), in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Color(effectivePalette.ink).opacity(effectivePalette.isDark ? 0.38 : 0.24), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }

    private var iconTabRow: some View {
        let slots = navigator.tabSlots
        let count = CGFloat(slots.count)
        let tapAnimation = reduceMotion ? InklingMotion.reduced : InklingMotion.snappy
        // A still scroll view gives the tabs' context menus a UIKit home: UIKit adds the menu's
        // gravity-well anchor to that view, and in the root UIHostingController.view it breaks the
        // hierarchy (iOS 26.5 never lifts the menu). A custom `preview:` there leaves the menu dead.
        return GeometryReader { geometry in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(slots) { slot in
                        slotButton(for: slot)
                    }
                }
                .frame(width: geometry.size.width)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isTabBar)
                .accessibilityLabel("Tab Bar")
                .accessibilityIdentifier("tab-bar")
            }
            .scrollDisabled(true)
            .scrollClipDisabled()
            .scrollIndicators(.hidden)
            .simultaneousGesture(scrubGesture(slots: slots, width: geometry.size.width))
        }
        .frame(width: oneRow ? count * Self.tabHeight : nil, height: Self.tabHeight)
        .frame(maxWidth: oneRow ? nil : count * Self.slotWidth)
        // Track the finger immediately, including reversals. Only taps travel between slots.
        .animation(scrubSlot == nil ? tapAnimation : nil, value: highlightedSlot)
        .onChange(of: scrubSlot) { oldValue, newValue in
            if let newValue, newValue != (oldValue ?? navigator.activeTabSlot) {
                hapticCount += 1
            }
        }
    }

    private func scrubGesture(slots: [TabSlot], width: CGFloat) -> some Gesture {
        func target(_ value: DragGesture.Value) -> TabSlot? {
            guard abs(value.translation.width) > abs(value.translation.height) * 1.15,
                  width > 0, !slots.isEmpty else { return nil }
            let x = layoutDirection == .rightToLeft ? width - value.location.x : value.location.x
            let index = Int(x / width * CGFloat(slots.count))
            return slots[min(max(index, 0), slots.count - 1)]
        }

        return DragGesture(minimumDistance: 10)
            .updating($scrubSlot) { value, state, _ in
                state = target(value)
            }
            .onEnded { value in
                guard let slot = target(value) else { return }
                lastScrubEnd = ContinuousClock.continuous.now
                commitScrub(slot)
            }
    }

    private func scrubLabel(for slot: TabSlot) -> some View {
        Text(slot.title)
            .font(.inter(13, weight: .semibold, relativeTo: .footnote))
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .lineLimit(1)
            .foregroundStyle(Color(effectivePalette.ground))
            .padding(.horizontal, 12)
            .frame(minHeight: 30)
            .fixedSize()
            .background(Color(effectivePalette.ink), in: Capsule())
            // A separate opacity change on Ask can arrive a frame late. Paint its
            // row with the label, reaching both edges even from the outermost tab.
            .background(alignment: .bottom) {
                if !oneRow {
                    Color(effectivePalette.ground)
                        .frame(width: 2 * availableWidth, height: AskBar.height)
                }
            }
            .offset(y: -Self.tabHeight - Self.spacing)
            .transition(.identity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func slotButton(for slot: TabSlot) -> some View {
        let selected = highlightedSlot == slot
        let isActive = navigator.activeTabSlot == slot
        let activeWeight: Font.Weight = slot.activeSymbol == slot.symbol ? .semibold : .medium
        return Button {
            guard scrubSlot == nil else { return }
            commitTap(slot)
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: selected ? slot.activeSymbol : slot.symbol)
                    .font(.system(size: slot == .section(.library) ? 17 : 18, weight: selected ? activeWeight : .regular))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(Color(selected ? effectivePalette.ink : effectivePalette.muted))
                if slot == .section(.profile) && shelf.account.syncStopped {
                    Circle()
                        .fill(Color(effectivePalette.ink))
                        .frame(width: 6, height: 6)
                        .offset(x: 6, y: -3)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.tabHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(InklingPressStyle(scale: scrubSlot == nil ? 0.94 : 1.0, pressedOpacity: scrubSlot == nil ? 0.86 : 1.0))
        .background {
            if selected {
                Capsule()
                    .fill(Color(effectivePalette.ink).opacity(effectivePalette.isDark ? 0.14 : 0.09))
                    .frame(maxWidth: 66)
                    .padding(.horizontal, oneRow ? 0 : 4)
                    .scaleEffect(scrubSlot != nil && !reduceMotion ? 1.06 : 1)
                    .overlay(alignment: oneRow && slot == .section(.profile) ? .bottomTrailing : .bottom) {
                        if scrubSlot == slot { scrubLabel(for: slot) }
                    }
                    .matchedGeometryEffect(id: reduceMotion ? "pill-\(slot.id)" : "pill", in: selection)
                    .transition(reduceMotion ? .opacity : .identity)
            }
        }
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
