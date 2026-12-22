#if os(iOS)
import InklingCore
import SwiftUI
import UIKit

/// The prompt and paper travel with each page.
/// A push, pop or cancelled swipe leaves the tabs at the same screen coordinates.
struct PhonePageFooter: View {
    @Environment(\.palette) private var palette
    @Environment(Navigator.self) private var navigator
    let place: AskPlace?

    private var isSearchPage: Bool {
        if case .screen = place { return navigator.searching }
        return false
    }

    var body: some View {
        if !isSearchPage {
            VStack(spacing: 0) {
                if let place {
                    AskBar(place: place)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: 480)
                }
                Color.clear.frame(height: PhoneTabDock.tabClearance)
            }
            .frame(maxWidth: .infinity)
            .background { FooterPaper(ground: Color(palette.ground)) }
            .modifier(DockVisibility())
        }
    }
}

private struct FooterPaper: View {
    let ground: Color
    static let fadeHeight: CGFloat = 36

    var body: some View {
        ground
            .overlay(alignment: .top) {
                LinearGradient(colors: [ground.opacity(0), ground.opacity(0.2), ground.opacity(0.8), ground],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.fadeHeight)
                    .offset(y: -Self.fadeHeight)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Mask the prompt before revealing the drag title. One progress value keeps
/// the words apart even when a quick reversal interrupts the fade.
private struct DragTitleFade: Animatable, ViewModifier {
    var progress: Double
    let ground: Color
    let preview: Bool

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        // An invisible title can still surface over Ask in the accessibility tree.
        if progress > 0 {
            let cover = min(1, 2 * progress)
            content
                .opacity(max(0, 2 * progress - 1))
                .background {
                    if preview {
                        ground.opacity(cover)
                    } else {
                        FooterPaper(ground: ground)
                            .padding(.horizontal, -12)
                            .opacity(cover)
                    }
                }
        }
    }
}

private struct DockVisibility: ViewModifier {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var preview = false

    func body(content: Content) -> some View {
        let shown = preview || (!navigator.immersed && !shelf.asker.composing
            && !navigator.reviewing && !navigator.editingText)
        let still = reduceMotion || navigator.reading
        // Search remains mounted under a pushed page until its slide finishes.
        if preview || navigator.reading || !navigator.searching {
            content
                .offset(y: shown || still ? 0 : 28)
                .opacity(shown ? 1 : 0)
                .allowsHitTesting(shown)
                .accessibilityHidden(!shown)
                .animation(still ? InklingMotion.reduced : InklingMotion.bars, value: shown)
        }
    }
}

struct PhoneTabDock: View {
    @Environment(Shelf.self) private var shelf
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @AppStorage("inkling.tabLabels") private var labels = true
    @AppStorage("inkling.tabHaptics") private var haptics = true
    @GestureState private var dragging = false
    @State private var scrub = TabScrub()
    @State private var previewSlot: TabSlot?
    var preview = false
    @State private var lastScrubEnd: ContinuousClock.Instant?
    @State private var taps: [TabSlot: Int] = [:]
    @State private var dragTick = 0

    private static let tabHeight: CGFloat = 56
    private static let bottomPadding: CGFloat = 4
    fileprivate static let tabClearance = tabHeight + bottomPadding
    static let reservedHeight = AskBar.height + tabClearance
    static func readingClearance(compact: Bool) -> CGFloat {
        (compact ? tabClearance : reservedHeight) + FooterPaper.fadeHeight
    }

    private var effectivePalette: Palette { preview ? palette : (navigator.activePalette ?? palette) }
    private var reading: Bool { !preview && navigator.reading }
    private var active: TabSlot {
        if preview, let previewSlot, navigator.tabSlots.contains(previewSlot) { return previewSlot }
        return navigator.activeTabSlot
    }

    private var highlightedSlot: TabSlot { scrub.slot ?? active }
    private var scrubbing: Bool { scrub.slot != nil }

    var body: some View {
        let ground = Color(effectivePalette.ground)
        VStack(spacing: 0) {
            if preview {
                Text("Tap or slide to preview")
                    .font(.inter(13, weight: .medium, relativeTo: .footnote))
                    .foregroundStyle(Color(effectivePalette.muted))
                    .frame(height: AskBar.height)
                    .accessibilityHidden(scrubbing)
            }
            iconTabRow
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
                .background(alignment: .top) {
                    Color(effectivePalette.hairline)
                        .frame(height: 0.5)
                        .ignoresSafeArea(.container, edges: .horizontal)
                }
        }
        .padding(.bottom, Self.bottomPadding)
        .frame(maxWidth: .infinity)
        .background {
            if !preview {
                ground.ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
            }
        }
        .environment(\.palette, effectivePalette)
        .environment(\.colorScheme, effectivePalette.isDark ? .dark : .light)
        .modifier(DockVisibility(preview: preview))
        .onChange(of: dragging) { _, inFlight in
            // UIKit can cancel a touch without sending onEnded.
            if !inFlight { scrub = TabScrub() }
        }
        .sensoryFeedback(.impact(weight: .light, intensity: 0.65), trigger: taps) { _, _ in haptics }
        .sensoryFeedback(.impact(weight: .light, intensity: 0.45), trigger: navigator.pageOpenCount) { _, _ in
            haptics && !preview
        }
        .sensoryFeedback(.selection, trigger: dragTick) { _, _ in haptics }
    }

    private var iconTabRow: some View {
        let slots = navigator.tabSlots
        // Keep the still scroll view as the UIKit host for long-press context menus.
        return GeometryReader { geometry in
            let width = geometry.size.width
            let cell = width / CGFloat(slots.count)
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                        let lift = scrub.proximity(to: index, count: slots.count, cell: cell)
                        slotButton(for: slot, width: cell, proximity: lift)
                    }
                }
                .frame(width: width)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isTabBar)
                .accessibilityLabel(preview ? "Tab Bar Preview" : "Tab Bar")
                .accessibilityIdentifier(preview ? "tab-bar-preview" : "tab-bar")
            }
            .scrollDisabled(true)
            .scrollClipDisabled()
            .scrollIndicators(.hidden)
            .simultaneousGesture(scrubGesture(slots: slots, width: width))
            .overlay(alignment: .top) {
                selectionTrack(slots: slots, width: width, cell: cell)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(height: Self.tabHeight)
        .padding(.horizontal, preview ? 0 : 12)
    }

    /// The rule follows a drag continuously. On release it settles over the
    /// destination. The label stays centred on the slot, inset at either edge.
    private func selectionTrack(slots: [TabSlot], width: CGFloat, cell: CGFloat) -> some View {
        let index = slots.firstIndex(of: highlightedSlot) ?? 0
        let center = (CGFloat(index) + 0.5) * cell
        let x = min(width - cell / 2, max(cell / 2, scrubbing ? scrub.x : center))
        let direction: CGFloat = layoutDirection == .rightToLeft ? -1 : 1
        return ZStack(alignment: .leading) {
            if !reduceMotion {
                selectionMark(cell: cell)
                    .offset(x: direction * (x - cell / 2))
                    .animation(nil, value: x)
            }
        }
        .frame(width: width, height: 0, alignment: .leading)
        .overlay(alignment: .bottomLeading) {
            Text(highlightedSlot.title)
                .font(.inter(14, weight: .semibold, relativeTo: .footnote))
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .foregroundStyle(Color(effectivePalette.navigation))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .visualEffect { title, geometry in
                    let labelWidth = geometry.size.width
                    let leading = max(0, min(center - labelWidth / 2, width - labelWidth))
                    return title.offset(x: direction * leading)
                }
                .animation(nil, value: highlightedSlot)
                .frame(width: width, height: AskBar.height, alignment: .leading)
                .modifier(DragTitleFade(progress: scrubbing ? 1 : 0,
                                        ground: Color(effectivePalette.ground), preview: preview))
                .animation(.linear(duration: 0.1), value: scrubbing)
        }
    }

    /// A stronger ink stroke and a faint wash that dissolves into the paper.
    /// The cell-sized frame keeps its centre still as the stroke stretches.
    private func selectionMark(cell: CGFloat) -> some View {
        let ink = Color(effectivePalette.navigation)
        let radius = max(1, min(31, cell / 2))
        return Capsule()
            .fill(ink)
            .frame(width: min(cell * 0.75, scrubbing ? 50 : 44), height: 3)
            .frame(width: cell)
            .overlay(alignment: .top) {
                RadialGradient(colors: [ink.opacity(reading ? 0.035 : 0.065), ink.opacity(0)],
                               center: .top, startRadius: 0, endRadius: radius)
                    .frame(height: radius)
            }
            .animation(reduceMotion ? nil : InklingMotion.press, value: scrubbing)
    }

    private func scrubGesture(slots: [TabSlot], width: CGFloat) -> some Gesture {
        func track(_ value: DragGesture.Value) {
            let previous = scrub.slot ?? active
            scrub.update(translation: value.translation, location: value.location.x,
                         width: width, rtl: layoutDirection == .rightToLeft, slots: slots)
            // Include a last crossing reported only on lift. Returning to the
            // active slot on cancellation never generates an extra tick.
            if let slot = scrub.slot, slot != previous { dragTick += 1 }
        }

        return DragGesture(minimumDistance: 10)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in track(value) }
            .onEnded { value in
                track(value)
                lastScrubEnd = ContinuousClock.continuous.now
                let destination = scrub.slot
                scrub = TabScrub()
                if let destination, destination != active { switchTo(destination) }
            }
    }

    private func slotButton(for slot: TabSlot, width: CGFloat, proximity: CGFloat?) -> some View {
        let selected = highlightedSlot == slot
        let isActive = active == slot
        let activate = {
            guard !dragging else { return }
            commitTap(slot)
        }
        return Button(action: activate) {
            PhoneTabLabel(slot: slot, selected: selected, labels: labels,
                          proximity: proximity, taps: taps[slot, default: 0])
                .frame(width: width, height: Self.tabHeight)
                .contentShape(Rectangle())
                .overlay(alignment: .top) {
                    if reduceMotion && selected {
                        selectionMark(cell: width).transition(.opacity)
                    }
                }
                .animation(reduceMotion ? InklingMotion.reduced : nil, value: selected)
        }
        .buttonStyle(InklingPressStyle(scale: scrubbing ? 1 : 0.92, pressedOpacity: scrubbing ? 1 : 0.78))
        // In a tab bar iOS promotes the animated image and adaptive caption
        // to separate buttons. Give the entire slot one native button instead.
        .accessibilityRepresentation {
            Button(slot.title, action: activate)
                .accessibilityIdentifier((preview ? "preview-" : "") + accessibilityId(for: slot))
                .accessibilityAddTraits(isActive ? .isSelected : [])
        }
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 12))
        .contextMenu { if !preview { quickMenu(for: slot) } }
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
            ProfileActions()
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
        taps[slot, default: 0] += 1
        if active == slot {
            guard !preview, !navigator.isAtRoot(slot: slot) else { return }
            navigator.popToRoot(slot: slot)
            return
        }
        switchTo(slot)
    }

    private func switchTo(_ slot: TabSlot) {
        if preview {
            previewSlot = slot
            return
        }
        switch slot {
        case .section(let section):
            navigator.activeShortcut = nil
            navigator.section = section
        case .shortcut(let shortcut):
            navigator.activeShortcut = shortcut
        }
    }
}

/// The same glyph and title in the bar and its live preview.
private struct PhoneTabLabel: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let slot: TabSlot
    let selected: Bool
    let labels: Bool
    let proximity: CGFloat?
    let taps: Int

    var body: some View {
        let still = reduceMotion
        let lift = still ? 0 : (proximity ?? (selected ? 0.55 : 0))
        VStack(spacing: 3) {
            Image(systemName: selected ? slot.activeSymbol : slot.symbol)
                .font(.system(size: slot == .section(.library) ? 18 : 19, weight: selected ? .semibold : .regular))
                .symbolRenderingMode(.monochrome)
                .contentTransition(still ? .opacity : .identity)
                .frame(height: 23)
                .scaleEffect(1 + 0.16 * lift)
                .offset(y: -1.75 * lift)
                .animation(!still && proximity == nil ? InklingMotion.snappy : nil, value: lift)
                .keyframeAnimator(initialValue: CGFloat.zero, trigger: taps) { icon, pulse in
                    icon
                        .scaleEffect(still ? 1 : 1 + 0.065 * pulse)
                        .offset(y: still ? 0 : -1.5 * pulse)
                } keyframes: { _ in
                    CubicKeyframe(CGFloat(1), duration: 0.095)
                    CubicKeyframe(CGFloat(0), duration: 0.14)
                }
            if labels {
                ViewThatFits(in: .horizontal) {
                    Text(slot.title).padding(.horizontal, 3)
                    Text(slot.caption)
                }
                .font(.inter(10, weight: selected ? .semibold : .medium, relativeTo: .caption2))
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
        }
        .foregroundStyle(Color(selected ? palette.navigation : palette.muted))
        .animation(reduceMotion ? nil : InklingMotion.snappy, value: labels)
    }
}
#endif
