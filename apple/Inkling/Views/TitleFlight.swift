#if os(iOS)
import SwiftUI
import UIKit

/// Where a page has the title that opened it: its text, its bar, or a headline drawn before its
/// text has been read. The page fills it in and the stage above reads it.
@Observable
final class PageEnd {
    @ObservationIgnored weak var text: UITextView?
    @ObservationIgnored weak var running: TitleView?
    @ObservationIgnored weak var waiting: TitleView?
    /// Called when the text stands at its place.
    @ObservationIgnored var arrived: () -> Void = {}
    /// The title is on its way to the bar or from it, so the minutes under it stay out of its way.
    var flying = false
}

extension EnvironmentValues {
    @Entry var pageEnd: PageEnd?
}

/// One end of a title's way.
struct TitleEnd {
    let shot: TitleShot
    /// Where the view it is drawn in starts on the stage now, or nil once that has gone.
    let origin: () -> CGPoint?
    /// The heights on the stage it shows between, or nil if it isn't shown there at all.
    let shows: ClosedRange<CGFloat>?
}

/// Covers what flies the way the bars cover what stands: at once under a list's top, as `TopFade`
/// does under a page's bar and as `FooterPaper` does above the tabs.
private struct Shade {
    let layer = CAGradientLayer()

    init() {
        layer.colors = [0, 0, 0.5, 0.92, 1, 1, 0.8, 0.2, 0].map { UIColor.black.withAlphaComponent($0).cgColor }
    }

    func show(from row: ClosedRange<CGFloat>, to page: ClosedRange<CGFloat>, _ whole: CGFloat, in bounds: CGRect) {
        layer.frame = bounds
        let top = mix(row.lowerBound, page.lowerBound, whole), foot = max(top + 24, mix(row.upperBound, page.upperBound, whole))
        let stops = [0, 0.12, 0.42, 0.75, 1].map { top + 24 * $0 * whole } + [0, 12, 24, 36].map { foot + $0 }
        layer.locations = stops.map { NSNumber(value: Double($0 / max(1, bounds.height))) }
    }
}

private func ramp(_ t: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat { min(1, max(0, (t - from) / (to - from))) }
private func smooth(_ t: CGFloat) -> CGFloat { t * t * (3 - 2 * t) }
private func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

/// Carries a title between a row and the page it opens, word by word. Every word's place follows
/// from one number, so a finger can hold it anywhere and the way back is the way there.
///
/// The title keeps still while the text around it goes and stands in place before the page's own
/// comes, so it never crosses anything readable. A word that lands on a later line drops there
/// first and then slides; one that lands on an earlier line slides first. A word that would still
/// meet another on its way fades across instead.
final class TitleFlight {
    /// When the title stands in place.
    private static let arrival: CGFloat = 0.86
    /// The room it leaves at the sides of the stage.
    private static let margin: CGFloat = 12

    private struct Word {
        let row: TitleShot.Piece?
        let page: TitleShot.Piece?
        /// How many lines further down it is on the page, beside the first word.
        var drop = 0
        var fades = false
        let rowInk = CALayer()
        let pageInk = CALayer()
    }

    /// The whole stage, so its shade stays put as the words move behind the bars.
    let layer = CALayer()
    private let shade = Shade()
    private let row: TitleEnd
    private(set) var page: TitleEnd?
    private var words: [Word] = []
    private var first: (row: TitleShot.Piece, page: TitleShot.Piece)?
    /// The travel when the page's end was found. The title waits at its row until then.
    private var from: CGFloat = 0
    /// The last places of the two ends, for when one goes.
    private var rowOrigin: CGPoint
    private var pageOrigin = CGPoint.zero
    private let width: CGFloat
    private let mirrored: Bool
    /// The inks are light on one side and dark on the other, so they change with the paper.
    private var turns = false

    init(row: TitleEnd, on stage: UIView) {
        self.row = row
        width = stage.bounds.width
        mirrored = stage.effectiveUserInterfaceLayoutDirection == .rightToLeft
        rowOrigin = row.origin() ?? .zero
        layer.mask = shade.layer
        let all = NSRange(location: 0, length: row.shot.text.length)
        words = Self.split(Self.words(in: row.shot.text, all), at: row.shot.breaks).map { Word(row: row.shot.piece($0), page: nil) }
        dress()
    }

    /// Whether more than half of a title's words are in `text`, so one can become the other.
    static func matches(_ title: NSString, _ text: NSString) -> Bool {
        let words = words(in: title, NSRange(location: 0, length: title.length))
        return pairs(title, text).count * 2 > words.count
    }

    /// Gives the title the place on the page it flies to, setting off when the page is at `from`.
    func aim(at page: TitleEnd, from: CGFloat) {
        if self.page == nil { self.from = from }
        self.page = page
        pageOrigin = page.origin() ?? pageOrigin
        let a = row.shot, b = page.shot
        let pairs = Self.pairs(a.text, b.text)
        words = pairs.flatMap { pair in
            // The same cuts on both sides, wherever either breaks the word across lines.
            let cuts = Set(a.breaks.map { $0 - pair.0.location } + b.breaks.map { $0 - pair.1.location })
            return zip(Self.split([pair.0], at: cuts.map { $0 + pair.0.location }), Self.split([pair.1], at: cuts.map { $0 + pair.1.location }))
                .map { Word(row: a.piece($0), page: b.piece($1)) }
        }
        let whole = { (text: NSString) in Self.words(in: text, NSRange(location: 0, length: text.length)) }
        words += Self.split(whole(a.text).filter { word in !pairs.contains { $0.0 == word } }, at: a.breaks).map { Word(row: a.piece($0), page: nil) }
        words += Self.split(whole(b.text).filter { word in !pairs.contains { $0.1 == word } }, at: b.breaks).map { Word(row: nil, page: b.piece($0)) }
        first = words.lazy.compactMap { word in word.row.flatMap { row in word.page.map { (row, $0) } } }.first
        guard let first else { return dress() }
        for index in words.indices {
            guard let row = words[index].row, let page = words[index].page else { continue }
            words[index].drop = (page.line - first.page.line) - (row.line - first.row.line)
        }
        var light: (CGFloat, CGFloat) = (0, 0)
        a.ink.getWhite(&light.0, alpha: nil)
        b.ink.getWhite(&light.1, alpha: nil)
        turns = abs(light.0 - light.1) > 0.4
        part()
        dress()
    }

    // MARK: Words

    private static func words(in text: NSString, _ range: NSRange) -> [NSRange] {
        var words: [NSRange] = [], from = range.location
        while from < range.upperBound {
            let rest = NSRange(location: from, length: range.upperBound - from)
            let start = text.rangeOfCharacter(from: .whitespacesAndNewlines.inverted, options: [], range: rest).location
            guard start != NSNotFound else { break }
            let space = text.rangeOfCharacter(from: .whitespacesAndNewlines, options: [], range: NSRange(location: start, length: range.upperBound - start)).location
            from = space == NSNotFound ? range.upperBound : space
            // What a title is cut short with is no part of its last word.
            let cut = from - start > 1 && text.character(at: from - 1) == 0x2026 ? from - 1 : from
            words.append(NSRange(location: start, length: cut - start))
            if cut < from { words.append(NSRange(location: cut, length: 1)) }
        }
        return words
    }

    private static func split(_ words: [NSRange], at breaks: some Collection<Int>) -> [NSRange] {
        words.flatMap { word in
            let cuts = [word.location] + breaks.filter { $0 > word.location && $0 < word.upperBound }.sorted() + [word.upperBound]
            return zip(cuts, cuts.dropFirst()).map { NSRange(location: $0, length: $1 - $0) }
        }
    }

    /// The words the two texts share, in order: all of them, unless one is cut short.
    private static func pairs(_ a: NSString, _ b: NSString) -> [(NSRange, NSRange)] {
        let left = words(in: a, NSRange(location: 0, length: a.length)), right = words(in: b, NSRange(location: 0, length: b.length))
        let one = left.map(a.substring(with:)), two = right.map(b.substring(with:))
        var best = Array(repeating: Array(repeating: 0, count: two.count + 1), count: one.count + 1)
        for i in one.indices.reversed() {
            for j in two.indices.reversed() {
                best[i][j] = one[i] == two[j] ? best[i + 1][j + 1] + 1 : max(best[i + 1][j], best[i][j + 1])
            }
        }
        var pairs: [(NSRange, NSRange)] = [], i = 0, j = 0
        while i < one.count, j < two.count {
            if one[i] == two[j] {
                pairs.append((left[i], right[j]))
                i += 1
                j += 1
            } else if best[i + 1][j] >= best[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return pairs
    }

    private func dress() {
        withoutActions {
            layer.sublayers?.forEach { $0.removeFromSuperlayer() }
            for word in words {
                for (ink, piece) in [(word.rowInk, word.row), (word.pageInk, word.page)] {
                    guard let piece else { continue }
                    ink.contents = piece.image
                    ink.contentsRect = piece.crop
                    layer.addSublayer(ink)
                }
            }
        }
    }

    // MARK: The way

    /// How far along the line and down the page a word that lands `drop` lines further down is.
    private func way(_ drop: Int, _ t: CGFloat) -> (along: CGFloat, down: CGFloat) {
        let late = smooth(ramp(t, 0.34, Self.arrival))
        if drop > 0 { return (late, smooth(ramp(t, 0, 0.4))) }
        if drop < 0 { return (smooth(ramp(t, 0, 0.5)), smooth(ramp(t, 0.44, Self.arrival))) }
        // One that stays on its line only moves along it once those that leave it have.
        return (late, smooth(ramp(t, 0, Self.arrival)))
    }

    private func lead(_ box: CGRect) -> CGFloat { mirrored ? -box.maxX : box.minX }

    /// Where a word is at `t`, beside the first word: its leading edge, its top and its size. A word
    /// with only one end keeps to that side's lines.
    private func place(row: TitleShot.Piece?, page: TitleShot.Piece?, drop: Int = 0, _ t: CGFloat) -> CGRect? {
        guard let first else { return nil }
        let whole = smooth(ramp(t, 0, Self.arrival))
        let height = mix(first.row.box.height, first.page.box.height, whole)
        let beside = { (box: CGRect, first: CGRect) in
            let size = height / first.height
            return CGRect(x: (self.lead(box) - self.lead(first)) * size, y: box.minY - first.minY, width: box.width * size, height: height)
        }
        let a = row.map { beside($0.box, first.row.box) }, b = page.map { beside($0.box, first.page.box) }
        guard let a, let b else { return a ?? b }
        let way = way(drop, t)
        return CGRect(x: mix(a.minX, b.minX, way.along), y: mix(a.minY, b.minY, way.down), width: mix(a.width, b.width, whole), height: height)
    }

    /// Where every word that moves is on the stage at `t`. Those that leave one line for another
    /// together grow before they slide, so they are kept from growing over the side.
    private func places(_ t: CGFloat) -> [CGRect?] {
        let anchor = anchor(t)
        var groups: [[Int]: ClosedRange<CGFloat>] = [:]
        let boxes = words.map { word -> CGRect? in
            guard let row = word.row, let page = word.page, let box = place(row: row, page: page, drop: word.drop, t) else { return nil }
            let at = onStage(box, from: anchor), group = [row.line, page.line]
            groups[group] = min(groups[group]?.lowerBound ?? at.minX, at.minX)...max(groups[group]?.upperBound ?? at.maxX, at.maxX)
            return at
        }
        return zip(words, boxes).map { word, box in
            guard let box, let row = word.row, let page = word.page, let group = groups[[row.line, page.line]] else { return nil }
            return box.offsetBy(dx: max(0, Self.margin - group.lowerBound) - max(0, group.upperBound - (width - Self.margin)), dy: 0)
        }
    }

    /// The part of a word's box its ink fills.
    private func ink(_ box: CGRect) -> CGRect {
        CGRect(x: box.minX, y: box.minY + box.height * 0.26, width: box.width, height: box.height * 0.62)
    }

    /// Finds the words that would meet on the way, and has as few of them as it can fade.
    private func part() {
        let moving = words.indices.filter { words[$0].row != nil && words[$0].page != nil }
        for index in words.indices { words[index].fades = words[index].row == nil || words[index].page == nil }
        var meetings: [Int: Set<Int>] = [:]
        for step in 1..<32 {
            let places = places(CGFloat(step) / 32)
            let boxes = moving.map { places[$0].map { ink($0).insetBy(dx: 0, dy: 1.5) } ?? .null }
            for i in moving.indices {
                for j in moving.indices.dropFirst(i + 1) where boxes[i].intersects(boxes[j]) {
                    meetings[moving[i], default: []].insert(moving[j])
                    meetings[moving[j], default: []].insert(moving[i])
                }
            }
        }
        while let most = meetings.filter({ !$0.value.isEmpty }).max(by: { ($0.value.count, $0.key) < ($1.value.count, $1.key) }) {
            words[most.key].fades = true
            meetings[most.key] = nil
            for key in meetings.keys { meetings[key]?.remove(most.key) }
        }
    }

    private func own(_ travel: CGFloat) -> CGFloat { page == nil ? 0 : ramp(travel, from, 1) }

    /// The first word's leading edge and top on the stage.
    private func anchor(_ t: CGFloat) -> CGPoint {
        guard let first else { return .zero }
        let whole = smooth(ramp(t, 0, Self.arrival))
        let x = mix(lead(first.row.box.offsetBy(dx: rowOrigin.x, dy: 0)), lead(first.page.box.offsetBy(dx: pageOrigin.x, dy: 0)), whole)
        return CGPoint(x: x, y: mix(first.row.box.minY + rowOrigin.y, first.page.box.minY + pageOrigin.y, whole))
    }

    private func onStage(_ box: CGRect, from anchor: CGPoint) -> CGRect {
        let lead = anchor.x + box.minX
        return CGRect(x: mirrored ? -lead - box.width : lead, y: anchor.y + box.minY, width: box.width, height: box.height)
    }

    /// Puts every word where it is with the page at `travel`.
    func move(to travel: CGFloat, in stage: UIView) {
        rowOrigin = row.origin() ?? rowOrigin
        if let page { pageOrigin = page.origin() ?? pageOrigin }
        let t = own(travel), anchor = anchor(t), places = places(t)
        // One ink takes over from the other without the title paling or thickening between them.
        let change = turns ? ramp(t, 0.58, 0.68) : ramp(t, 0.02, 0.14)
        let pageInk = change * (2 - change), rowInk = 1 - change * change
        withoutActions {
            layer.frame = stage.bounds
            let everywhere = 0...stage.bounds.height
            shade.show(from: row.shows ?? everywhere, to: page?.shows ?? everywhere, smooth(ramp(t, 0, Self.arrival)), in: stage.bounds)
            for (word, place) in zip(words, places) {
                guard first != nil, let page else {
                    if let piece = word.row { show(word.rowInk, piece, in: piece.box.offsetBy(dx: rowOrigin.x, dy: rowOrigin.y), Self.seen(piece, rowOrigin, row.shows)) }
                    continue
                }
                let seenRow = word.row.map { Self.seen($0, rowOrigin, row.shows) }, seenPage = word.page.map { Self.seen($0, pageOrigin, page.shows) }
                if word.fades {
                    if let row = word.row, let box = self.place(row: row, page: nil, t) {
                        show(word.rowInk, row, in: onStage(box, from: anchor), (seenRow ?? 1) * (1 - ramp(t, 0, 0.24)))
                    }
                    if let page = word.page, let box = self.place(row: nil, page: page, t) {
                        show(word.pageInk, page, in: onStage(box, from: anchor), (seenPage ?? 1) * ramp(t, 0.8, 0.97))
                    }
                } else if let row = word.row, let page = word.page, let box = place {
                    let start = seenRow ?? 1, stop = seenPage ?? 1
                    // From or to somewhere out of sight, it is whole in between and fades at that end:
                    // from under a folded bar, once the text there has mostly gone.
                    let seen = mix(start, stop, start > stop ? ramp(t, 0.6, 0.78) : ramp(t, 0.05, 0.35))
                    show(word.rowInk, row, in: box, rowInk * seen)
                    show(word.pageInk, page, in: box, pageInk * seen)
                }
            }
        }
    }

    private func show(_ ink: CALayer, _ piece: TitleShot.Piece, in box: CGRect, _ alpha: CGFloat) {
        ink.opacity = Float(alpha)
        guard alpha > 0 else { return }
        let x = box.width / piece.box.width, y = box.height / piece.box.height
        ink.frame = CGRect(x: box.minX + (piece.frame.minX - piece.box.minX) * x, y: box.minY + (piece.frame.minY - piece.box.minY) * y,
                           width: piece.frame.width * x, height: piece.frame.height * y)
    }

    /// Whether any of a word shows between the bars.
    private static func seen(_ piece: TitleShot.Piece, _ origin: CGPoint, _ shows: ClosedRange<CGFloat>?) -> CGFloat {
        guard let shows else { return 0 }
        return piece.box.maxY + origin.y > shows.lowerBound && piece.box.minY + origin.y < shows.upperBound + 36 ? 1 : 0
    }

    // MARK: What is in its way

    /// The first and last travel at which any word that moves is in `rect`.
    func crosses(_ rect: CGRect) -> ClosedRange<CGFloat>? {
        guard page != nil, first != nil else { return nil }
        var times: ClosedRange<CGFloat>?
        for step in 0...60 {
            let t = CGFloat(step) / 60
            guard zip(words, places(t)).contains(where: { word, box in !word.fades && box.map { ink($0).intersects(rect) } ?? false }) else { continue }
            let travel = mix(from, 1, t)
            times = min(times?.lowerBound ?? travel, travel)...travel
        }
        return times
    }
}

/// Carries a row's thumbnail to the same picture in the article, ahead of the title.
final class PictureFlight {
    /// The whole stage, so its mask stays put as the picture moves behind the bars.
    let layer = CALayer()
    private let box = CALayer()
    private let small = CALayer()
    private let large = CALayer()
    private let shade = Shade()
    private let row: RowPictureView
    private weak var text: UITextView?
    private let frame: CGRect
    /// Paper over the picture in the text, which draws it along with its line.
    private let cover: UIView
    private let shows: (row: ClosedRange<CGFloat>, page: ClosedRange<CGFloat>)
    private let from: CGFloat

    /// `frame` is where the picture stands in the text.
    init(row: RowPictureView, text: UITextView, frame: CGRect, image: UIImage?, shows: (row: ClosedRange<CGFloat>, page: ClosedRange<CGFloat>), from: CGFloat) {
        self.row = row
        self.text = text
        self.frame = frame
        cover = Veil.plate(over: frame.insetBy(dx: -1, dy: -1), in: text)
        self.shows = shows
        self.from = from
        row.lifted = true
        small.contents = row.image
        large.contents = image?.cgImage ?? row.image
        box.masksToBounds = true
        box.cornerCurve = .continuous
        for picture in [small, large] {
            picture.contentsGravity = .resizeAspectFill
            box.addSublayer(picture)
        }
        layer.addSublayer(box)
        layer.mask = shade.layer
    }

    func move(to travel: CGFloat, in stage: UIView) {
        guard let text, row.window != nil else { return }
        let a = row.convert(row.bounds, to: stage), b = text.convert(frame, to: stage)
        let t = ramp(travel, from, 1), whole = 1 - (1 - t) * (1 - t)
        withoutActions {
            box.frame = CGRect(x: mix(a.minX, b.minX, whole), y: mix(a.minY, b.minY, whole), width: mix(a.width, b.width, whole), height: mix(a.height, b.height, whole))
            small.frame = box.bounds
            large.frame = box.bounds
            large.opacity = Float(ramp(t, 0, 0.2))
            box.cornerRadius = row.layer.cornerRadius * (1 - whole)
            box.borderWidth = row.layer.borderWidth
            box.borderColor = row.layer.borderColor.flatMap { $0.copy(alpha: $0.alpha * (1 - whole)) }
            layer.frame = stage.bounds
            shade.show(from: shows.row, to: shows.page, whole, in: stage.bounds)
        }
    }

    func land() {
        row.lifted = false
        cover.removeFromSuperview()
        layer.removeFromSuperlayer()
    }
}

/// The picture at the end of a row, which can be lifted off it as its title can.
final class RowPictureView: UIView {
    var path = ""
    var image: CGImage? { didSet { if image !== oldValue { withoutActions { layer.contents = image } } } }
    var lifted = false { didSet { alpha = lifted ? 0 : 1 } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        layer.contentsGravity = .resizeAspectFill
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

struct RowPicture: UIViewRepresentable {
    let path: String
    let image: CGImage
    let radius: CGFloat
    let edge: UIColor

    func makeUIView(context: Context) -> RowPictureView { RowPictureView() }

    func updateUIView(_ view: RowPictureView, context: Context) {
        view.path = path
        view.image = image
        view.layer.cornerRadius = radius
        view.layer.borderColor = edge.cgColor
    }
}
#endif
