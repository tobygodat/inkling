#if os(iOS)
import SwiftUI
import UIKit

/// One tab: its lists' stack, with the page opened from it above. The lists push and pop as UIKit
/// does; the page comes and goes with `PageTravel`'s number, so a finger can hold it anywhere and
/// the path only changes once the finger has let go past halfway.
struct PageStage: UIViewControllerRepresentable {
    let slot: TabSlot
    let shelf: Shelf
    let navigator: Navigator
    let path: [PhoneRoute]
    /// The lists' own Light or Dark, and the page's, which its paper decides.
    let listScheme: ColorScheme
    let pageScheme: ColorScheme
    let ground: PlatformColor

    func makeUIViewController(context: Context) -> PageStageController {
        let stage = PageStageController(slot: slot, shelf: shelf, navigator: navigator)
        stage.update(self)
        return stage
    }

    func updateUIViewController(_ stage: PageStageController, context: Context) {
        stage.update(self)
    }
}

/// The pages above the lists. The first is a stack's root, so a page opened from a page still
/// pushes and swipes back as UIKit does.
@Observable
final class PageRoutes {
    let first: PhoneRoute
    var rest: [PhoneRoute]
    /// The title of the list they go back to.
    let back: String
    /// Where the first has the title that opened it.
    let end = PageEnd()

    init(_ routes: ArraySlice<PhoneRoute>, back: String) {
        self.back = back
        first = routes[routes.startIndex]
        rest = Array(routes.dropFirst())
    }

    var all: [PhoneRoute] { [first] + rest }
}

/// The bar's way back from the page directly above the lists.
struct PageBack: ToolbarContent {
    @Environment(Navigator.self) private var navigator
    @Environment(\.phoneSlot) private var slot
    @Environment(\.pageBack) private var back

    var body: some ToolbarContent {
        if let back {
            ToolbarItem(placement: .topBarLeading) {
                Button(back, systemImage: "chevron.backward") {
                    navigator.setPath(navigator.lists(for: slot), for: slot)
                }
                .accessibilityIdentifier("BackButton")
            }
            ToolbarSpacer(.fixed, placement: .topBarLeading)
        }
    }
}

final class PageStageController: UIViewController, UIGestureRecognizerDelegate {
    private typealias ListHost = UIHostingController<ListRoot>

    private final class PageHost: UIHostingController<PageRoot> {
        let routes: PageRoutes
        /// Its text has stood at its place once. Laid out again after that, it changes where it is.
        var arrived = false

        init(_ routes: PageRoutes, root: PageRoot) {
            self.routes = routes
            super.init(rootView: root)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    }

    private let slot: TabSlot
    private let shelf: Shelf
    private let navigator: Navigator
    private let list: ListHost
    private var page: PageHost?
    /// The list's paper, over both.
    private let paper = UIView()
    private var pageScheme: ColorScheme = .light
    /// The tab's path still ends in a page. False while it closes, until it has gone.
    private var open = false
    private var dragging = false
    /// Whether the page was out when the travel last came to rest.
    private var stood = false
    private var grabbed: CGFloat = 1
    /// What carries the title while the page is on its way, or nil once it is known to crossfade.
    private var carrying: Carrying?

    private var travel: PageTravel { navigator.travel }

    init(slot: TabSlot, shelf: Shelf, navigator: Navigator) {
        self.slot = slot
        self.shelf = shelf
        self.navigator = navigator
        list = ListHost(rootView: ListRoot(slot: slot, shelf: shelf, navigator: navigator))
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        let stage = StageView()
        stage.under = { [weak self] in self?.touched }
        view = stage
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        attach(list, at: 0)
        paper.alpha = 0
        paper.isUserInteractionEnabled = false
        paper.frame = view.bounds
        paper.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(paper)
        let pan = BackPan(target: self, action: #selector(drag))
        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)
        travel.listen(self) { [weak self] slot, _ in
            guard let self, slot == self.slot else { return }
            self.follow()
        }
    }

    func update(_ stage: PageStage) {
        loadViewIfNeeded()
        list.view.backgroundColor = stage.ground
        paper.backgroundColor = stage.ground
        list.overrideUserInterfaceStyle = stage.listScheme == .dark ? .dark : .light
        pageScheme = stage.pageScheme
        page?.overrideUserInterfaceStyle = pageScheme == .dark ? .dark : .light
        show(stage.path.drop { !$0.isPage })
    }

    private var listTitle: String {
        let stack = list.children.lazy.compactMap { $0 as? UINavigationController }.first
        return stack?.topViewController?.navigationItem.title ?? "Back"
    }

    // MARK: Coming and going

    private func show(_ routes: ArraySlice<PhoneRoute>) {
        guard let first = routes.first else {
            if open { close() }
            return
        }
        if let page, page.routes.first == first {
            let rest = Array(routes.dropFirst())
            if page.routes.rest != rest { page.routes.rest = rest }
            if !open { reopen() }
            return
        }
        let old = page
        // A page opened at a passage didn't come from a row, even if its row is on screen.
        let cited = navigator.passage != nil
        let stack = PageRoutes(routes, back: listTitle)
        let arriving = PageHost(stack, root: PageRoot(routes: stack, slot: slot, shelf: shelf, navigator: navigator))
        settle()
        page = arriving
        arriving.overrideUserInterfaceStyle = pageScheme == .dark ? .dark : .light
        // Under the list, which hides it until it has gone.
        attach(arriving, at: old.flatMap { view.subviews.firstIndex(of: $0.view) }.map { $0 + 1 } ?? 0)
        stack.end.arrived = { [weak self, weak arriving] in
            if let self, let arriving, page === arriving { arrived() }
        }
        carrying = cited ? .nothing : nil
        if let old {
            if !list.view.isHidden {
                detach(old)
            } else {
                // One page for another where neither has a row: the new one fades in over the old.
                arriving.view.alpha = 0
                UIView.animate(withDuration: InklingMotion.placeSpring.duration, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                    arriving.view.alpha = 1
                } completion: { _ in
                    self.detach(old)
                    self.follow()
                }
                if travel[slot].page == 1 {
                    open = true
                    view.endEditing(true)
                    return
                }
            }
        }
        reopen()
    }

    private func reopen() {
        open = true
        view.endEditing(true)
        follow()
    }

    private func close() {
        open = false
        view.endEditing(true)
        follow()
    }

    /// The travel has stopped at one end or the other.
    private func land() {
        settle()
        guard let page else { return }
        if !open {
            detach(page)
            self.page = nil
        }
        if stood != open, navigator.isActiveSlot(slot) { UIAccessibility.post(notification: .screenChanged, argument: nil) }
        stood = open
    }

    /// The text came after the page did. It fades in below its headline, which already stands there.
    private func arrived() {
        guard let page, let text = page.routes.end.text else { return }
        // First what is on screen: laying out the headline before that changes the height the text
        // view thinks it has, and it scrolls to make up for it.
        text.textLayoutManager?.textViewportLayoutController.layoutViewport()
        if !page.arrived, travel[slot].page > 0.4 { Veil.clear(from: text, below: headline(in: text, of: nil)?.bottom) }
        page.arrived = true
        if carrying != nil { follow() }
    }

    private func attach(_ host: UIViewController, at depth: Int) {
        addChild(host)
        host.view.backgroundColor = paper.backgroundColor
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(host.view, at: depth)
        host.didMove(toParent: self)
    }

    private func detach(_ host: UIViewController) {
        host.willMove(toParent: nil)
        host.view.removeFromSuperview()
        host.removeFromParent()
    }

    /// Moves everything to where the travel is. The list goes under its own paper and the page comes
    /// out from under it. Fading either would show its layers through each other, since a view with
    /// glass in it isn't faded as one.
    private func follow() {
        let t = travel[slot].page
        guard let page else { return }
        let resting = !dragging && !travel.isMoving(slot) && t == (open ? 1 : 0)
        list.view.accessibilityElementsHidden = open
        page.view.accessibilityElementsHidden = !open
        let still = UIAccessibility.isReduceMotionEnabled
        if still {
            // Nothing travels: a finger dissolves one into the other and a tap does it by itself.
            if resting { dissolve() }
        } else if !resting {
            carry(t)
        }
        let gone: CGFloat = still ? 0.5 : 1 / 2.3
        list.view.isHidden = t >= gone
        navigator.setPage(out: t > (still ? 0.5 : 0.66), in: slot)
        paper.alpha = t < gone ? t / gone : max(0, 1 - (t - gone) / (still ? 0.5 : 0.45))
        if case .title(let carried) = carrying { carried.move(to: t) }
        if resting { land() }
    }

    /// What is on screen fades out over what comes next.
    private func dissolve() {
        guard let before = view.snapshotView(afterScreenUpdates: false) else { return }
        before.isUserInteractionEnabled = false
        view.addSubview(before)
        UIView.animate(withDuration: InklingMotion.reducedDuration, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            before.alpha = 0
        } completion: { _ in
            before.removeFromSuperview()
        }
    }

    // MARK: The title

    private enum Carrying {
        case nothing
        case title(CarriedTitle)
    }

    /// Finds the row the page came from and its title's place on the page, whichever is still
    /// missing. Without both, the two only crossfade.
    private func carry(_ t: CGFloat) {
        guard let page else { return }
        let end = page.routes.end
        if carrying == nil {
            if !open || t > 0.5 { list.view.layoutIfNeeded() }
            guard page.routes.rest.isEmpty, let row = row(for: page.routes.first) else { return carrying = .nothing }
            carrying = .title(CarriedTitle(row, on: view, travel: t))
        }
        guard case .title(let carried) = carrying else { return }
        guard carried.stands else { return settle(as: .nothing) }
        guard carried.wants(end) else { return }
        switch landing(of: carried.row.shot.text, on: end) {
        case .at(let place) where carried.reaches(t): carried.aim(at: place, on: end, travel: t)
        case .at, .nowhere: settle(as: .nothing)
        case .coming: break
        }
    }

    /// Puts the title back where it belongs: at once when it has got there, fading when it can't.
    private func settle(as next: Carrying? = nil) {
        if case .title(let carried) = carrying { carried.settle(fading: next != nil) }
        carrying = next
    }

    private func row(for route: PhoneRoute) -> TitleRow? {
        var views = [list.view as UIView]
        while let next = views.popLast() {
            guard let grid = next as? UICollectionView else {
                views += next.subviews
                continue
            }
            guard grid.window != nil else { continue }
            let frame = grid.convert(grid.bounds.inset(by: grid.safeAreaInsets), to: view)
            // The lists of the words not on show wait beside the screen.
            guard view.bounds.minX...view.bounds.maxX ~= frame.midX else { continue }
            // The bar's paper starts to fade the list 36 points above itself.
            let foot = max(frame.minY, frame.maxY - 36)
            for cell in grid.visibleCells {
                guard let title = cell.first(TitleView.self, where: { $0.route == route }), let shot = title.shot else { continue }
                let at = title.convert(title.bounds, to: view)
                guard at.intersection(frame).height > at.height * 0.4 else { continue }
                return TitleRow(title: title, shot: shot, cell: cell, grid: grid, shows: frame.minY...foot)
            }
        }
        return nil
    }

    private enum Landing {
        case at(TitlePlace)
        case coming
        case nowhere
    }

    /// Where the page has the title: its headline, or the bar once that has scrolled away.
    private func landing(of title: NSString, on end: PageEnd) -> Landing {
        guard let page else { return .nowhere }
        let text = end.text.flatMap { $0.stands ? $0 : nil }
        let bar = page.children.lazy.compactMap { $0 as? UINavigationController }.first?.navigationBar
        let top = text.map { $0.convert(CGPoint(x: 0, y: $0.bounds.minY), to: view).y + $0.adjustedContentInset.top } ?? page.view.safeAreaInsets.top
        let origin = { (of: UIView) -> () -> CGPoint? in
            { [weak of, weak stage = self.view] in
                guard let of, of.window != nil, let stage else { return nil }
                return of.convert(.zero, to: stage)
            }
        }
        if let text, let headline = headline(in: text, of: title) {
            let bottom = text.convert(CGPoint(x: 0, y: headline.bottom), to: view).y
            if bottom > top - 3 {
                return .at(TitlePlace(end: TitleEnd(shot: headline.shot, origin: origin(text), shows: top...max(top, text.foot(in: view))), view: nil, text: text, headline: headline.bottom, top: bottom))
            }
        }
        let everywhere = 0...max(0, view.bounds.height)
        if text == nil, let waiting = end.waiting, waiting.window != nil, let shot = waiting.shot {
            return .at(TitlePlace(end: TitleEnd(shot: shot, origin: origin(waiting), shows: everywhere), view: waiting, text: nil, headline: nil, top: waiting.convert(waiting.bounds, to: view).maxY))
        }
        if let running = end.running, let shot = running.shot, let bar, running.isDescendant(of: bar) {
            // A bar put away still has the title, which comes out from where it would be.
            let away = bar.isHidden || bar.convert(bar.bounds, to: view).maxY <= 0
            let from = running.convert(CGPoint.zero, to: bar), height = view.window?.safeAreaInsets.top ?? 0
            return .at(TitlePlace(end: TitleEnd(shot: shot, origin: away ? { CGPoint(x: from.x, y: from.y + height) } : origin(running), shows: away ? nil : everywhere),
                                  view: running, text: text, headline: nil, top: top))
        }
        return text == nil ? .coming : .nowhere
    }

    /// The text's first paragraph, if it is `title` or no title is asked for, and where it ends.
    private func headline(in text: UITextView, of title: NSString?) -> (shot: TitleShot, bottom: CGFloat)? {
        guard let manager = text.textLayoutManager else { return nil }
        let words = text.textStorage.mutableString
        let skipped = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "#"))
        let start = words.rangeOfCharacter(from: skipped.inverted).location
        guard start != NSNotFound else { return nil }
        let range = NSRange(location: start, length: words.paragraphRange(for: NSRange(location: start, length: 0)).upperBound - start)
        guard range.length < 600, title.map({ TitleFlight.matches($0, words.substring(with: range) as NSString) }) ?? true,
              let shot = TitleShot(manager, range: range, origin: CGPoint(x: text.textContainerInset.left, y: text.textContainerInset.top), scale: traitCollection.displayScale),
              let last = manager.lines(in: range).last else { return nil }
        return (shot, last.frame.maxY + text.textContainerInset.top)
    }

    // MARK: Touches

    /// The side a touch belongs to. In between, neither takes it, but the drag still can.
    private var touched: UIView? {
        guard let page else { return list.view }
        let t = travel[slot].page
        return t > 0.5 ? page.view : t < 0.4 ? list.view : nil
    }

    private var backwards: CGFloat { view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1 }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? BackPan, let page, page.routes.rest.isEmpty, presentedViewController == nil else { return false }
        let way = pan.translation(in: view).x * backwards
        // At rest only back is a way to go. On the move either way catches it.
        return travel[slot].page < 1 || way > 0 && !isRowScrolled(under: pan)
    }

    /// Whether the finger is on a row that has been scrolled along, which goes back to its start
    /// before the page does.
    private func isRowScrolled(under pan: BackPan) -> Bool {
        var at = pan.start.flatMap { view.hitTest($0, with: nil) }
        while let here = at, here !== view {
            if let row = here as? UIScrollView, row.contentSize.width > row.bounds.width + 1 {
                let start = backwards > 0 ? -row.adjustedContentInset.left : row.contentSize.width + row.adjustedContentInset.right - row.bounds.width
                if abs(row.contentOffset.x - start) > 1 { return true }
            }
            at = here.superview
        }
        return false
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UIPanGestureRecognizer
    }

    @objc private func drag(_ pan: BackPan) {
        let width = view.bounds.width * 0.92
        switch pan.state {
        case .began:
            dragging = true
            grabbed = travel[slot].page
            pan.setTranslation(.zero, in: view)
            travel.place(at: grabbed, in: slot)
            follow()
        case .changed:
            travel.place(at: grabbed - pan.translation(in: view).x * backwards / width, in: slot)
        case .ended, .cancelled, .failed:
            guard dragging, let page else { return }
            dragging = false
            let speed = pan.velocity(in: view).x * backwards
            let gone = (1 - travel[slot].page) * view.bounds.width + speed * 0.18
            let back = pan.state == .ended && gone > view.bounds.width * 0.42
            let lists = navigator.lists(for: slot)
            travel.go(toPage: !back, in: slot, velocity: -speed / width)
            navigator.setPath(back ? lists : lists + page.routes.all, for: slot)
            follow()
        default:
            break
        }
    }

    override func accessibilityPerformEscape() -> Bool {
        guard open else { return false }
        navigator.setPath(Array(navigator.path(for: slot).dropLast()), for: slot)
        return true
    }
}

/// Takes a touch itself when neither the list nor the page should have it, so the drag can still
/// catch the page in between.
private final class StageView: UIView {
    var under: () -> UIView? = { nil }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, bounds.contains(point) else { return nil }
        guard let under = under() else { return self }
        return under.hitTest(under.convert(point, from: self), with: event) ?? self
    }
}

/// A drag along the line, in either direction. It gives up as soon as the finger goes more up or
/// down than along, so scrolling waits for it no longer than it takes to tell them apart.
private final class BackPan: UIPanGestureRecognizer {
    private(set) var start: CGPoint?
    private var moved: TimeInterval = 0
    private var rested = false

    /// UIKit gives a finger that stopped and then let go the speed it had before it stopped.
    override func velocity(in view: UIView?) -> CGPoint {
        rested ? .zero : super.velocity(in: view)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if state == .possible, numberOfTouches > 1 { state = .failed }
        start = touches.first?.location(in: view)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible, let start, let now = touches.first?.location(in: view) {
            let along = abs(now.x - start.x), across = abs(now.y - start.y)
            if max(along, across) > 6, along < across * 1.3 {
                state = .failed
                return
            }
        }
        moved = event.timestamp
        super.touchesMoved(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        rested = event.timestamp - moved > 0.1
        super.touchesEnded(touches, with: event)
    }

    override func reset() {
        super.reset()
        start = nil
        rested = false
    }
}
#endif
