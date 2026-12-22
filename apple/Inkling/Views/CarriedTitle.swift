#if os(iOS)
import UIKit

/// A row on screen, as its title leaves it.
struct TitleRow {
    let title: TitleView
    let shot: TitleShot
    let picture: RowPictureView?
    let cell: UICollectionViewCell
    let grid: UICollectionView
    /// The heights on the stage the list shows between before it fades above the prompt.
    let shows: ClosedRange<CGFloat>
}

/// Where a title lands on a page.
struct TitlePlace {
    let end: TitleEnd
    /// The view that draws it there, unless the text does.
    let view: TitleView?
    /// The text once it stands at its place, how far down it the headline goes when the title
    /// lands on that, and the height on the stage its reading starts at.
    let text: UITextView?
    let headline: CGFloat?
    let top: CGFloat
}

/// One way between a row and its page: the title and the thumbnail that travel it, the rows that
/// part for them and the page's text that waits until they have gone by. It all follows the one
/// number, and `settle` leaves the row and the page as it found them.
final class CarriedTitle {
    let row: TitleRow
    let flight: TitleFlight
    private let route: PhoneRoute?
    private let stage: UIView
    /// Where the travel was when it started: near the page, this is a way back.
    private let returns: Bool
    private var place: TitlePlace?
    private var end: PageEnd?
    private var veil: Veil?
    private var picture: PictureFlight?
    private var parted: [ObjectIdentifier: UICollectionReusableView] = [:]
    /// When the rows above, the row's own small print and the rows below have gone, and between
    /// which the page's text comes.
    private var gone = (above: CGFloat(0.25), own: CGFloat(0.25), below: CGFloat(0.43))
    private var text: ClosedRange<CGFloat> = 0.6...0.98

    init(_ row: TitleRow, on stage: UIView, travel: CGFloat) {
        self.row = row
        self.stage = stage
        route = row.title.route
        returns = travel > 0.5
        let title = row.title
        flight = TitleFlight(row: TitleEnd(shot: row.shot, origin: { [weak title, weak stage] in
            guard let title, title.window != nil, let stage else { return nil }
            return title.convert(.zero, to: stage)
        }, shows: row.shows), on: stage)
        flight.layer.zPosition = 2
        stage.layer.addSublayer(flight.layer)
        title.lifted = true
    }

    /// Whether the row is still there to come from or go to. A list keeps the cell of a row that has
    /// gone, in its window and all.
    var stands: Bool { row.grid.indexPath(for: row.cell) != nil && row.title.window != nil && row.title.route == route }

    /// Whether the title could still be aimed better: at nothing yet, at a headline whose text has
    /// come since, or at a view that has drawn it anew.
    func wants(_ end: PageEnd) -> Bool {
        guard let place else { return true }
        if place.text == nil, let text = end.text, text.stands { return true }
        guard let view = place.view else { return false }
        // A bar can be made twice before it is shown.
        if view.window == nil { return view !== end.waiting && view !== end.running && end.running?.window != nil }
        return view.shot?.lines.first?.image !== place.end.shot.lines.first?.image
    }

    /// Whether a place found now can still be reached without a jump.
    func reaches(_ travel: CGFloat) -> Bool { returns || place != nil || travel < 0.5 }

    func aim(at place: TitlePlace, on end: PageEnd, travel: CGFloat) {
        let started = returns ? 0 : travel
        if let old = self.place?.view, old !== place.view { old.lifted = false }
        flight.aim(at: place.end, from: started)
        self.place = place
        self.end = end
        place.view?.lifted = true
        if let text = place.text {
            if veil == nil { veil = Veil(over: text, headline: place.headline) }
            if picture == nil, started < 0.12 { carryPicture(to: text, from: started) }
        }
        time()
    }

    /// The thumbnail goes along if the same picture is on screen in the text.
    private func carryPicture(to text: UITextView, from: CGFloat) {
        guard let small = row.picture, let found = text.picture(at: small.path) else { return }
        let bottom = text.foot(in: stage)
        let top = place?.top ?? 0, frame = text.convert(found.frame, to: stage)
        guard frame.maxY > top + 10, frame.minY < bottom - 20 else { return }
        let flight = PictureFlight(row: small, text: text, frame: found.frame, image: found.image, shows: (row.shows, top...bottom), from: from)
        flight.layer.zPosition = 1
        stage.layer.addSublayer(flight.layer)
        picture = flight
    }

    /// Times what fades by when the title gets to it.
    private func time() {
        let far: CGFloat = 10_000
        let band = { (top: CGFloat, bottom: CGFloat) in CGRect(x: -far, y: top, width: 2 * far, height: max(0, bottom - top)) }
        let cell = row.cell.convert(row.cell.bounds, to: stage), title = row.title.convert(row.title.bounds, to: stage)
        let reached = { (band: CGRect, least: CGFloat, most: CGFloat) in min(most, max(least, self.flight.crosses(band)?.lowerBound ?? 1)) }
        gone = (reached(band(-far, cell.minY - 6), 0.12, 0.25), reached(band(title.maxY + 4, cell.maxY), 0.1, 0.25), reached(band(cell.maxY + 6, far), 0.12, 0.43))
        guard let place else { return }
        let clear = min(0.86, max(0.38, flight.crosses(band(place.top, far))?.upperBound ?? 0))
        text = clear...min(0.98, clear + 0.5)
    }

    func move(to t: CGFloat) {
        flight.move(to: t, in: stage)
        if let place, let end {
            // The minutes stand where the title sets off from, so they are out of its way at once.
            let flying = place.headline == nil && place.view !== end.waiting && t < (returns ? 1 : 0.9)
            if end.flying != flying { end.flying = flying }
        }
        picture?.move(to: t, in: stage)
        let whole = max(0.001, 1 - 2.3 * t)
        for view in row.grid.visibleCells + row.grid.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader).compactMap({ row.grid.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: $0) }) {
            parted[ObjectIdentifier(view)] = view
            let own = view === row.cell, above = view.center.y < row.cell.center.y
            let left = max(0, 1 - t / (own ? gone.own : above ? gone.above : gone.below))
            view.alpha = min(1, left / whole)
            view.transform = own ? .identity : CGAffineTransform(translationX: 0, y: t * (above ? -22 : 44))
        }
        veil?.show(min(1, max(0, (t - text.lowerBound) / (text.upperBound - text.lowerBound))), rise: 26 * (1 - t))
    }

    /// Hands the title back to the row and the page. `fading` lets it fade where it is, when what
    /// it was on its way to has gone.
    func settle(fading: Bool = false) {
        withoutActions {
            row.title.lifted = false
            place?.view?.lifted = false
            picture?.land()
            for view in parted.values {
                view.alpha = 1
                view.transform = .identity
            }
            veil?.lift()
            if !fading { flight.layer.removeFromSuperlayer() }
        }
        if let end, end.flying { end.flying = false }
        guard fading else { return }
        let layer = flight.layer
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        CATransaction.setCompletionBlock { layer.removeFromSuperlayer() }
        layer.opacity = 0
        CATransaction.commit()
    }
}

/// Keeps a page's text under its own paper while the title is on its way, and lifts it as the text
/// comes in.
final class Veil {
    private let text: UITextView
    private let headline: CGFloat?
    private let head: UIView?
    private let body: UIView

    /// `headline` is how far down the text the headline goes, if the title lands there.
    init(over text: UITextView, headline: CGFloat?) {
        self.text = text
        self.headline = headline
        head = headline.map { Self.plate(over: CGRect(x: 0, y: -1_000, width: text.bounds.width, height: 1_000 + $0), in: text) }
        body = Self.plate(over: Self.below(headline, in: text), in: text)
    }

    /// A piece of the text's paper, over what the text draws and under its bars.
    static func plate(over frame: CGRect, in text: UITextView) -> UIView {
        let plate = UIView(frame: frame)
        plate.isUserInteractionEnabled = false
        plate.backgroundColor = text.backgroundColor
        plate.layer.zPosition = 0.5
        text.addSubview(plate)
        return plate
    }

    private static func below(_ headline: CGFloat?, in text: UITextView) -> CGRect {
        let top = max(headline ?? -.greatestFiniteMagnitude, text.bounds.minY - 100)
        return CGRect(x: 0, y: top, width: text.bounds.width, height: max(0, text.bounds.maxY + 100 - top))
    }

    func show(_ shown: CGFloat, rise: CGFloat) {
        body.frame = Self.below(headline, in: text)
        body.alpha = 1 - shown
        text.layer.sublayerTransform = CATransform3DMakeTranslation(0, rise, 0)
    }

    func lift() {
        head?.removeFromSuperview()
        body.removeFromSuperview()
        text.layer.sublayerTransform = CATransform3DIdentity
    }

    /// Fades in text that came after its page did.
    static func clear(from text: UITextView, below headline: CGFloat?) {
        let plate = plate(over: below(headline, in: text), in: text)
        UIView.animate(withDuration: InklingMotion.placeSpring.duration, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            plate.alpha = 0
        } completion: { _ in
            plate.removeFromSuperview()
        }
    }
}

extension UITextView {
    /// Laid out at the place it opens at, and on screen.
    var stands: Bool {
        guard window != nil, bounds.width > 0 else { return false }
        return (self as? ColumnTextView).map { $0.pending == nil && !$0.layingOutPlace } ?? true
    }

    /// The height on `stage` its page starts to fade at, above the tabs.
    func foot(in stage: UIView) -> CGFloat {
        stage.bounds.height - ((self as? ColumnTextView).map { $0.footerClearance + stage.safeAreaInsets.bottom } ?? 0)
    }

    /// The first picture in the text, if it is the file at `path`.
    fileprivate func picture(at path: String) -> (frame: CGRect, image: UIImage?)? {
        guard let manager = textLayoutManager else { return nil }
        var found: (Int, Picture)?
        textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: min(textStorage.length, 40_000))) { value, range, stop in
            guard let picture = (value as? FittedAttachment)?.picture else { return }
            found = (range.location, picture)
            stop.pointee = true
        }
        guard let (character, picture) = found, picture.url.standardizedFileURL.path == URL(filePath: path).standardizedFileURL.path,
              let location = manager.location(manager.documentRange.location, offsetBy: character),
              let fragment = manager.textLayoutFragment(for: location) else { return nil }
        let frame = fragment.frameForTextAttachment(at: location)
        guard frame.width > 0 else { return nil }
        let origin = fragment.layoutFragmentFrame.origin, scale = max(1, traitCollection.displayScale)
        // On whole pixels, where the text draws it.
        return (CGRect(x: floor((frame.minX + origin.x + textContainerInset.left) * scale) / scale,
                       y: floor((frame.minY + origin.y + textContainerInset.top) * scale) / scale,
                       width: ceil(frame.width * scale) / scale, height: ceil(frame.height * scale) / scale), picture.image)
    }
}

extension UIView {
    func first<Kind: UIView>(_ kind: Kind.Type, where fits: (Kind) -> Bool) -> Kind? {
        for view in subviews {
            if let view = view as? Kind, fits(view) { return view }
            if let found = view.first(kind, where: fits) { return found }
        }
        return nil
    }
}
#endif
