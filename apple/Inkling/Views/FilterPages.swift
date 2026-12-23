#if os(iOS)
import SwiftUI
import UIKit

/// A list for each of a few words. The words stand on one line under the page's name, with the tab
/// bar's mark under the one on show. A tap brings its list in from the side its word is on, and a
/// finger along the words takes the mark and the lists with it.
struct FilterPages<Option: Hashable & CaseIterable & RawRepresentable<String>, Under: View, Page: View>: View {
    @Environment(\.palette) private var palette
    /// Where the chosen word is kept. Reading it here would build every list again just as one of
    /// them starts to slide, so only the words do.
    let selection: ReferenceWritableKeyPath<Navigator, Option>
    /// Starts the words' identifiers.
    let name: String
    let title: (Option) -> String
    /// What stays put between the line and the lists.
    @ViewBuilder let under: Under
    @ViewBuilder let page: (Option) -> Page
    @State private var slide = ListSlide()

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                FilterWords(slide: slide, selection: selection, name: name, title: title)
                under
            }
            .background(Color(palette.ground))
            .zIndex(1)
            ZStack {
                ForEach(Array(Option.allCases.enumerated()), id: \.element) { index, option in
                    SlidingList(slide: slide, index: index, option: option, selection: selection, page: page(option))
                }
            }
        }
    }
}

/// Which lists are out, and where a finger holds them. The words, the mark and each list's place
/// read it on their own, so nothing in a list is built again while it moves.
@Observable private final class ListSlide {
    /// The list on show, and the one it takes over from until that is away. There are no others
    /// when nothing moves: a list waiting at the side would be there for VoiceOver to read.
    private(set) var shown: Int?
    private var leaving: Int?
    /// Lists drawn beside it, ready to come in.
    private var ready: Set<Int> = []
    /// Where a finger holds the words and the lists: 1.5 is halfway from the second to the third.
    private(set) var held: CGFloat?
    /// The word nearest the finger.
    private(set) var near: Int?
    @ObservationIgnored private var drawing: Task<Void, Never>?
    @ObservationIgnored private var coming: Task<Void, Never>?
    @ObservationIgnored private var clearing: Task<Void, Never>?

    /// A finger is on a word. Rows take a moment to draw, so the lists do that before it lifts or
    /// moves, the nearest first and never two in one frame.
    func prepare(for word: Int, of count: Int) {
        clearing?.cancel()
        drawing?.cancel()
        drawing = Task {
            for index in (0..<count).sorted(by: { abs($0 - word) < abs($1 - word) }) where index != shown {
                ready.insert(index)
                guard await Self.wait(20) else { return }
            }
        }
    }

    func choose(_ index: Int) {
        guard let shown else { return shown = index }
        coming?.cancel()
        guard index != shown else { return }
        guard !ready.contains(index) else { return settle(on: index, from: shown) }
        ready.insert(index)
        coming = Task {
            guard await Self.wait(20) else { return }
            settle(on: index, from: shown)
        }
    }

    /// A finger that didn't move the lists is up.
    func lift() {
        if held == nil { clear() }
    }

    func hold(at place: CGFloat) {
        if held == nil {
            coming?.cancel()
            clearing?.cancel()
        }
        held = place
        let word = Int(place.rounded())
        if near != word { near = word }
    }

    /// The nearest word, which the lists settle on.
    func letGo() -> Int? {
        guard let at = held, let near else { return nil }
        (held, self.near) = (nil, nil)
        settle(on: near, from: at < CGFloat(near) ? near - 1 : near + 1)
        return near
    }

    private func settle(on index: Int, from other: Int) {
        (shown, leaving) = (index, other)
        clear()
    }

    /// Leaves only the list on show, once the others are away.
    private func clear() {
        drawing?.cancel()
        clearing?.cancel()
        clearing = Task {
            guard await Self.wait(600) else { return }
            (leaving, ready) = (nil, [])
        }
    }

    private static func wait(_ milliseconds: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return !Task.isCancelled
    }

    func has(_ index: Int) -> Bool {
        index == shown || index == leaving || ready.contains(index) || held.map { abs(CGFloat(index) - $0) < 1 } ?? false
    }

    /// Whether the list goes to its place in time. One that is only ready can change sides unseen.
    func slides(_ index: Int) -> Bool { held == nil && (index == shown || index == leaving) }

    /// Reduce Motion goes from word to word, with nothing in between.
    func place(_ index: Int, still: Bool) -> CGFloat {
        held.map { still ? $0.rounded() : $0 } ?? CGFloat(index)
    }
}

private struct SlidingList<Option: Equatable, Page: View>: View {
    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.layoutDirection) private var direction
    let slide: ListSlide
    let index: Int
    let option: Option
    let selection: ReferenceWritableKeyPath<Navigator, Option>
    let page: Page

    var body: some View {
        if slide.shown == nil ? option == navigator[keyPath: selection] : slide.has(index) {
            let away = min(1, max(-1, CGFloat(index) - slide.place(slide.shown ?? index, still: still))), on = abs(away) < 0.5
            page
                .animation(still && on ? InklingMotion.reduced : nil) { $0.opacity(on || !still ? 1 : 0) }
                .animation(slide.slides(index) && !still ? InklingMotion.place : nil) {
                    $0.modifier(Aside(widths: direction == .leftToRight ? away : -away))
                }
                .allowsHitTesting(on && slide.held == nil)
        }
    }
}

/// Moves a page to the side by its own width.
private struct Aside: GeometryEffect {
    var animatableData: CGFloat

    init(widths: CGFloat) { animatableData = widths }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: animatableData * size.width, y: 0))
    }
}

private struct FilterWords<Option: Hashable & CaseIterable & RawRepresentable<String>>: View {
    @Environment(Navigator.self) private var navigator
    @Environment(\.palette) private var palette
    let slide: ListSlide
    let selection: ReferenceWritableKeyPath<Navigator, Option>
    let name: String
    let title: (Option) -> String
    @State private var frames: [Int: CGRect] = [:]
    @State private var grip: Grip?
    @GestureState private var touching = false
    @State private var letGo: ContinuousClock.Instant?

    /// A finger on the words: where it took hold, and how much of the way it has brought the mark
    /// under itself. Up or down is not for the words.
    private struct Grip {
        let start: CGFloat
        let along: Bool
        var reach: CGFloat = 0
    }

    private var options: [Option] { Array(Option.allCases) }
    private var chosen: Int { options.firstIndex(of: navigator[keyPath: selection]) ?? 0 }

    var body: some View {
        let options = options, chosen = chosen
        let nearest = slide.near ?? chosen
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                ForEach(Array(options.enumerated()), id: \.element) { index, option in
                    // Closer together before they give up their line.
                    if index > 0 { Color.clear.frame(minWidth: Space.near, idealWidth: Space.near, maxWidth: Space.inset, maxHeight: 0) }
                    Button {
                        guard slide.near == nil, letGo.map({ $0.duration(to: .now) > .milliseconds(150) }) ?? true else { return }
                        navigator[keyPath: selection] = option
                    } label: {
                        FilterLabel(title: title(option), selected: index == nearest)
                    }
                    .buttonStyle(InklingPressStyle(pressed: { $0 ? slide.prepare(for: index, of: options.count) : slide.lift() }))
                    .accessibilityAddTraits(index == nearest ? .isSelected : [])
                    .accessibilityIdentifier("\(name)-\(option.rawValue)")
                    .onGeometryChange(for: CGRect.self) { [name] in $0.frame(in: .named(name)) } action: { frames[index] = $0 }
                }
            }
            .overlay(alignment: .bottomLeading) { SlidingMark(slide: slide, chosen: chosen, frames: frames) }
            .coordinateSpace(.named(name))
            // Larger type has one word at a time and the rest behind it.
            Menu {
                Picker("Filter", selection: Binding { navigator[keyPath: selection] } set: { navigator[keyPath: selection] = $0 }) {
                    ForEach(options, id: \.self) { Text(title($0)).tag($0) }
                }
            } label: {
                Label(title(options[nearest]), systemImage: "chevron.down")
                    .labelStyle(TrailingSymbol())
                    .foregroundStyle(Color(palette.navigation))
                    .font(.inter(.body, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            }
            .accessibilityIdentifier("\(name)-menu")
            .onAppear { frames = [:] }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(name)
        .padding(.horizontal, Space.page)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .simultaneousGesture(along)
        .background(alignment: .bottom) {
            // Past the edges, so the page can come in from the side without showing its end.
            Rectangle().fill(Color(palette.hairline)).frame(height: 0.5).padding(.horizontal, -Space.inset)
        }
        .selectionFeedback(trigger: nearest)
        .onChange(of: chosen, initial: true) { slide.choose(chosen) }
        .onChange(of: touching) {
            // UIKit can take a touch back without ending the drag.
            if !touching { release() }
        }
    }

    private var along: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .named(name))
            .updating($touching) { _, touching, _ in touching = true }
            .onChanged { drag($0) }
            .onEnded {
                drag($0)
                release()
            }
    }

    private func drag(_ value: DragGesture.Value) {
        let x = abs(value.translation.width), y = abs(value.translation.height)
        var grip = grip ?? Grip(start: CGFloat(chosen), along: x > y)
        defer { self.grip = grip }
        guard grip.along, let under = place(of: value.location.x) else { return }
        // It comes to a finger that took hold of another word, rather than jumping there.
        grip.reach = max(grip.reach, min(1, x / 60))
        slide.hold(at: grip.start + (under - grip.start) * grip.reach)
    }

    /// How far along the words `x` is, by their middles.
    private func place(of x: CGFloat) -> CGFloat? {
        let options = options, middles = options.indices.compactMap { frames[$0]?.midX }
        guard middles.count == options.count, let first = middles.first, let last = middles.last else { return nil }
        let way: CGFloat = last < first ? -1 : 1, at = x * way
        guard at > first * way else { return 0 }
        for index in 1..<middles.count where at < middles[index] * way {
            let before = middles[index - 1] * way
            return CGFloat(index - 1) + (at - before) / (middles[index] * way - before)
        }
        return CGFloat(middles.count - 1)
    }

    private func release() {
        grip = nil
        guard let nearest = slide.letGo() else { return }
        letGo = .now
        navigator[keyPath: selection] = options[nearest]
    }
}

/// The mark, which a finger moves without the words being laid out again.
private struct SlidingMark: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var still
    let slide: ListSlide
    let chosen: Int
    let frames: [Int: CGRect]

    var body: some View {
        let place = slide.place(chosen, still: still), from = Int(place), rest = place - CGFloat(from)
        if let a = frames[from] {
            let b = rest > 0 ? frames[from + 1] ?? a : a
            WordMark(left: a.minX + (b.minX - a.minX) * rest, right: a.maxX + (b.maxX - a.maxX) * rest,
                     color: palette.navigation, held: slide.held != nil, still: still)
                .frame(height: WordMark.height)
                // On the line, as the tab bar's is.
                .offset(y: 1)
        }
    }
}

/// One word above a list. The chosen one is ink blue and semibold.
private struct FilterLabel: View {
    @Environment(\.palette) private var palette
    let title: String
    let selected: Bool

    var body: some View {
        // Both weights are laid out, so choosing one never moves its neighbours.
        ZStack {
            Text(title)
                .font(.inter(.body, weight: .semibold))
                .foregroundStyle(Color(palette.navigation))
                .opacity(selected ? 1 : 0)
            Text(title)
                .font(.inter(.body, weight: .medium))
                .foregroundStyle(Color(palette.muted))
                .opacity(selected ? 0 : 1)
        }
        .animation(InklingMotion.touch, value: selected)
        .fixedSize()
        .frame(minHeight: 44)
        // A short word takes its touch from the space beside it, so the words stay evenly apart.
        .contentShape([.interaction, .accessibility], WideEnough())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}

nonisolated private struct WideEnough: Shape {
    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: min(0, (rect.width - 44) / 2), dy: 0))
    }
}

private struct TrailingSymbol: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Space.near) {
            configuration.title
            configuration.icon.font(.inter(.small, weight: .semibold))
        }
    }
}

/// The tab bar's mark under a word, on layers of its own: a list that is slow to draw can't hold up
/// its way there.
private struct WordMark: UIViewRepresentable {
    static let height: CGFloat = 3
    let left: CGFloat
    let right: CGFloat
    let color: UIColor
    let held: Bool
    let still: Bool

    func makeUIView(context: Context) -> Mark { Mark() }

    func updateUIView(_ view: Mark, context: Context) { view.show(self) }

    final class Mark: UIView {
        private let ink = CALayer()
        private var shown: WordMark?

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            accessibilityElementsHidden = true
            ink.anchorPoint = .zero
            ink.cornerRadius = height / 2
            layer.addSublayer(ink)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func show(_ new: WordMark) {
            let old = shown
            shown = new
            withoutActions {
                ink.position = CGPoint(x: new.left, y: 0)
                ink.bounds.size = CGSize(width: new.right - new.left, height: height)
                ink.backgroundColor = new.color.cgColor
            }
            guard let old, new.still || !new.held, old.left != new.left || old.right != new.right else { return }
            if new.still { return layer.crossfade() }
            // The edge going first is quicker than the one it pulls along.
            let onward = new.left + new.right > old.left + old.right
            ink.settle(left: old.left - new.left, onward ? InklingMotion.trailingSpring : InklingMotion.leadingSpring,
                       right: old.right - new.right, onward ? InklingMotion.leadingSpring : InklingMotion.trailingSpring)
        }
    }
}
#endif
