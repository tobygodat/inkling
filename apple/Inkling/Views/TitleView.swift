#if os(iOS)
import SwiftUI
import UIKit

/// A title laid out in lines, cut short with an ellipsis when they run out.
final class TitleLayout {
    let manager = NSTextLayoutManager()
    private let content = NSTextContentStorage()
    let width: CGFloat
    let size: CGSize

    init(_ title: NSAttributedString, width: CGFloat, lines: Int?, scale: CGFloat) {
        self.width = width
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.textContainer = container
        content.addTextLayoutManager(manager)
        content.textStorage?.setAttributedString(title)
        if let lines, manager.lines().count > lines {
            // The longest start of it that fits with the ellipsis after it.
            var fits = 0, over = title.length
            while fits + 1 < over {
                let middle = (fits + over) / 2
                content.textStorage?.setAttributedString(Self.cut(title, to: middle))
                if manager.lines().count > lines { over = middle } else { fits = middle }
            }
            content.textStorage?.setAttributedString(Self.cut(title, to: fits))
        }
        let boxes = manager.lines().map(\.frame)
        let left = boxes.map(\.minX).min() ?? 0
        size = CGSize(width: ceil((boxes.map(\.maxX).max() ?? 0) - left), height: ceil((boxes.last?.maxY ?? 0) * scale) / scale)
    }

    var length: Int { content.textStorage?.length ?? 0 }

    private static func cut(_ title: NSAttributedString, to length: Int) -> NSAttributedString {
        let start = (title.string as NSString).rangeOfComposedCharacterSequences(for: NSRange(location: 0, length: length))
        let cut = NSMutableAttributedString(attributedString: title.attributedSubstring(from: start))
        while let last = cut.string.unicodeScalars.last, CharacterSet.whitespaces.contains(last) {
            cut.deleteCharacters(in: NSRange(location: cut.length - 1, length: 1))
        }
        // `Text` doesn't kern the ellipsis to the letter before it.
        if cut.length > 0 { cut.addAttribute(.kern, value: 0, range: NSRange(location: cut.length - 1, length: 1)) }
        cut.append(NSAttributedString(string: "…", attributes: title.attributes(at: 0, effectiveRange: nil)))
        return cut
    }
}

extension NSTextLayoutManager {
    struct Line {
        let fragment: NSTextLayoutFragment
        let line: NSTextLineFragment
        /// Its characters, counted from the start of the text.
        let range: NSRange
        /// The offset of the paragraph it is in, which the line counts its own from.
        let paragraph: Int
        let frame: CGRect
    }

    /// The lines the characters in `range` are on, or every line.
    func lines(in range: NSRange? = nil) -> [Line] {
        guard let start = location(documentRange.location, offsetBy: range?.location ?? 0) else { return [] }
        let end = range?.upperBound ?? .max
        var lines: [Line] = []
        enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            let paragraph = offset(from: documentRange.location, to: fragment.rangeInElement.location)
            guard paragraph < end else { return false }
            let origin = fragment.layoutFragmentFrame.origin
            for line in fragment.textLineFragments where line.characterRange.length > 0 {
                let from = paragraph + line.characterRange.location
                guard from < end else { break }
                lines.append(Line(fragment: fragment, line: line, range: NSRange(location: from, length: line.characterRange.length),
                                  paragraph: paragraph, frame: line.typographicBounds.offsetBy(dx: origin.x, dy: origin.y)))
            }
            return offset(from: documentRange.location, to: fragment.rangeInElement.endLocation) < end
        }
        return lines
    }
}

/// A title as it is drawn in one place: a picture of each line, and where every word lies in it.
/// What a view shows and what leaves it for another are the same pictures, so neither end of the
/// way can show a seam.
struct TitleShot {
    /// Some of a line, as it is drawn and as it is measured.
    struct Piece {
        let line: Int
        let image: CGImage
        /// The part of the line's picture, in units of its size, and where that part lies.
        let crop: CGRect
        let frame: CGRect
        /// The font's full height on the baseline, so the same words at two sizes share a baseline
        /// as one grows into the other.
        let box: CGRect
    }

    struct Line {
        let image: CGImage
        let frame: CGRect
        fileprivate let top: CGFloat
        fileprivate let laid: NSTextLayoutManager.Line
    }

    let lines: [Line]
    let text: NSString
    let scale: CGFloat
    let ink: UIColor
    private let font: UIFont
    /// How far over its line's baseline the text is set, as a page does to centre it in the line.
    private let raised: CGFloat
    /// Where the title starts in its text, and where that text starts in its view.
    private let start: Int
    private let origin: CGPoint

    /// Draws `range` of what `manager` laid out, whose container starts at `origin` in its view.
    /// `snapped` puts each line and its baseline on whole pixels, as `Text` does.
    init?(_ manager: NSTextLayoutManager, range: NSRange, origin: CGPoint, scale: CGFloat, snapped: Bool = false) {
        guard range.length > 0, let storage = (manager.textContentManager as? NSTextContentStorage)?.textStorage,
              range.upperBound <= storage.length,
              let font = storage.attribute(.font, at: range.upperBound - 1, effectiveRange: nil) as? UIFont else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        format.preferredRange = .standard
        // Room for the strokes that lean out of their line, on whole pixels.
        let room = (font.pointSize * 0.4).rounded(.up)
        lines = manager.lines(in: range).compactMap { line in
            var at = line.frame.offsetBy(dx: origin.x, dy: origin.y)
            if snapped {
                let ascent = line.line.glyphOrigin.y
                at.origin.y = (ceil(at.minY * scale) + (ascent * scale).rounded()) / scale - ascent
            }
            let frame = CGRect(x: floor(at.minX) - room, y: floor(at.minY) - room, width: ceil(at.width) + 2 * room + 1, height: ceil(at.height) + 2 * room + 1)
            let picture = UIGraphicsImageRenderer(size: frame.size, format: format).image { context in
                line.line.draw(at: CGPoint(x: at.minX - frame.minX, y: at.minY - frame.minY), in: context.cgContext)
            }
            return picture.cgImage.map { Line(image: $0, frame: frame, top: at.minY, laid: line) }
        }
        guard !lines.isEmpty else { return nil }
        self.scale = scale
        self.font = font
        raised = (storage.attribute(.baselineOffset, at: range.upperBound - 1, effectiveRange: nil) as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
        self.origin = origin
        ink = storage.attribute(.foregroundColor, at: range.upperBound - 1, effectiveRange: nil) as? UIColor ?? .label
        start = range.location
        // Not `string`, which copies the whole book.
        text = storage.mutableString.substring(with: range) as NSString
    }

    /// Where the lines after the first start, counted from the title's own start.
    var breaks: [Int] { lines.dropFirst().map { $0.laid.range.location - start } }

    /// The characters in `range`, which must all be on one line.
    func piece(_ range: NSRange) -> Piece? {
        let from = range.location + start, to = range.upperBound + start
        guard let index = lines.firstIndex(where: { NSLocationInRange(from, $0.laid.range) }) else { return nil }
        let line = lines[index], laid = line.laid
        let x = { (character: Int) in laid.line.locationForCharacter(at: character - laid.paragraph).x }
        let left = min(x(from), x(to)), right = max(x(from), x(to))
        guard right > left else { return nil }
        let base = CGPoint(x: origin.x + laid.frame.minX, y: line.top + laid.line.glyphOrigin.y - raised)
        let box = CGRect(x: base.x + left, y: base.y - font.ascender, width: right - left, height: font.ascender - font.descender)
        // Out to halfway across the spaces either side, and all the way at the ends of the line.
        let blank = { (range: NSRange) in text.substring(with: range).allSatisfy(\.isWhitespace) }
        let rest = NSRange(location: range.upperBound, length: max(0, min(text.length, laid.range.upperBound - start) - range.upperBound))
        let space = (font.pointSize * 0.12).rounded(.up), backwards = x(to) < x(from), ends = blank(rest)
        let before = from == laid.range.location || blank(NSRange(location: range.location - 1, length: 1)) ? space : 0
        let after = ends || blank(NSRange(location: rest.location, length: 1)) ? space : 0
        let pixel = { (x: CGFloat) in (x * scale).rounded() / scale }
        let minX = left < 1 || (ends && backwards) ? line.frame.minX : pixel(box.minX - (backwards ? after : before))
        let maxX = right > laid.frame.width - font.pointSize * 0.1 || (ends && !backwards) ? line.frame.maxX : pixel(box.maxX + (backwards ? before : after))
        let frame = CGRect(x: minX, y: line.frame.minY, width: maxX - minX, height: line.frame.height)
        let crop = CGRect(x: (minX - line.frame.minX) / line.frame.width, y: 0, width: frame.width / line.frame.width, height: 1)
        return Piece(line: index, image: line.image, crop: crop, frame: frame, box: box)
    }
}

/// A title drawn as `Text` would, except that it can be lifted off the page: the words then belong
/// to whatever carries them, on the very frame they leave and until the frame they land.
final class TitleView: UIView {
    /// What the title opens, for a title in a list.
    var route: PhoneRoute?
    private(set) var shot: TitleShot?
    /// Stands where `Text` would rather than where a text view has it.
    var snapped = true
    private var title = NSAttributedString()
    private var lines: Int?
    private var layouts: [CGFloat: TitleLayout] = [:]
    private var drawn: CGFloat?

    var lifted = false {
        didSet { if lifted != oldValue { withoutActions { layer.sublayers?.forEach { $0.isHidden = lifted } } } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        registerForTraitChanges([UITraitDisplayScale.self]) { (view: Self, _) in view.redraw() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ title: NSAttributedString, lines: Int?) {
        guard title != self.title || lines != self.lines else { return }
        self.title = title
        self.lines = lines
        layouts = [:]
        redraw()
    }

    func size(in width: CGFloat) -> CGSize { layout(in: width).size }

    private func layout(in width: CGFloat) -> TitleLayout {
        let width = min(max(1, width), 10_000)
        if let made = layouts[width] { return made }
        let made = TitleLayout(title, width: width, lines: lines, scale: max(1, traitCollection.displayScale))
        layouts[width] = made
        return made
    }

    private func redraw() {
        drawn = nil
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        guard width != drawn, width > 0, title.length > 0 else { return }
        drawn = width
        // The layout that gave it this width, whose own may have been wider than its lines are.
        let layout = layouts.values.first { $0.size.width == width && abs($0.size.height - bounds.height) < 1 } ?? layout(in: width)
        let right = (title.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.alignment == .right
        let shot = TitleShot(layout.manager, range: NSRange(location: 0, length: layout.length),
                             origin: CGPoint(x: right ? width - layout.width : 0, y: 0), scale: traitCollection.displayScale, snapped: snapped)
        self.shot = shot
        withoutActions {
            layer.sublayers?.forEach { $0.removeFromSuperlayer() }
            for line in shot?.lines ?? [] {
                let ink = CALayer()
                ink.contents = line.image
                ink.contentsScale = traitCollection.displayScale
                ink.frame = line.frame
                ink.isHidden = lifted
                layer.addSublayer(ink)
            }
        }
    }
}

func withoutActions(_ change: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    change()
    CATransaction.commit()
}

/// A title set in the serif: a row's, or the one in the reader's bar.
struct TitleText: UIViewRepresentable {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.layoutDirection) private var direction
    let words: String
    let size: TypeSize
    let ink: UIColor
    let lines: Int?
    /// What a row's title opens; the bar's opens nothing.
    var route: PhoneRoute?

    func makeUIView(context: Context) -> TitleView {
        let view = TitleView()
        if route == nil { context.environment.pageEnd?.running = view }
        return view
    }

    func updateUIView(_ view: TitleView, context: Context) {
        view.route = route
        view.show(title, lines: lines)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TitleView, context: Context) -> CGSize? {
        uiView.show(title, lines: lines)
        return uiView.size(in: proposal.width ?? .infinity)
    }

    private static func font(size: TypeSize, typeSize: DynamicTypeSize) -> UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        // To a whole point, as `Font.custom` scales.
        let points = UIFontMetrics(forTextStyle: .headline).scaledValue(for: size.rawValue, compatibleWith: traits).rounded()
        return UIFont(name: Fonts.serifSemibold, size: points) ?? .systemFont(ofSize: points, weight: .semibold)
    }

    /// How far down its first line's baseline is.
    static func ascent(size: TypeSize, typeSize: DynamicTypeSize) -> CGFloat { font(size: size, typeSize: typeSize).ascender }

    private var title: NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = direction == .rightToLeft ? .right : .left
        return NSAttributedString(string: words.components(separatedBy: .newlines).joined(separator: " "), attributes: [
            .font: Self.font(size: size, typeSize: typeSize),
            .foregroundColor: ink,
            .paragraphStyle: style,
        ])
    }
}

/// An article's headline where its text will have it, while that text is still being read.
struct WaitingHeadline: UIViewRepresentable {
    let title: NSAttributedString
    let column: CGFloat

    func makeUIView(context: Context) -> HeadlineView {
        let view = HeadlineView()
        context.environment.pageEnd?.waiting = view.title
        return view
    }

    func updateUIView(_ view: HeadlineView, context: Context) {
        view.column = column
        view.title.show(title, lines: nil)
    }

    final class HeadlineView: UIView {
        let title = TitleView()
        var column: CGFloat = 0 { didSet { if column != oldValue { setNeedsLayout() } } }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            title.snapped = false
            addSubview(title)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let side = ColumnTextView.side(of: column, in: bounds.width), width = bounds.width - 2 * side
            title.frame = CGRect(x: side, y: safeAreaInsets.top + ColumnTextView.top, width: width, height: title.size(in: width).height)
        }
    }
}
#endif
