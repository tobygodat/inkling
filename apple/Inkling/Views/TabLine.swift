#if os(iOS)
import InklingCore
import SwiftUI
import UIKit

/// The app's one line, on the tab bar's hairline. It marks the tab you are in, stretches into how
/// much of an open page is read, shrinks away in a draft and runs edge to edge over Ask.
struct TabLine: UIViewRepresentable {
    static let height: CGFloat = 32

    /// Nil in the tab bar's preview, which opens no pages.
    let navigator: Navigator?
    let setting: Setting

    struct Setting: Equatable {
        var slots: [TabSlot]
        var slot: TabSlot
        /// Where a finger sliding along the tabs holds the mark, in the row of tabs.
        var finger: CGFloat?
        var asking = false
        var showsProgress = true
        var palette: Palette
        var inset: CGFloat
        var still: Bool
        var rightToLeft: Bool
    }

    func makeUIView(context: Context) -> TabLineView { TabLineView(navigator: navigator) }

    func updateUIView(_ view: TabLineView, context: Context) { view.show(setting) }
}

/// Moves its own layers, so following a page or a scroll runs no SwiftUI. A tap's motion plays on
/// the render server, where a tab that is slow to draw can't hold it up.
final class TabLineView: UIView {
    private struct Ink: Equatable {
        var left: CGFloat
        var right: CGFloat
        var color: UIColor
        /// How much of the wash under the mark shows.
        var wash: CGFloat
    }

    private enum Page { case reader, draft }

    private static let markWidth: CGFloat = 34
    private static let heldWidth: CGFloat = 40
    private static let washRadius: CGFloat = 31

    private let navigator: Navigator?
    private let hairline = CALayer()
    private let wash = CAGradientLayer()
    private let mark = CALayer()
    private var setting: TabLine.Setting?
    private var ink: Ink?
    /// What each tab has open. Kept here because the path is already empty on the way back.
    private var pages: [TabSlot: Page] = [:]
    private var travelled: [TabSlot: PageTravel.Position] = [:]

    init(navigator: Navigator?) {
        self.navigator = navigator
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        wash.type = .radial
        wash.startPoint = CGPoint(x: 0.5, y: 0)
        wash.endPoint = CGPoint(x: 1, y: 1)
        wash.bounds.size = CGSize(width: 2 * Self.washRadius, height: Self.washRadius)
        wash.anchorPoint = CGPoint(x: 0.5, y: 0)
        mark.bounds.size.height = 3
        mark.cornerRadius = mark.bounds.height / 2
        mark.anchorPoint = CGPoint(x: 0, y: 0)
        mark.position.y = -1
        for sublayer in [hairline, wash, mark] { layer.addSublayer(sublayer) }
        navigator?.travel.listen(self) { [weak self] slot, position in self?.follow(slot, position) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        quietly { hairline.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 0.5) }
        if let aim = aim() { place(aim) }
    }

    func show(_ new: TabLine.Setting) {
        let old = setting
        guard new != old else { return }
        setting = new
        if new.palette != old?.palette || new.rightToLeft != old?.rightToLeft {
            quietly {
                hairline.backgroundColor = new.palette.hairline.cgColor
                wash.colors = [new.palette.navigation.withAlphaComponent(0.065).cgColor, new.palette.navigation.withAlphaComponent(0).cgColor]
                layer.sublayerTransform = CATransform3DMakeScale(new.rightToLeft ? -1 : 1, 1, 1)
            }
        }
        for slot in new.slots { note(slot) }
        guard let old, let from = ink, let aim = aim() else { return setNeedsLayout() }
        if old.finger != nil && new.finger != nil && !new.still {
            place(aim)
        } else if new.asking != old.asking || (old.finger == nil && new.finger != nil) {
            glide(to: aim, left: InklingMotion.placeSpring, right: InklingMotion.placeSpring)
        } else {
            let right = aim.left + aim.right > from.left + from.right
            glide(to: aim, left: right ? InklingMotion.trailingSpring : InklingMotion.leadingSpring, right: right ? InklingMotion.leadingSpring : InklingMotion.trailingSpring)
        }
    }

    private func follow(_ slot: TabSlot, _ position: PageTravel.Position) {
        let before = travelled[slot] ?? PageTravel.Position()
        travelled[slot] = position
        note(slot)
        guard let setting, slot == setting.slot, setting.finger == nil, !setting.asking,
              let from = ink, let aim = aim() else { return }
        // A chapter chosen from Contents is a leap. Everything else is under a finger or a spring.
        if position.page == before.page ? abs(aim.right - from.right) > 40 : setting.still && abs(position.page - before.page) > 0.5 {
            glide(to: aim, left: InklingMotion.placeSpring, right: InklingMotion.placeSpring)
        } else {
            place(aim)
        }
    }

    private func note(_ slot: TabSlot) {
        guard let navigator else { return }
        switch navigator.path(for: slot).last {
        case .reader: pages[slot] = .reader
        case .document: pages[slot] = .draft
        default: if navigator.travel[slot].page == 0 { pages[slot] = nil }
        }
    }

    /// Where the line belongs now.
    private func aim() -> Ink? {
        guard let setting, bounds.width > 0, let index = setting.slots.firstIndex(of: setting.slot) else { return nil }
        let palette = setting.palette
        if setting.asking { return Ink(left: 0, right: bounds.width, color: palette.muted, wash: 0) }
        let row = TabRow(width: min(bounds.width, PhoneTabDock.maxWidth) - 2 * setting.inset, count: setting.slots.count)
        var middle = row.middle(index)
        var width = Self.markWidth
        if let finger = setting.finger, !setting.still {
            middle = row.held(finger)
            width = Self.heldWidth
        }
        middle += (bounds.width - row.width) / 2
        var ink = Ink(left: middle - width / 2, right: middle + width / 2, color: palette.navigation, wash: 1)
        guard setting.finger == nil, let page = pages[setting.slot], let position = navigator?.travel[setting.slot] else { return ink }
        let t = position.page
        switch page {
        case .reader where setting.showsProgress:
            // A sliver at the very start still says there is a page to read.
            ink.left *= 1 - t
            ink.right += (max(6, position.read * bounds.width) - ink.right) * t
            // Blue to amber passes through brick, and red is for diffs, so it switches midway.
            ink.color = Self.mix(palette.navigation, palette.progress, min(1, max(0, (t - 0.3) / 0.2)))
        case .reader:
            return ink
        case .draft:
            ink.left += (middle - ink.left) * t
            ink.right += (middle - ink.right) * t
        }
        ink.wash = 1 - t
        return ink
    }

    private func place(_ new: Ink) {
        guard new != ink else { return }
        ink = new
        quietly {
            mark.position.x = new.left
            mark.bounds.size.width = new.right - new.left
            mark.backgroundColor = new.color.cgColor
            wash.position.x = (new.left + new.right) / 2
            wash.opacity = Float(new.wash)
        }
    }

    /// The line is at `new` at once, and each edge brings what is left of its own way there. A
    /// second tap adds its own remainder to the first's, so turning round never jumps.
    private func glide(to new: Ink, left: Spring, right: Spring) {
        guard let old = ink, new != old else { return }
        let shown = mark.presentation()?.backgroundColor ?? old.color.cgColor
        place(new)
        if setting?.still == true { return layer.crossfade() }
        let l = old.left - new.left, r = old.right - new.right
        mark.settle(left: l, left, right: r, right)
        wash.settle("position.x", by: l / 2, left)
        wash.settle("position.x", by: r / 2, right)
        wash.settle("opacity", by: old.wash - new.wash, left)
        guard new.color != old.color else { return }
        let half = InklingMotion.touchSpring.duration / 2
        let turn = CABasicAnimation(keyPath: "backgroundColor")
        turn.fromValue = shown
        turn.beginTime = mark.convertTime(CACurrentMediaTime(), from: nil) + half
        turn.duration = half
        turn.fillMode = .backwards
        mark.add(turn, forKey: "color")
    }

    private func quietly(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    private static func mix(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        guard t > 0 else { return a }
        guard t < 1 else { return b }
        func channels(_ color: UIColor) -> SIMD4<Double> {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            return [red, green, blue, alpha]
        }
        let mixed = channels(a) * (1 - t) + channels(b) * t
        return UIColor(red: mixed.x, green: mixed.y, blue: mixed.z, alpha: mixed.w)
    }
}

extension CALayer {
    /// Plays the way to where this layer already is, from `distance` off. It is added to whatever
    /// is still playing, so turning round halfway never jumps, and stopping leaves nothing to undo.
    func settle(_ path: String, by distance: CGFloat, _ spring: Spring, key: String? = nil) {
        guard distance != 0 else { return }
        let move = CASpringAnimation(perceptualDuration: spring.duration, bounce: spring.bounce)
        move.keyPath = path
        move.fromValue = distance
        move.toValue = 0
        move.isAdditive = true
        move.duration = move.settlingDuration
        move.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        add(move, forKey: key)
    }

    /// The same for the two edges of a layer placed by its left one, each with a spring of its own.
    func settle(left: CGFloat, _ first: Spring, right: CGFloat, _ second: Spring) {
        settle("position.x", by: left, first)
        settle("bounds.size.width", by: -left, first)
        settle("bounds.size.width", by: right, second)
    }

    /// Reduce Motion's way to what this layer now shows.
    func crossfade() {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = InklingMotion.reducedDuration
        add(fade, forKey: "still")
    }
}

/// Tells the tab line how much of an open page is read. UIKit watches the model, so a scroll runs
/// no SwiftUI body.
struct ReadMark: UIViewRepresentable {
    let item: Item
    let model: ReaderModel?
    let slot: TabSlot
    let navigator: Navigator

    func makeUIView(context: Context) -> Watcher {
        let view = Watcher()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        return view
    }

    func updateUIView(_ view: Watcher, context: Context) {
        view.report = { [item, model, slot, navigator] in
            // The page under a citation's keeps its own place for when it is on top again.
            guard navigator.isTopReader(item.id, in: slot) else { return }
            navigator.travel.setRead(model?.progress ?? Double(item.progress), in: slot)
        }
        view.setNeedsUpdateProperties()
    }

    final class Watcher: UIView {
        var report: () -> Void = {}

        override func updateProperties() {
            super.updateProperties()
            report()
        }
    }
}

/// Which tabs' pages are all the way in. The bars fold away only over one of these, so a swipe
/// back brings them out as soon as it lifts the page.
@Observable
final class ArrivedPages {
    private(set) var slots: Set<TabSlot> = []

    init(_ travel: PageTravel) {
        travel.listen(self) { [weak self] slot, position in
            guard let self, slots.contains(slot) != (position.page > 0.98) else { return }
            slots.formSymmetricDifference([slot])
        }
    }
}

extension Navigator {
    /// The active tab shows an article, a book or a draft rather than a list.
    var onPage: Bool {
        switch activePath.last {
        case .reader, .document: true
        default: false
        }
    }
}

/// Moves a view sideways with an animation of its own. `offset` instead settles into the position of
/// what it moves, and takes on whatever else is animating that.
struct Shift: GeometryEffect {
    var animatableData: CGFloat

    init(x: CGFloat) { animatableData = x }

    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: animatableData, y: 0)) }
}
#endif
