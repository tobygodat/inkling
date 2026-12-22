#if os(iOS)
import InklingCore
import SwiftUI
import UIKit

/// The paper under the tabs travels with each page.
/// A push, pop or cancelled swipe leaves the tabs at the same screen coordinates.
struct PhonePageFooter: View {
    @Environment(\.palette) private var palette
    @Environment(Navigator.self) private var navigator
    @Environment(\.phoneSlot) private var slot
    /// On a page, which can put it away. A list's stays put under the page over it, and only gives
    /// its place to the list's own search.
    var folds = true

    var body: some View {
        if folds || !navigator.isSearchOpen(in: slot) {
            Color.clear
                .frame(height: PhoneTabDock.tabClearance)
                .frame(maxWidth: .infinity)
                .background { FooterPaper(ground: Color(palette.ground)) }
                .modifier(FooterVisibility(folds: folds))
        }
    }
}

private struct FooterPaper: View {
    let ground: Color

    var body: some View {
        ground
            .overlay(alignment: .top) { FooterFade(ground: ground) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The page fading into the paper just above it.
struct FooterFade: View {
    let ground: Color
    static let height: CGFloat = 36

    var body: some View {
        LinearGradient(colors: [ground.opacity(0), ground.opacity(0.2), ground.opacity(0.8), ground],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: Self.height)
            .offset(y: -Self.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Mask the page before revealing the drag title. One progress value keeps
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
        // An invisible title can still surface over the page in the accessibility tree.
        if progress > 0 {
            let cover = min(1, 2 * progress)
            content
                .opacity(max(0, 2 * progress - 1))
                .background {
                    if preview {
                        ground.opacity(cover)
                    } else {
                        FooterPaper(ground: ground)
                            .padding(.horizontal, -Space.row)
                            .opacity(cover)
                    }
                }
        }
    }
}

/// Reading, a review or typing puts the page's own foot away.
private struct FooterVisibility: ViewModifier {
    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let folds: Bool

    func body(content: Content) -> some View {
        let shown = !folds || (!navigator.immersed && !navigator.reviewing && !navigator.editingText)
        content
            // The bar unfolds or the keyboard goes first, so this never crosses text on its way back.
            .animation(InklingMotion.reduced.delay(shown && !reduceMotion ? 0.15 : 0)) { $0.opacity(shown ? 1 : 0) }
            .allowsHitTesting(shown)
            .accessibilityHidden(true)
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
    @AppStorage("inkling.readerProgress") private var showsProgress = true
    @GestureState private var dragging = false
    @State private var scrub = TabScrub()
    @State private var previewSlot: TabSlot?
    var preview = false
    /// The home indicator's room under the bar.
    var footInset: CGFloat = 0
    @State private var lastScrubEnd: ContinuousClock.Instant?
    @State private var taps = 0
    @State private var dragTick = 0
    @State private var arrived: ArrivedPages?

    static let maxWidth: CGFloat = 480
    private static let tabHeight: CGFloat = 56
    private static let bottomPadding: CGFloat = 4
    static let tabClearance = tabHeight + bottomPadding
    /// What a page's last line stays clear of.
    static let readingClearance = tabClearance + FooterFade.height
    /// How tall the name of the tab under a sliding finger is.
    private static let titleHeight: CGFloat = 48

    private var effectivePalette: Palette { preview ? palette : (navigator.activePalette ?? palette) }
    private var active: TabSlot {
        if preview, let previewSlot, navigator.tabSlots.contains(previewSlot) { return previewSlot }
        return navigator.activeTabSlot
    }

    private var highlightedSlot: TabSlot { scrub.slot ?? active }
    private var scrubbing: Bool { scrub.slot != nil }

    /// Reading has put the bars away and the page is all the way in.
    private var folded: Bool {
        navigator.immersed && arrived?.slots.contains(navigator.activeTabSlot) == true
    }

    /// Ask or reading has the tabs' place.
    private var covered: Bool { !preview && (shelf.asker.composing || folded) }

    /// How far folding goes: down to just above the home indicator, to the edge of a screen without
    /// one, or off it when there is no progress to show.
    private var drop: CGFloat {
        let toEdge = Self.tabClearance + footInset
        return showsProgress ? toEdge - (footInset > 0 ? 21 : 3) : toEdge + 4
    }

    var body: some View {
        Group {
            if preview {
                previewBar
            } else if navigator.reading || !navigator.searching {
                // Search remains mounted under a pushed page until its slide finishes.
                bar
            }
        }
        .environment(\.palette, effectivePalette)
        .environment(\.colorScheme, effectivePalette.isDark ? .dark : .light)
        .onAppear { if !preview, arrived == nil { arrived = ArrivedPages(navigator.travel) } }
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

    /// The tabs and their paper, which Ask lifts and reading folds away.
    private var bar: some View {
        let asking = shelf.asker.composing
        let away = !asking && (navigator.reviewing || navigator.editingText)
        return PhoneAskDock(folded: folded, drop: drop, line: line(asking: asking), keepsLine: showsProgress) {
            // Papered over rather than faded: at no opacity SwiftUI drops the tabs' scroll view, and
            // puts it back a frame before it fades. The line on their top edge stays clear.
            tabs
                .overlay { Color(effectivePalette.ground).padding(.top, Space.tight).opacity(covered ? 1 : 0) }
                .animation(reduceMotion ? InklingMotion.reduced : covered ? InklingMotion.touch : InklingMotion.place, value: covered)
                .allowsHitTesting(!covered)
        }
        .offset(y: away && !reduceMotion ? 28 : 0)
        .opacity(away ? 0 : 1)
        .allowsHitTesting(!away)
        .accessibilityHidden(away)
        .animation(reduceMotion ? InklingMotion.reduced : InklingMotion.place, value: away)
    }

    private var previewBar: some View {
        VStack(spacing: 0) {
            // Where the name of the tab under the finger comes up.
            Color.clear.frame(height: Self.titleHeight)
            tabs.background(alignment: .top) { line(asking: false).frame(height: TabLine.height) }
        }
    }

    private var tabs: some View {
        iconTabRow
            .frame(maxWidth: Self.maxWidth)
            .frame(maxWidth: .infinity)
            .padding(.bottom, Self.bottomPadding)
    }

    private var inset: CGFloat { preview ? 0 : 12 }

    private func line(asking: Bool) -> TabLine {
        TabLine(navigator: preview ? nil : navigator, setting: .init(
            slots: navigator.tabSlots, slot: highlightedSlot, finger: scrubbing ? scrub.x : nil, asking: asking,
            showsProgress: showsProgress, palette: effectivePalette, inset: inset, still: reduceMotion,
            rightToLeft: layoutDirection == .rightToLeft
        ))
    }

    private var iconTabRow: some View {
        let slots = navigator.tabSlots
        // Keep the still scroll view as the UIKit host for long-press context menus.
        return GeometryReader { geometry in
            let width = geometry.size.width
            let row = TabRow(width: width, count: slots.count)
            let button = { (index: Int) in
                slotButton(for: slots[index], width: row.cell(index), proximity: scrub.proximity(to: index, in: row))
            }
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(slots.prefix(row.before)) { button(slots.firstIndex(of: $0) ?? 0) }
                    ask
                    ForEach(slots.dropFirst(row.before)) { button(slots.firstIndex(of: $0) ?? 0) }
                }
                .frame(width: width)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isTabBar)
                .accessibilityLabel(preview ? "Tab Bar Preview" : "Tab Bar")
                .accessibilityIdentifier(preview ? "tab-bar-preview" : "tab-bar")
                // The scroll view doesn't pass this on from outside.
                .accessibilityHidden(covered)
            }
            .scrollDisabled(true)
            .scrollClipDisabled()
            .scrollIndicators(.hidden)
            .simultaneousGesture(scrubGesture(slots: slots, row: row))
            .overlay(alignment: .top) {
                dragTitle(slots: slots, row: row)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(height: Self.tabHeight)
        .padding(.horizontal, inset)
    }

    /// The name of the tab under a sliding finger, centred on its slot and inset at either edge.
    private func dragTitle(slots: [TabSlot], row: TabRow) -> some View {
        let width = row.width
        let center = row.middle(slots.firstIndex(of: highlightedSlot) ?? 0)
        let direction: CGFloat = layoutDirection == .rightToLeft ? -1 : 1
        return Color.clear
            .frame(width: width, height: 0)
            .overlay(alignment: .bottomLeading) {
                Text(highlightedSlot.title)
                    .font(.inter(.body, weight: .semibold))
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
                    .frame(width: width, height: Self.titleHeight, alignment: .leading)
                    .modifier(DragTitleFade(progress: scrubbing ? 1 : 0,
                                            ground: Color(effectivePalette.ground), preview: preview))
                    .animation(InklingMotion.touch, value: scrubbing)
            }
    }

    private func scrubGesture(slots: [TabSlot], row: TabRow) -> some Gesture {
        func track(_ value: DragGesture.Value) {
            let previous = scrub.slot ?? active
            scrub.update(translation: value.translation, location: value.location.x,
                         row: row, rtl: layoutDirection == .rightToLeft, slots: slots)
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

    /// Ask, about whatever is on show.
    private var ask: some View {
        let activate = {
            guard !dragging else { return }
            shelf.asker.openComposer()
        }
        return Button(action: activate) {
            ZStack {
                Circle().fill(Color(effectivePalette.segment))
                Circle().strokeBorder(Color(effectivePalette.hairline), lineWidth: 1)
                if shelf.asker.busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "text.bubble")
                        .symbol(.title, weight: .medium, mac: 19)
                        .dynamicTypeSize(.large)
                        .foregroundStyle(Color(effectivePalette.ink))
                }
            }
            .frame(width: 48, height: 48)
            .frame(width: TabRow.ask, height: Self.tabHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(InklingPressStyle(scale: scrubbing ? 1 : 0.92))
        .allowsHitTesting(!preview)
        // One button to VoiceOver, for the same reason as a tab.
        .accessibilityRepresentation {
            Button(shelf.asker.place.prompt, action: activate).accessibilityIdentifier("ask")
        }
        .accessibilityHidden(preview)
        .accessibilityShowsLargeContentViewer { Label("Ask", systemImage: "text.bubble") }
    }

    private func slotButton(for slot: TabSlot, width: CGFloat, proximity: CGFloat?) -> some View {
        let selected = highlightedSlot == slot
        let isActive = active == slot
        let activate = {
            guard !dragging else { return }
            commitTap(slot)
        }
        return Button(action: activate) {
            PhoneTabLabel(slot: slot, selected: selected, labels: labels, proximity: proximity)
                .frame(width: width, height: Self.tabHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(InklingPressStyle(scale: scrubbing ? 1 : 0.92, pressedOpacity: scrubbing ? 1 : 0.78))
        // In a tab bar iOS promotes the animated image and adaptive caption
        // to separate buttons. Give the entire slot one native button instead.
        .accessibilityRepresentation {
            Button(slot.title, action: activate)
                .accessibilityIdentifier((preview ? "preview-" : "") + accessibilityId(for: slot))
                .accessibilityAddTraits(isActive ? .isSelected : [])
        }
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: Corner.card))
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
                withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.place) {
                    navigator.unpin(shortcut)
                }
            }
            let unpinned = PinnedShortcut.allCases.filter { !navigator.isPinned($0) }
            if !unpinned.isEmpty {
                Menu("Replace with…", systemImage: "arrow.left.arrow.right") {
                    ForEach(unpinned) { replacement in
                        Button {
                            withAnimation(reduceMotion ? InklingMotion.reduced : InklingMotion.place) {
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
        taps += 1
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

    var body: some View {
        let lift = reduceMotion ? 0 : (proximity ?? 0)
        VStack(spacing: Space.tight) {
            TabGlyph(slot: slot, selected: selected, ink: palette.navigation, idle: palette.muted, still: reduceMotion)
                .frame(width: 34, height: 23)
                .scaleEffect(1 + 0.16 * lift)
                .offset(y: -1.75 * lift)
                .animation(!reduceMotion && proximity == nil ? InklingMotion.place : nil, value: lift)
            if labels {
                ViewThatFits(in: .horizontal) {
                    Text(slot.title).padding(.horizontal, Space.tight)
                    Text(slot.caption)
                }
                .font(.inter(.caption, weight: selected ? .semibold : .medium))
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(Color(selected ? palette.navigation : palette.muted))
                // Letting go of the button would otherwise fade this in behind the page.
                .animation(nil, value: selected)
            }
        }
        .animation(reduceMotion ? nil : InklingMotion.place, value: labels)
    }
}

/// Ink runs down from the line into the tab you choose, and back up out of the one you leave. It
/// plays on the render server like the line, as redrawing symbols for every frame is slow.
private struct TabGlyph: UIViewRepresentable {
    let slot: TabSlot
    let selected: Bool
    let ink: UIColor
    let idle: UIColor
    let still: Bool

    func makeUIView(context: Context) -> InkedGlyph { InkedGlyph() }

    func updateUIView(_ view: InkedGlyph, context: Context) {
        view.slot = slot
        view.full.tintColor = ink
        view.empty.tintColor = idle
        view.fill(selected, still: still)
    }

    final class InkedGlyph: UIView {
        let full = UIImageView(), empty = UIImageView()
        /// Each symbol shows through a window. The two move together, one below the other.
        private let above = CALayer(), below = CALayer()
        private var filled: Bool?

        var slot: TabSlot? {
            didSet {
                guard let slot, slot != oldValue else { return }
                let size: CGFloat = slot == .section(.library) ? 18 : 19
                full.image = UIImage(systemName: slot.activeSymbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .semibold))
                empty.image = UIImage(systemName: slot.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .regular))
            }
        }

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            for (symbol, window) in [(empty, below), (full, above)] {
                symbol.contentMode = .center
                window.backgroundColor = UIColor.black.cgColor
                symbol.layer.mask = window
                addSubview(symbol)
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            for symbol in [empty, full] { symbol.frame = bounds }
            place()
        }

        func fill(_ on: Bool, still: Bool) {
            guard filled != on else { return }
            let first = filled == nil
            filled = on
            place()
            guard !first else { return }
            if still { return layer.crossfade() }
            for window in [above, below] {
                window.settle("position.y", by: on ? -bounds.height : bounds.height, InklingMotion.leadingSpring)
            }
        }

        private func place() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            above.frame = bounds.offsetBy(dx: 0, dy: filled == true ? 0 : -bounds.height)
            below.frame = bounds.offsetBy(dx: 0, dy: filled == true ? bounds.height : 0)
            CATransaction.commit()
        }
    }
}
#endif
