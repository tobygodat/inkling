import InklingCore
import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// TextKit 2 helpers both text views share: where a character is laid out, and which character
/// is at a height.
enum Layout {
    /// Lay out the text from its start so estimates above the target can't move it later.
    static func top(of anchor: ReaderModel.Anchor, in layout: NSTextLayoutManager) -> CGFloat? {
        let document = layout.documentRange
        guard let location = layout.location(document.location, offsetBy: max(anchor.character, 0)) else { return nil }
        let end = layout.location(location, offsetBy: 4_000) ?? document.endLocation
        if let before = NSTextRange(location: document.location, end: end) {
            layout.ensureLayout(for: before)
        }
        return fastTop(of: anchor, in: layout)
    }

    /// Where the line at `anchor` is, for text already laid out from its start down past it: the
    /// fragment is read as it stands, with nothing laid out first.
    static func fastTop(of anchor: ReaderModel.Anchor, in layout: NSTextLayoutManager) -> CGFloat? {
        let document = layout.documentRange
        guard let location = layout.location(document.location, offsetBy: max(anchor.character, 0)) else { return nil }
        if location.compare(document.endLocation) == .orderedSame { return layout.usageBoundsForTextContainer.maxY }
        guard let fragment = layout.textLayoutFragment(for: location),
              let line = fragment.textLineFragment(for: location, isUpstreamAffinity: false) else { return nil }
        let bounds = line.typographicBounds
        return fragment.layoutFragmentFrame.minY + bounds.minY + anchor.within * bounds.height
    }

    static func anchor(at y: CGFloat, in layout: NSTextLayoutManager) -> ReaderModel.Anchor? {
        // Scroll views can round a restored line up to the previous pixel.
        let sample = max(y, 0) + 0.5
        guard let fragment = layout.textLayoutFragment(for: CGPoint(x: 1, y: sample)) else { return nil }
        let top = fragment.layoutFragmentFrame.minY
        guard let line = fragment.textLineFragment(forVerticalOffset: sample - top, requiresExactMatch: false)
                ?? fragment.textLineFragments.last else { return nil }
        let start = layout.offset(from: layout.documentRange.location, to: fragment.rangeInElement.location)
        let bounds = line.typographicBounds
        // Keep paragraph spacing in the in-memory offset, too.
        let within = (max(y, 0) - top - bounds.minY) / max(bounds.height, 1)
        return ReaderModel.Anchor(character: start + line.characterRange.location, within: within)
    }

    /// Lays `range` out again at once. A recolour drops the layout of what it touches, and text above
    /// the page left to TextKit's estimates would move the page by a fraction of a line.
    static func relayOut(_ range: NSRange, in layout: NSTextLayoutManager) {
        guard range.length > 0,
              let start = layout.location(layout.documentRange.location, offsetBy: range.location),
              let end = layout.location(start, offsetBy: range.length),
              let text = NSTextRange(location: start, end: end) else { return }
        layout.ensureLayout(for: text)
    }

    /// Gives `subrange` (or the whole text when `nil`) `text`'s colours in a new paper. Fonts,
    /// paragraph styles and attachments stay as they are, so nothing lays out the prefix before
    /// the visible page.
    static func recolour(
        _ storage: NSTextStorage, to text: NSAttributedString, in subrange: NSRange? = nil,
        highlights: (ranges: IndexSet, color: PlatformColor)? = nil
    ) {
        let limit = min(text.length, storage.length)
        let range: NSRange
        if let subrange {
            let start = max(0, min(subrange.location, limit))
            let end = max(start, min(NSMaxRange(subrange), limit))
            range = NSRange(location: start, length: end - start)
        } else {
            range = NSRange(location: 0, length: limit)
        }
        guard range.length > 0 else { return }
        storage.beginEditing()
        text.enumerateAttribute(.foregroundColor, in: range, options: []) { value, sub, _ in
            if let value { storage.addAttribute(.foregroundColor, value: value, range: sub) }
        }
        text.enumerateAttribute(.backgroundColor, in: range, options: []) { value, sub, _ in
            if let value {
                storage.addAttribute(.backgroundColor, value: value, range: sub)
            } else {
                storage.removeAttribute(.backgroundColor, range: sub)
            }
        }
        text.enumerateAttribute(.underlineColor, in: range, options: []) { value, sub, _ in
            if let value { storage.addAttribute(.underlineColor, value: value, range: sub) }
        }
        // Code fills and highlights share the same attribute. Restore only marks in this slice.
        if let highlights {
            for mark in highlights.ranges.rangeView(of: range.location..<NSMaxRange(range)) {
                storage.addAttribute(.backgroundColor, value: highlights.color, range: NSRange(mark))
            }
        }
        storage.endEditing()
    }

    static func highlightIndices(_ ranges: [NSRange]) -> IndexSet {
        var marked = IndexSet()
        for range in ranges { marked.insert(integersIn: range.location..<NSMaxRange(range)) }
        return marked
    }

    /// Paints the highlights on `storage`, putting back what `base` had under the ones removed.
    static func paint(_ storage: NSTextStorage, base: NSAttributedString, from old: [NSRange], to new: [NSRange], color: PlatformColor) {
        storage.beginEditing()
        for range in old where NSMaxRange(range) <= base.length {
            storage.removeAttribute(.backgroundColor, range: range)
            base.enumerateAttribute(.backgroundColor, in: range) { value, sub, _ in
                if let value { storage.addAttribute(.backgroundColor, value: value, range: sub) }
            }
        }
        for range in new where NSMaxRange(range) <= storage.length {
            storage.addAttribute(.backgroundColor, value: color, range: range)
        }
        storage.endEditing()
    }
}

/// A jump can leave gaps on either side of the new page. Only the idle sweep fills them in.
struct PaperSweep {
    private var pending: IndexSet
    var isEmpty: Bool { pending.isEmpty }

    init(length: Int = 0, visible: NSRange = NSRange()) {
        pending = IndexSet(integersIn: 0..<length)
        pending.remove(integersIn: visible.location..<NSMaxRange(visible))
    }

    mutating func approaching(_ character: Int) -> [NSRange] {
        guard pending.intersects(integersIn: max(0, character - 6_000)..<(character + 10_000)) else { return [] }
        let window = max(0, character - 8_000)..<(character + 12_000)
        let ranges = pending.rangeView(of: window).map { NSRange($0) }
        pending.remove(integersIn: window)
        return ranges
    }

    mutating func next(around character: Int) -> NSRange? {
        let chunk: Range<Int>
        if let after = pending.rangeView(of: character...).first {
            chunk = after.prefix(12_000)
        } else if let before = pending.rangeView.last {
            chunk = before.suffix(12_000)
        } else {
            return nil
        }
        pending.remove(integersIn: chunk)
        return NSRange(chunk)
    }
}

/// Temporary ink on each line of the utterance. Keeping it out of TextKit's storage
/// preserves selections, link styles and saved highlights underneath the voice.
final class SpokenCue: PlatformView {
    private let wash = CAShapeLayer()
    private let rule = CAShapeLayer()

    #if os(macOS)
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #endif

    func show(_ span: NSRange?, on view: ColumnTextView, color: PlatformColor) -> CGRect? {
        guard let span, span.length > 0, let layout = view.textLayoutManager,
              let start = layout.location(layout.documentRange.location, offsetBy: span.location),
              let end = layout.location(start, offsetBy: span.length),
              let range = NSTextRange(location: start, end: end) else {
            if superview != nil { removeFromSuperview() }
            return nil
        }
        var lines: [CGRect] = []
        layout.enumerateTextSegments(in: range, type: .standard, options: .rangeNotRequired) { _, rect, _, _ in
            if !rect.isEmpty { lines.append(rect) }
            return true
        }
        guard !lines.isEmpty else { removeFromSuperview(); return nil }
        let box = lines.reduce(CGRect.null) { $0.union($1) }
        #if os(macOS)
        let origin = view.textContainerOrigin
        wantsLayer = true
        guard let backing = layer else { return nil }
        #else
        let origin = CGPoint(x: view.textContainerInset.left, y: view.textContainerInset.top)
        isUserInteractionEnabled = false
        let backing = layer
        #endif
        let bands = CGMutablePath()
        let edges = CGMutablePath()
        for line in lines {
            let local = line.offsetBy(dx: -box.minX, dy: -box.minY)
            bands.addRoundedRect(in: local, cornerWidth: Corner.mark, cornerHeight: Corner.mark)
            edges.addRect(CGRect(x: local.minX, y: local.maxY - 1, width: local.width, height: 1))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = box.offsetBy(dx: origin.x, dy: origin.y)
        if wash.superlayer == nil {
            backing.addSublayer(wash)
            backing.addSublayer(rule)
        }
        wash.frame = bounds
        wash.path = bands
        wash.fillColor = color.withAlphaComponent(Opacity.wash).cgColor
        rule.frame = bounds
        rule.path = edges
        rule.fillColor = color.cgColor
        CATransaction.commit()
        if superview == nil { view.addSubview(self) }
        return frame
    }

    /// Leave some context above a new sentence, unless it needs the entire page.
    static func scrollTarget(for box: CGRect, top: CGFloat, height: CGFloat) -> CGFloat? {
        guard height > 0, box.minY < top - 1 || box.maxY > top + height + 1 else { return nil }
        return box.minY - min(height / 4, max(0, height - box.height))
    }
}

#if os(iOS)
/// Parks the last two laid-out `ColumnTextView` instances by `rendered.text` identity so
/// returning to a recently closed book or article reuses its TextKit 2 layout with zero frame hitch.
/// Highlight state lives here in Swift-initialized storage rather than on `ColumnTextView` because
/// `UITextView(usingTextLayoutManager:)` does not run Swift stored-property initializers.
@MainActor
private enum ParkedReaderViews {
    struct Entry {
        /// The text itself, held so its address can never be freed and reused by another book's,
        /// which a bare `ObjectIdentifier` would then match.
        let text: NSAttributedString
        let view: ColumnTextView
        let paintedRanges: [NSRange]
        let paintedPassages: [Passage]
        let palette: Palette
        /// The line at the top as the reader left it, the offset that showed it, and at what width.
        let lastAnchor: ReaderModel.Anchor?
        let lastOffsetY: CGFloat
        let lastWidth: CGFloat
    }

    private static var entries: [Entry] = []
    private static var observerRegistered = false

    static func take(for text: NSAttributedString) -> Entry? {
        guard let index = entries.firstIndex(where: { $0.text === text }) else { return nil }
        return entries.remove(at: index)
    }

    static func park(
        _ view: ColumnTextView,
        for text: NSAttributedString,
        paintedRanges: [NSRange],
        paintedPassages: [Passage],
        palette: Palette,
        lastAnchor: ReaderModel.Anchor?,
        lastOffsetY: CGFloat,
        lastWidth: CGFloat
    ) {
        registerMemoryWarningIfNeeded()
        entries.removeAll { $0.text === text || $0.view === view }
        entries.append(Entry(
            text: text,
            view: view,
            paintedRanges: paintedRanges,
            paintedPassages: paintedPassages,
            palette: palette,
            lastAnchor: lastAnchor,
            lastOffsetY: lastOffsetY,
            lastWidth: lastWidth
        ))
        while entries.count > 2 {
            entries.removeFirst()
        }
    }

    private static func registerMemoryWarningIfNeeded() {
        guard !observerRegistered else { return }
        observerRegistered = true
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { entries.removeAll() }
        }
    }
}

struct ReaderText: UIViewRepresentable {
    let model: ReaderModel
    let palette: Palette
    let column: CGFloat
    /// Whether the reader's tab is the one showing. A hidden one lays out and recolours nothing.
    let isActive: Bool
    let controls: ReaderControls

    func makeCoordinator() -> Coordinator { Coordinator(model: model, palette: palette) }

    func makeUIView(context: Context) -> ColumnTextView {
        let view: ColumnTextView
        let parked = ParkedReaderViews.take(for: model.rendered.text)
        if let parked {
            view = parked.view
        } else {
            let fresh = ColumnTextView(usingTextLayoutManager: true)
            fresh.isEditable = false
            fresh.isSelectable = true
            fresh.linkTextAttributes = [:]
            fresh.textContainer.lineFragmentPadding = 0
            fresh.alwaysBounceVertical = true
            fresh.contentInsetAdjustmentBehavior = .never
            fresh.accessibilityIdentifier = "reader"
            if FrameProbe.isActive || ScrollProbe.isAsked {
                // Keep XCUITest gesture synthesis from triggering UIKit's O(paragraphs × chars)
                // UITextViewAccessibility._accessibilityParagraphElements snapshot during measurement.
                fresh.accessibilityElementsHidden = true
            }
            fresh.attributedText = model.rendered.text
            view = fresh
        }
        view.column = column
        view.footerClearance = PhoneTabDock.readingClearance
        view.backgroundColor = palette.ground
        view.tintColor = palette.link
        view.alpha = 1
        view.transform = .identity
        view.barsHidden = model.chromeHidden
        view.tabHidden = !isActive
        context.coordinator.isTabActive = isActive
        context.coordinator.controls = controls
        view.delegate = context.coordinator
        view.attachTap(target: context.coordinator, action: #selector(Coordinator.tapped(_:)), delegate: context.coordinator)
        view.panGestureRecognizer.addTarget(context.coordinator, action: #selector(Coordinator.panned(_:)))
        context.coordinator.view = view
        ScrollProbe.watch(view)
        if let parked {
            context.coordinator.syncHighlightsAfterReuse(
                paintedRanges: parked.paintedRanges,
                paintedPassages: parked.paintedPassages,
                previousPalette: parked.palette
            )
        } else {
            context.coordinator.repaint()
        }
        view.pending = model.jump.map { ReaderModel.Anchor(character: $0, within: model.jumpWithin) }
        model.jump = nil
        // The page drawn by the screen that holds the reader: a zero-copy GPU snapshot of the text,
        // its paper and its fades, with no CPU pixel rasterization on the tap that changes paper.
        model.snapshot = { [weak view] in
            var holder: UIResponder? = view
            while let next = holder, !(next is UIViewController) { holder = next.next }
            guard let page = (holder as? UIViewController)?.view ?? view, page.bounds.width > 0 else { return nil }
            return page.snapshotView(afterScreenUpdates: false)
        }
        let end = context.environment.pageEnd
        end?.text = view
        view.onLaidOut = { [weak coordinator = context.coordinator, weak end] in
            coordinator?.report()
            coordinator?.model.ready = true
            end?.arrived()
        }
        // A parked view at the width it was left at is laid out already: the place it was left at
        // comes back as the offset that showed it, and any other from the fragment as it stands.
        if let parked, let pending = view.pending, view.bounds.width > 0, abs(view.bounds.width - parked.lastWidth) < 0.5,
           view.isLaidOut(through: pending.character) {
            view.pending = nil
            if pending == parked.lastAnchor {
                view.contentOffset.y = parked.lastOffsetY
            } else if let y = view.offset(for: pending) {
                view.contentOffset.y = y
            }
            view.onLaidOut?()
        }
        return view
    }

    static func dismantleUIView(_ view: ColumnTextView, coordinator: Coordinator) {
        coordinator.cancelPendingRecolour()
        coordinator.spoken.removeFromSuperview()
        view.forgetGoal()
        view.delegate = nil
        view.detachTap()
        view.panGestureRecognizer.removeTarget(coordinator, action: #selector(Coordinator.panned(_:)))
        view.onLaidOut = nil
        view.pending = nil
        guard coordinator.isFullyRecoloured else { return }
        ParkedReaderViews.park(
            view,
            for: coordinator.coloured,
            paintedRanges: coordinator.paintedRangesSnapshot,
            paintedPassages: coordinator.paintedPassagesSnapshot,
            palette: coordinator.palette,
            lastAnchor: coordinator.model.anchor,
            lastOffsetY: view.contentOffset.y,
            lastWidth: view.bounds.width
        )
    }

    func updateUIView(_ view: ColumnTextView, context: Context) {
        context.coordinator.model = model
        context.coordinator.isTabActive = isActive
        context.coordinator.controls = controls
        view.tabHidden = !isActive
        view.footerClearance = PhoneTabDock.readingClearance + (model.narration.state == .idle ? 0 : ListeningBar.height)
        if palette != context.coordinator.palette { context.coordinator.repaper(palette) }
        if model.rendered.text !== context.coordinator.coloured { context.coordinator.recolour() }
        context.coordinator.repaint()
        view.barsHidden = model.chromeHidden
        if isActive, model.ready { context.coordinator.updateCue(in: view) }
        if let jump = model.jump {
            let motion = model.motion
            model.jump = nil
            model.motion = .instant
            context.coordinator.move(to: jump, motion)
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var model: ReaderModel
        var palette: Palette
        /// The text whose colours the text view has. A new paper's text can come an update after
        /// its paper, so each is taken as it comes.
        var coloured: NSAttributedString
        weak var view: ColumnTextView?
        let spoken = SpokenCue(frame: .zero)
        private var highlighted: IndexSet?
        private var painted: [NSRange] = [] {
            didSet { highlighted = nil }
        }
        private var paintedPassages: [Passage] = []
        var controls = ReaderControls.automatic
        private var fingerY: CGFloat?
        private var intent = ScrollIntent()
        private var lastPreparedCharacter = -10_000
        /// A chapter jump gliding or dipping out and in, until it settles or a finger stops it.
        private var dip: UIViewPropertyAnimator?
        private var recolourGeneration: UInt64 = 0
        private var recolourTask: Task<Void, Never>?
        private var sweep = PaperSweep()
        var isTabActive = true

        init(model: ReaderModel, palette: Palette) {
            self.model = model
            self.palette = palette
            coloured = model.rendered.text
        }

        var isFullyRecoloured: Bool { sweep.isEmpty }

        func cancelPendingRecolour() {
            recolourGeneration += 1
            recolourTask?.cancel()
            recolourTask = nil
        }

        var paintedRangesSnapshot: [NSRange] { painted }
        var paintedPassagesSnapshot: [Passage] { paintedPassages }

        func updateCue(in view: ColumnTextView) {
            let voice = model.narration
            guard let box = spoken.show(voice.cue, on: view, color: palette.link),
                  voice.follows, !view.isDragging, !view.layingOutPlace else { return }
            let above = view.adjustedContentInset.top + ColumnTextView.top
            let below = view.adjustedContentInset.bottom + view.footerClearance
            guard let y = SpokenCue.scrollTarget(for: box, top: view.bounds.minY + above,
                                                 height: view.bounds.height - above - below) else { return }
            let first = -view.adjustedContentInset.top
            let last = max(first, view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom)
            view.setContentOffset(CGPoint(x: 0, y: min(max(y - above, first), last)), animated: false)
        }

        /// Paints the highlights when they change. It runs on every update, so it compares the
        /// passages before it maps any of them into the text.
        func repaint() {
            guard model.highlights != paintedPassages, let view else { return }
            let ranges = model.highlightRanges
            Layout.paint(view.textStorage, base: model.rendered.text, from: painted, to: ranges, color: palette.highlight)
            painted = ranges
            paintedPassages = model.highlights
        }

        /// Re-syncs highlight tracking when reusing a parked `ColumnTextView` in O(1) when unchanged.
        func syncHighlightsAfterReuse(paintedRanges: [NSRange], paintedPassages: [Passage], previousPalette: Palette) {
            painted = paintedRanges
            self.paintedPassages = paintedPassages
            if previousPalette != palette {
                unpaint()
            }
            repaint()
        }

        /// Puts the text on a new paper.
        func repaper(_ palette: Palette) {
            self.palette = palette
            guard let view else { return }
            view.backgroundColor = palette.ground
            view.tintColor = palette.link
            view.placeCap()
            if model.rendered.text === coloured { unpaint() }
        }

        private func recolour(_ range: NSRange, in view: ColumnTextView) {
            let marks = highlighted ?? Layout.highlightIndices(painted)
            highlighted = marks
            Layout.recolour(view.textStorage, to: coloured, in: range, highlights: (marks, palette.highlight))
        }

        /// Gives the visible page its new colours at once (in under a millisecond) so the radial
        /// wash starts without hitching, then sweeps off-screen chapters in small idle slices after
        /// the wash finishes.
        func recolour() {
            coloured = model.rendered.text
            guard let view else { return }
            cancelPendingRecolour()
            let generation = recolourGeneration
            let held = Held(in: view)
            let total = min(coloured.length, view.textStorage.length)
            let center = held?.anchor.character ?? model.anchor?.character ?? 0
            let start = max(0, center - 6_000)
            let end = min(total, center + 10_000)
            let visible = NSRange(location: start, length: max(0, end - start))
            sweep = PaperSweep(length: total, visible: visible)
            recolour(visible, in: view)
            if let layout = view.textLayoutManager {
                Layout.relayOut(NSRange(location: start, length: max(0, min(end, center + 4_000) - start)), in: layout)
            }
            view.setNeedsLayout()
            view.layoutIfNeeded()
            held?.restore(in: view)
            DispatchQueue.main.async { [weak view] in if let view { held?.restore(in: view) } }

            guard !sweep.isEmpty else { return }
            // The text after the page first, where the reader is heading, then the text before it.
            // Never on a hidden tab, mid-jump or under a finger, so it never takes a scrolling frame.
            recolourTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(800))
                while let self, self.recolourGeneration == generation, !Task.isCancelled {
                    guard let view = self.view else { break }
                    if !self.isTabActive || view.isTracking || view.isDragging || view.isDecelerating || self.dip?.isRunning == true {
                        try? await Task.sleep(for: .milliseconds(120))
                        continue
                    }
                    let page = self.model.anchor?.character ?? center
                    guard let chunk = self.sweep.next(around: page) else { break }
                    // A jump may have put a previously unread gap above the page.
                    let above = chunk.location < page
                    let held = above ? Held(in: view) : nil
                    self.recolour(chunk, in: view)
                    if above {
                        if let layout = view.textLayoutManager { Layout.relayOut(chunk, in: layout) }
                        view.setNeedsLayout()
                        view.layoutIfNeeded()
                        held?.restore(in: view)
                    }
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
        }

        /// The line near the top of the screen and where it stands on it, to put back after a
        /// recolour lays the text out again.
        private struct Held {
            let anchor: ReaderModel.Anchor
            let screen: CGFloat

            init?(in view: ColumnTextView) {
                guard let layout = view.textLayoutManager else { return nil }
                let offset = view.contentOffset.y
                guard let anchor = Layout.anchor(at: offset + view.adjustedContentInset.top + 80, in: layout),
                      let top = Layout.fastTop(of: anchor, in: layout) else { return nil }
                self.anchor = anchor
                screen = top - offset
            }

            func restore(in view: ColumnTextView) {
                guard !view.isTracking, !view.isDragging, !view.isDecelerating,
                      let layout = view.textLayoutManager,
                      let now = Layout.fastTop(of: anchor, in: layout) else { return }
                let drift = (now - view.contentOffset.y) - screen
                if abs(drift) > 0.05 && abs(drift) < 60 {
                    view.contentOffset.y += drift
                }
            }
        }

        /// Recolours any un-swept text approaching `character` before it scrolls or jumps on screen.
        private func ensureRecoloured(around character: Int) {
            guard !isFullyRecoloured, let view else { return }
            for range in sweep.approaching(character) {
                recolour(range, in: view)
                if range.location < (model.anchor?.character ?? character), let layout = view.textLayoutManager {
                    Layout.relayOut(range, in: layout)
                }
            }
        }

        /// Takes the highlights off, for `repaint` to put back in the paper's colour.
        private func unpaint() {
            guard let view else { return }
            Layout.paint(view.textStorage, base: model.rendered.text, from: painted, to: [], color: palette.highlight)
            painted = []
            paintedPassages = []
        }

        /// Stops any in-flight chapter jump at its live on-screen position so touching or starting
        /// another jump never snaps to the old target.
        private func stopDip(restoreAlpha: Bool = false) {
            guard let dip, let view else { self.dip = nil; return }
            if dip.isRunning {
                let presentation = view.layer.presentation()
                let liveY = presentation?.bounds.origin.y ?? view.contentOffset.y
                let liveTransform = presentation?.affineTransform() ?? view.transform
                let liveAlpha = CGFloat(presentation?.opacity ?? Float(view.alpha))
                dip.stopAnimation(true)
                view.contentOffset.y = liveY
                view.transform = liveTransform
                view.alpha = liveAlpha
            }
            self.dip = nil
            if restoreAlpha, (view.alpha < 1 || view.transform != .identity) {
                let restore = UIViewPropertyAnimator(InklingMotion.touchSpring)
                restore.addAnimations {
                    view.alpha = 1
                    view.transform = .identity
                }
                restore.startAnimation()
                self.dip = restore
            }
        }

        /// A finger on the text takes it from wherever a jump has got to.
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            if model.narration.state != .idle { model.narration.follows = false }
            model.touches += 1
            (scrollView as? ColumnTextView)?.forgetGoal()
            stopDip(restoreAlpha: true)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            view?.placeCap()
            if model.ready { report() }
        }

        /// Brings the title into the bar over the last of the headline's way out under it.
        private func head(_ y: CGFloat, in layout: NSTextLayoutManager, inset: CGFloat) {
            guard model.item.kind == .article, let fragment = layout.textLayoutFragment(for: layout.documentRange.location) else { return }
            let headed = min(1, max(0, (y + 8 - fragment.layoutFragmentFrame.maxY - inset) / 22))
            if model.headed != headed { model.headed = headed }
        }

        /// Follow the scroll view's own gesture. Scroll callbacks can arrive
        /// late or stop altogether when the page reaches an edge.
        @objc func panned(_ pan: UIPanGestureRecognizer) {
            guard let view, controls == .automatic, isTabActive,
                  pan.numberOfTouches == 1, pan.state == .began || pan.state == .changed,
                  view.contentSize.height + view.adjustedContentInset.top
                    + view.adjustedContentInset.bottom > view.bounds.height else {
                fingerY = nil
                return
            }
            let y = pan.location(in: view.window).y
            if pan.state == .began {
                // Include movement already delivered with the first event.
                // Then use positions, since UIKit can reset the translation.
                fingerY = y - pan.translation(in: view.window).y
                intent = ScrollIntent()
            }
            let previous = fingerY
            fingerY = y
            guard let previous else { return }
            let top = view.contentOffset.y + view.adjustedContentInset.top
            if top <= 0 && !model.chromeHidden { return }
            let hidden = intent.hidden(after: previous - y, currently: model.chromeHidden)
            if hidden != model.chromeHidden { show(!hidden) }
        }

        /// A tap on the text, with nothing selected, brings the bars back or puts them away. A tap
        /// on "Next: …" only follows it.
        @objc func tapped(_ tap: UITapGestureRecognizer) {
            model.touches += 1
            guard let view, view.selectedRange.length == 0 else { return }
            let point = tap.location(in: view)
            if let position = view.closestPosition(to: point) {
                let at = view.offset(from: view.beginningOfDocument, to: position)
                let storage = view.textStorage
                // UIKit owns exact hits, selection and long presses. Give the
                // small superscripts the rest of a 44-point target on a tap.
                if [at, at - 1].contains(where: { $0 >= 0 && $0 < storage.length && storage.attribute(.link, at: $0, effectiveRange: nil) != nil }) { return }
                if let note = nearbyNote(at: point, offset: at, in: view) {
                    model.follow(note, label: "")
                    return
                }
            }
            if controls != .visible { show(model.chromeHidden) }
        }

        private func nearbyNote(at point: CGPoint, offset: Int, in view: UITextView) -> URL? {
            let storage = view.textStorage
            let start = max(0, offset - 96)
            let range = NSRange(location: start, length: min(storage.length, offset + 96) - start)
            var nearest: URL?
            var distance = CGFloat.infinity
            storage.enumerateAttribute(.link, in: range) { value, span, _ in
                guard let url = value as? URL, url.scheme == "inkling-note",
                      let from = view.position(from: view.beginningOfDocument, offset: span.location),
                      let to = view.position(from: from, offset: span.length),
                      let text = view.textRange(from: from, to: to) else { return }
                let box = view.firstRect(for: text)
                let dx = abs(point.x - box.midX), dy = abs(point.y - box.midY)
                guard dx <= 22, dy <= 22, dx * dx + dy * dy < distance else { return }
                nearest = url
                distance = dx * dx + dy * dy
            }
            return nearest
        }

        /// Moves the text so `character`'s line sits at the top of the column.
        func move(to character: Int, _ motion: ReaderModel.Motion) {
            guard let view else { return }
            ensureRecoloured(around: character)
            let anchor = ReaderModel.Anchor(character: character, within: 0)
            guard motion != .instant, view.bounds.width > 0 else {
                view.pending = anchor
                view.setNeedsLayout()
                return
            }
            stopDip(restoreAlpha: true)
            let still = UIAccessibility.isReduceMotionEnabled
            guard motion == .glide, !still else {
                // The text stays on screen, and under the finger, while a far place is laid out: a
                // drag or another jump drops this one where the reader is. Only once the place is
                // ready does the text dip out and come back in there.
                view.layOut(to: anchor) { [weak self] y in
                    guard let self else { return }
                    self.stopDip()
                    let out = UIViewPropertyAnimator(duration: InklingMotion.touchSpring.duration, curve: .linear) { view.alpha = 0 }
                    out.addCompletion { [weak self] position in
                        guard position == .end else { return }
                        self?.dipIn(view, at: y, still: still)
                    }
                    out.startAnimation()
                    self.dip = out
                }
                return
            }
            view.layOut(to: anchor) { [weak self] y in
                guard let self else { return }
                guard abs(y - view.contentOffset.y) < view.bounds.height * 2 else { return self.move(to: character, .fade) }
                self.stopDip()
                let glide = UIViewPropertyAnimator(InklingMotion.placeSpring)
                glide.addAnimations {
                    view.alpha = 1
                    view.transform = .identity
                    view.contentOffset.y = y
                }
                glide.startAnimation()
                self.dip = glide
            }
        }

        /// Puts the text at `y` while it is out of sight, then brings it in rising from the side the
        /// place is on, with a GPU transform rather than scrolling frame by frame.
        private func dipIn(_ view: ColumnTextView, at y: CGFloat, still: Bool) {
            let rise: CGFloat = still ? 0 : (y >= view.contentOffset.y ? 12 : -12)
            view.contentOffset.y = y
            view.transform = rise == 0 ? .identity : CGAffineTransform(translationX: 0, y: rise)
            let into = UIViewPropertyAnimator(InklingMotion.touchSpring)
            into.addAnimations {
                view.alpha = 1
                view.transform = .identity
            }
            into.startAnimation()
            dip = into
        }

        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content else { return defaultAction }
            let label = textView.textStorage.attributedSubstring(from: textItem.range).string
            return UIAction { [weak self] _ in self?.model.follow(url, label: label) }
        }

        func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
            if case .link(let url) = textItem.content, SharedArticle(url.absoluteString) == nil { return nil }
            return UITextItem.MenuConfiguration(menu: defaultMenu)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            if model.selection.length == 0 && textView.selectedRange.length > 0 { model.touches += 1 }
            model.selection = textView.selectedRange
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other !== view?.panGestureRecognizer
        }

        /// The bars go on a spring, so reading back halfway turns them round from where they are.
        /// Reduce Motion puts them away and back without sliding.
        private func show(_ shown: Bool) {
            guard model.chromeHidden == shown else { return }
            withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : InklingMotion.place) { model.chromeHidden = !shown }
        }

        /// Reports the place from the line at the top of the column, below the inset kept above it.
        func report() {
            guard let view, let layout = view.textLayoutManager, view.pending == nil,
                  !view.layingOutPlace, view.bounds.width > 0 else { return }
            let y = view.contentOffset.y + view.adjustedContentInset.top
            head(y, in: layout, inset: view.textContainerInset.top)
            let atEnd = view.contentOffset.y + view.bounds.height >= view.contentSize.height - 2
            if let anchor = Layout.anchor(at: y, in: layout) {
                model.scrolled(to: anchor, atEnd: atEnd && view.contentOffset.y > 0)
                ensureRecoloured(around: anchor.character)
                if abs(anchor.character - lastPreparedCharacter) >= 1_500 {
                    lastPreparedCharacter = anchor.character
                    model.rendered.preparePictures(around: anchor.character)
                }
            }
        }

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            let action: UIAction
            if let passage = model.highlight(covering: range) {
                action = UIAction(title: "Remove Highlight", image: UIImage(systemName: "highlighter")) { [weak self] _ in
                    self?.model.remove(passage)
                    self?.repaint()
                    textView.selectedTextRange = nil
                }
            } else {
                action = UIAction(title: "Highlight", image: UIImage(systemName: "highlighter")) { [weak self] _ in
                    self?.model.highlight(range)
                    self?.repaint()
                    textView.selectedTextRange = nil
                }
            }
            let explain = UIAction(title: "Explain", image: UIImage(systemName: "lightbulb")) { [weak self] _ in
                self?.model.ask(about: range, explain: true)
                textView.selectedTextRange = nil
            }
            let ask = UIAction(title: "Ask", image: UIImage(systemName: "text.bubble")) { [weak self] _ in
                self?.model.ask(about: range, explain: false)
                textView.selectedTextRange = nil
            }
            let listen = UIAction(title: "Listen", image: UIImage(systemName: "headphones")) { [weak self] _ in
                self?.model.listen(from: range)
                textView.selectedTextRange = nil
            }
            return UIMenu(children: [action, explain, ask, listen] + suggestedActions)
        }
    }
}

/// A text view that keeps its text in a centred column no wider than the look's page width.
final class ColumnTextView: UITextView {
    var column: CGFloat = 700
    /// Keep this stable through immersion so hiding the bars never moves the last line.
    var footerClearance: CGFloat = 0 {
        didSet { if footerClearance != oldValue { setNeedsLayout() } }
    }
    var pending: ReaderModel.Anchor?
    var onLaidOut: (() -> Void)?
    /// The text from its start to here is laid out, not estimated.
    private var laidOut = 0
    private var goal: (anchor: ReaderModel.Anchor, then: (CGFloat) -> Void)?
    var layingOutPlace: Bool { goal != nil }
    private var laying: CADisplayLink?
    /// The reader's tab is hidden, so a place still being laid out waits for it to show. Hidden
    /// rather than active, so the zeroed value `init(usingTextLayoutManager:)` leaves is right.
    var tabHidden = false {
        didSet {
            guard tabHidden != oldValue, goal != nil else { return }
            startLaying()
        }
    }
    /// Paper over the text where it runs on under the bars, so it reads only below them. Made on
    /// first use: `init(usingTextLayoutManager:)` doesn't run Swift's property initialisers.
    private var cap: UIView?
    private var bottomFade: CAGradientLayer?
    private var chromeTap: UITapGestureRecognizer?

    func attachTap(target: Any, action: Selector, delegate: any UIGestureRecognizerDelegate) {
        detachTap()
        let tap = UITapGestureRecognizer(target: target, action: action)
        // A short scroll, even a pull against the top, is never a page tap.
        tap.require(toFail: panGestureRecognizer)
        tap.delegate = delegate
        addGestureRecognizer(tap)
        chromeTap = tap
    }

    func detachTap() {
        if let chromeTap {
            removeGestureRecognizer(chromeTap)
            self.chromeTap = nil
        }
    }

    func isLaidOut(through character: Int) -> Bool {
        laidOut >= min(character + 6_000, textStorage.length)
    }

    /// SwiftUI sets the same frame again each time the bars come or go, and UITextView answers any
    /// frame it is given by putting back the offset last set in code, a chapter's place, under
    /// the reader's finger.
    override var frame: CGRect {
        get { super.frame }
        set {
            guard newValue != super.frame else { return }
            super.frame = newValue
        }
    }

    /// The room above the text, and at each side of a column `column` wide.
    static let top: CGFloat = 16
    static func side(of column: CGFloat, in width: CGFloat) -> CGFloat {
        max(CGFloat(ReaderMargin.narrow.rawValue), ((width - column) / 2).rounded())
    }

    override func layoutSubviews() {
        let side = Self.side(of: column, in: bounds.width)
        let inset = UIEdgeInsets(top: Self.top, left: side, bottom: footerClearance + 12, right: side)
        if textContainerInset != inset { textContainerInset = inset }
        // The text fills the screen under the bars and keeps the most room they have asked for, so
        // the bars going away as the reader reads on never move the text.
        let bars = UIEdgeInsets(top: max(contentInset.top, safeAreaInsets.top), left: 0, bottom: max(contentInset.bottom, safeAreaInsets.bottom), right: 0)
        if bars != contentInset {
            let atTop = contentOffset.y <= -contentInset.top + 0.5
            contentInset = bars
            verticalScrollIndicatorInsets = bars
            if atTop { contentOffset.y = -bars.top }
        }
        super.layoutSubviews()
        placeCap()
        guard let anchor = pending, bounds.width > 0 else { return }
        pending = nil
        if anchor.character == 0 && anchor.within == 0 {
            contentOffset.y = -adjustedContentInset.top
            alpha = 1
            onLaidOut?()
            return
        }
        alpha = 0
        layOut(to: anchor) { [weak self] y in
            guard let self else { return }
            contentOffset.y = y
            UIView.animate(withDuration: InklingMotion.touchSpring.duration, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { self.alpha = 1 }
            onLaidOut?()
        }
    }

    /// Whether the bars are away, so the text reads up to the status bar.
    var barsHidden = false {
        didSet {
            guard barsHidden != oldValue else { return }
            UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : InklingMotion.placeSpring.duration, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { self.placeCap() }
        }
    }

    /// Keeps the paper over the text under the bars, as the text scrolls and the bars come and go.
    func placeCap() {
        let cap = cap ?? UIView()
        if cap.superview == nil {
            addSubview(cap)
            self.cap = cap
        }
        let top = barsHidden ? window?.safeAreaInsets.top ?? 0 : contentInset.top
        let paperChanged = cap.backgroundColor != backgroundColor
        cap.backgroundColor = backgroundColor
        // On up past the top, for when the text comes in rising and the cap with it.
        cap.frame = CGRect(x: 0, y: contentOffset.y - 40, width: bounds.width, height: top + 40)
        if subviews.last !== cap { bringSubviewToFront(cap) }

        // The text view extends to the glass even while the tab strip moves
        // away. Cover the home indicator without changing the scroll position.
        guard let paper = backgroundColor, let bottom = window?.safeAreaInsets.bottom else { return }
        let fade = bottomFade ?? CAGradientLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if fade.superlayer == nil {
            fade.zPosition = 1
            layer.addSublayer(fade)
            bottomFade = fade
        }
        let height = bottom + 18
        if fade.bounds.height != height || paperChanged {
            fade.colors = [paper.withAlphaComponent(0).cgColor, paper.cgColor, paper.cgColor]
            fade.locations = [0, NSNumber(value: Double(18 / height)), 1]
        }
        fade.frame = CGRect(x: 0, y: bounds.maxY - height, width: bounds.width, height: height)
        CATransaction.commit()
    }

    /// The offset that puts `anchor`'s line at the top of the column, with the inset above it
    /// kept, so the line clears the fade under the bars.
    /// Text already laid out past `anchor` is read as it stands, so a place restored or landed
    /// lays nothing out again.
    func offset(for anchor: ReaderModel.Anchor) -> CGFloat? {
        guard let layout = textLayoutManager else { return nil }
        let found = isLaidOut(through: anchor.character) ? Layout.fastTop(of: anchor, in: layout) : Layout.top(of: anchor, in: layout)
        guard let top = found else { return nil }
        let height = max(contentSize.height, layout.usageBoundsForTextContainer.height + textContainerInset.top + textContainerInset.bottom)
        let most = max(height - bounds.height + adjustedContentInset.bottom, -adjustedContentInset.top)
        return min(max(top - adjustedContentInset.top, -adjustedContentInset.top), most)
    }

    /// TextKit 2 lays out the text on screen and estimates the text before it. Where the text went
    /// straight to a place, the estimate turned real as the reader scrolled back and moved the text
    /// under the finger, and it put a page redrawn in a new look somewhere else. So the text is laid
    /// out from its start down past `anchor` first, a slice a frame so nothing stalls, and `then`
    /// gets the offset that puts the anchor's line at the top of the column. Text already laid out
    /// that far goes there now; anything else starts on the next frame, so the frame that put the
    /// text in the view, a push's first, lays none of it out.
    func layOut(to anchor: ReaderModel.Anchor, then: @escaping (CGFloat) -> Void) {
        goal = (anchor, then)
        if isLaidOut(through: anchor.character), layOutSlices() { return }
        startLaying()
    }

    private func startLaying() {
        if laying == nil {
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            laying = link
        }
        laying?.isPaused = window == nil || tabHidden
    }

    /// Off screen, on another tab, a place still being laid out waits rather than being dropped,
    /// and goes on when the reader is back, so the text never stays hidden.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard goal != nil else { return }
        startLaying()
    }

    /// A finger on the text wins over a place still being laid out.
    func forgetGoal() {
        goal = nil
        laying?.invalidate()
        laying = nil
    }

    @objc private func tick() {
        guard layOutSlices() else { return }
        laying?.invalidate()
        laying = nil
    }

    /// Lays out small slices for 4 ms of a frame, well inside it, and goes to the goal once it is
    /// laid out. True when nothing is left to lay out.
    private func layOutSlices() -> Bool {
        guard let goal, let layout = textLayoutManager else { return true }
        guard window != nil, !tabHidden else {
            laying?.isPaused = true
            return false
        }
        let document = layout.documentRange
        let target = min(goal.anchor.character + 6_000, textStorage.length)
        let start = CACurrentMediaTime()
        while laidOut < target {
            if CACurrentMediaTime() - start > 0.004 { return false }
            let end = min(laidOut + 2_000, target)
            if let from = layout.location(document.location, offsetBy: laidOut), let to = layout.location(document.location, offsetBy: end),
               let slice = NSTextRange(location: from, end: to) {
                layout.ensureLayout(for: slice)
            }
            laidOut = end
        }
        self.goal = nil
        if let y = offset(for: goal.anchor) { goal.then(y) }
        return true
    }
}
#else
struct ReaderText: NSViewRepresentable {
    let model: ReaderModel
    let palette: Palette
    let column: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(model: model, palette: palette) }

    func makeNSView(context: Context) -> NSScrollView {
        let text = ColumnTextView(usingTextLayoutManager: true)
        text.column = column
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = true
        text.backgroundColor = palette.ground
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.lineFragmentPadding = 0
        text.selectedTextAttributes = [.backgroundColor: palette.selection]
        text.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        text.textStorage?.setAttributedString(model.rendered.text)
        text.delegate = context.coordinator
        text.setAccessibilityIdentifier("reader")

        let scroll = NSScrollView()
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = palette.ground
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.wantsLayer = true
        context.coordinator.text = text
        context.coordinator.scroll = scroll
        context.coordinator.repaint()
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.touched), name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        text.pending = model.jump.map { ReaderModel.Anchor(character: $0, within: model.jumpWithin) }
        model.jump = nil
        model.snapshot = { [weak scroll] in
            guard let scroll, let bitmap = scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds) else { return nil }
            scroll.cacheDisplay(in: scroll.bounds, to: bitmap)
            let image = NSImage(size: scroll.bounds.size)
            image.addRepresentation(bitmap)
            return image
        }
        text.onLaidOut = { [weak coordinator = context.coordinator] in coordinator?.jump() }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.model = model
        if palette != context.coordinator.palette { context.coordinator.repaper(palette) }
        if model.rendered.text !== context.coordinator.coloured { context.coordinator.recolour() }
        context.coordinator.repaint()
        if let text = context.coordinator.text,
           let box = context.coordinator.spoken.show(model.narration.cue, on: text, color: palette.link), model.narration.follows {
            let clip = scroll.contentView
            let above = scroll.contentInsets.top + 24
            let height = clip.bounds.height - above - scroll.contentInsets.bottom - 64
            if let y = SpokenCue.scrollTarget(for: box, top: clip.bounds.minY + above, height: height) {
                clip.scroll(to: CGPoint(x: 0, y: max(-scroll.contentInsets.top, y - above)))
                scroll.reflectScrolledClipView(clip)
            }
        }
        if let jump = model.jump {
            let motion = model.motion
            context.coordinator.text?.pending = ReaderModel.Anchor(character: jump, within: 0)
            model.jump = nil
            model.motion = .instant
            context.coordinator.jump(motion)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var model: ReaderModel
        var palette: Palette
        /// The text whose colours the text view has. A new paper's text can come an update after
        /// its paper, so each is taken as it comes.
        var coloured: NSAttributedString
        weak var text: ColumnTextView?
        weak var scroll: NSScrollView?
        let spoken = SpokenCue(frame: .zero)
        private var painted: [NSRange] = []
        private var paintedPassages: [Passage] = []
        private var jumpToken = 0

        init(model: ReaderModel, palette: Palette) {
            self.model = model
            self.palette = palette
            coloured = model.rendered.text
        }

        /// Paints the highlights when they change. It runs on every update, so it compares the
        /// passages before it maps any of them into the text.
        func repaint() {
            guard model.highlights != paintedPassages, let storage = text?.textStorage else { return }
            let ranges = model.highlightRanges
            Layout.paint(storage, base: model.rendered.text, from: painted, to: ranges, color: palette.highlight)
            painted = ranges
            paintedPassages = model.highlights
        }

        /// Puts the text on a new paper.
        func repaper(_ palette: Palette) {
            self.palette = palette
            text?.backgroundColor = palette.ground
            scroll?.backgroundColor = palette.ground
            text?.selectedTextAttributes = [.backgroundColor: palette.selection]
            unpaint()
        }

        /// Gives the text its colours for the new paper where it stands.
        func recolour() {
            coloured = model.rendered.text
            guard let storage = text?.textStorage else { return }
            Layout.recolour(storage, to: coloured)
            unpaint()
        }

        /// Takes the highlights off, for `repaint` to put back in the paper's colour.
        private func unpaint() {
            guard let storage = text?.textStorage else { return }
            Layout.paint(storage, base: model.rendered.text, from: painted, to: [], color: palette.highlight)
            painted = []
            paintedPassages = []
        }

        /// Moves the text so the pending character's line sits at the top of the column, with the
        /// inset above it kept.
        func jump(_ motion: ReaderModel.Motion = .instant) {
            guard let text, let scroll, let anchor = text.pending, text.bounds.width > 0, let layout = text.textLayoutManager else { return }
            guard let top = Layout.top(of: anchor, in: layout) else { return }
            let needed = layout.usageBoundsForTextContainer.height + text.textContainerInset.height * 2
            if text.frame.height < needed {
                text.setFrameSize(NSSize(width: text.frame.width, height: needed))
            }
            let most = max(text.frame.height - scroll.contentView.bounds.height, -scroll.contentInsets.top)
            let y = min(max(top - scroll.contentInsets.top, -scroll.contentInsets.top), most)
            let clip = scroll.contentView
            let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let distance = y - clip.bounds.minY
            jumpToken += 1
            let token = jumpToken
            let settle: @MainActor () -> Void = { scroll.reflectScrolledClipView(clip) }
            text.pending = nil
            switch motion {
            case .instant:
                scroll.alphaValue = 1
                clip.scroll(to: NSPoint(x: 0, y: y))
                settle()
                scrolled()
                model.ready = true
            case .glide where !still && abs(distance) < clip.bounds.height * 2:
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.24
                    context.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
                    clip.animator().setBoundsOrigin(NSPoint(x: 0, y: y))
                } completionHandler: { MainActor.assumeIsolated { settle() } }
            case .glide, .fade:
                let rise: CGFloat = still ? 0 : (distance >= 0 ? 14 : -14)
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.08
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    scroll.animator().alphaValue = 0
                } completionHandler: { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.jumpToken == token else { return }
                        clip.scroll(to: NSPoint(x: 0, y: y - rise))
                        settle()
                        NSAnimationContext.runAnimationGroup { context in
                            context.duration = still ? 0.12 : 0.16
                            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
                            scroll.animator().alphaValue = 1
                            clip.animator().setBoundsOrigin(NSPoint(x: 0, y: y))
                        } completionHandler: { MainActor.assumeIsolated { settle() } }
                    }
                }
            }
        }

        /// Reports the place from the line at the top of the column, below the inset kept above it.
        @objc func scrolled() {
            guard let text, let scroll, text.pending == nil, let layout = text.textLayoutManager else { return }
            let visible = scroll.contentView.bounds
            let y = visible.minY + scroll.contentInsets.top
            let atEnd = visible.maxY >= text.frame.height - 2 && visible.minY > 0
            if let anchor = Layout.anchor(at: y, in: layout) {
                model.scrolled(to: anchor, atEnd: atEnd)
                model.rendered.preparePictures(around: anchor.character)
            }
        }

        /// A scroll by hand hurries a paper still spreading, which shows the text as it was.
        @objc func touched() {
            if model.narration.state != .idle { model.narration.follows = false }
            model.touches += 1
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = link as? URL else { return true }
            if let chapter = Renderer.chapter(of: url) {
                model.go(toChapter: chapter, .glide)
            } else if url == Renderer.done {
                model.done?()
            }
            return true
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            model.selection = text?.selectedRange() ?? NSRange()
        }

        func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
            let range = view.selectedRange()
            guard range.length > 0 else { return menu }
            let covering = model.highlight(covering: range)
            let item = NSMenuItem(title: covering == nil ? "Highlight" : "Remove Highlight", action: #selector(toggle), keyEquivalent: "")
            item.image = NSImage(systemSymbolName: "highlighter", accessibilityDescription: nil)
            item.target = self
            menu.insertItem(item, at: 0)
            let listen = NSMenuItem(title: "Listen from here", action: #selector(listenHere), keyEquivalent: "")
            listen.image = NSImage(systemSymbolName: "headphones", accessibilityDescription: nil)
            listen.target = self
            menu.insertItem(listen, at: 1)
            menu.insertItem(.separator(), at: 2)
            return menu
        }

        @objc func listenHere() {
            model.listen()
        }

        @objc func toggle() {
            model.toggleHighlight()
            repaint()
        }
    }
}

/// A text view that keeps its text in a centred column no wider than the look's page width.
final class ColumnTextView: NSTextView {
    var column: CGFloat = 700
    var pending: ReaderModel.Anchor?
    var onLaidOut: (() -> Void)?

    /// The column starts at the inset. AppKit otherwise keeps an origin it worked out before a long
    /// text's first layout, which shifts every line right of the column.
    override var textContainerOrigin: NSPoint {
        NSPoint(x: textContainerInset.width, y: textContainerInset.height)
    }

    override func setFrameSize(_ size: NSSize) {
        let side = max(56, ((size.width - column) / 2).rounded())
        let inset = NSSize(width: side, height: 40)
        if textContainerInset != inset { textContainerInset = inset }
        // A delayed size estimate for the first viewport can arrive after a jump.
        // Never crop lines TextKit has already laid out at this width.
        var size = size
        if size.width == frame.width, size.height < frame.height, let layout = textLayoutManager {
            size.height = max(size.height, layout.usageBoundsForTextContainer.height + inset.height * 2)
        }
        super.setFrameSize(size)
        if pending != nil, size.width > 0 {
            DispatchQueue.main.async { [weak self] in self?.onLaidOut?() }
        }
    }
}
#endif
