import Foundation

/// Where things stand along the tab bar: Ask in the middle of it, and the tabs in two halves beside
/// it. An odd tab goes before Ask.
nonisolated struct TabRow: Equatable {
    static let ask: CGFloat = 64
    let width: CGFloat
    let count: Int

    /// How many tabs come before Ask.
    var before: Int { (count + 1) / 2 }

    private var half: CGFloat { max(0, (width - Self.ask) / 2) }

    func cell(_ index: Int) -> CGFloat { half / CGFloat(max(1, index < before ? before : count - before)) }

    func middle(_ index: Int) -> CGFloat {
        let first = index < before
        return (first ? 0 : half + Self.ask) + (CGFloat(first ? index : index - before) + 0.5) * cell(index)
    }

    /// `x`, no further out than the middles of the first and the last tab.
    func held(_ x: CGFloat) -> CGFloat { min(middle(count - 1), max(middle(0), x)) }

    func distance(from x: CGFloat, to index: Int) -> CGFloat { abs(x - middle(index)) }

    /// Ask is in the middle, so this is the same read from either side.
    func isAsk(_ x: CGFloat) -> Bool { abs(x - width / 2) < Self.ask / 2 }
}

/// Decide the axis once. A thumb can drift across the row, reverse or leave
/// the screen horizontally. Pulling a full row away cancels until lift.
struct TabScrub {
    private enum Phase { case undecided, horizontal, cancelled }
    private var phase = Phase.undecided
    private(set) var slot: TabSlot?
    private(set) var x: CGFloat = 0

    /// Share the lift between neighbours, easing to rest at each centre.
    /// A slot's hit area and its haptic boundary stay independent of the lift.
    func proximity(to index: Int, in row: TabRow) -> CGFloat? {
        guard slot != nil, row.width > 0 else { return nil }
        let t = max(0, 1 - row.distance(from: row.held(x), to: index) / row.cell(index))
        return t * t * (3 - 2 * t)
    }

    mutating func update(start: CGFloat, translation: CGSize, location: CGFloat, row: TabRow, rtl: Bool, slots: [TabSlot]) {
        guard phase != .cancelled, row.width > 0, !slots.isEmpty else { return }
        // A finger that came down on Ask is Ask's, however it rolls.
        if row.isAsk(start) {
            phase = .cancelled
            return
        }
        let dx = abs(translation.width)
        let dy = abs(translation.height)
        if dy >= 72 || (phase == .undecided && dy > 1.15 * dx) {
            phase = .cancelled
            slot = nil
            return
        }
        guard phase == .horizontal || dx > 1.15 * dy else { return }
        phase = .horizontal
        x = min(row.width, max(0, rtl ? row.width - location : location))
        let nearest = slots.indices.min { row.distance(from: x, to: $0) < row.distance(from: x, to: $1) } ?? 0
        // Follow the finger immediately, but give the label and haptic a few
        // points of tolerance on either side of a divider.
        if let slot, let index = slots.firstIndex(of: slot),
           row.distance(from: x, to: index) < row.distance(from: x, to: nearest) + 8 { return }
        slot = slots[nearest]
    }
}
