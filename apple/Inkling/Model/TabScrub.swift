import Foundation

/// Decide the axis once. A thumb can drift across the row, reverse or leave
/// the screen horizontally. Pulling a full row away cancels until lift.
struct TabScrub {
    private enum Phase { case undecided, horizontal, cancelled }
    private var phase = Phase.undecided
    private(set) var slot: TabSlot?
    private(set) var x: CGFloat = 0

    /// Share the lift between neighbours, easing to rest at each centre.
    /// A slot's hit area and its haptic boundary stay independent of the lift.
    func proximity(to index: Int, count: Int, cell: CGFloat) -> CGFloat? {
        guard slot != nil, cell > 0 else { return nil }
        let position = min(CGFloat(count - 1), max(0, x / cell - 0.5))
        let t = max(0, 1 - abs(position - CGFloat(index)))
        return t * t * (3 - 2 * t)
    }

    mutating func update(translation: CGSize, location: CGFloat, width: CGFloat, rtl: Bool, slots: [TabSlot]) {
        guard phase != .cancelled, width > 0, !slots.isEmpty else { return }
        let dx = abs(translation.width)
        let dy = abs(translation.height)
        if dy >= 72 || (phase == .undecided && dy > 1.15 * dx) {
            phase = .cancelled
            slot = nil
            return
        }
        guard phase == .horizontal || dx > 1.15 * dy else { return }
        phase = .horizontal
        x = min(width, max(0, rtl ? width - location : location))
        let cell = width / CGFloat(slots.count)
        // Follow the finger immediately, but give the label and haptic a few
        // points of tolerance on either side of a divider.
        if let slot, let index = slots.firstIndex(of: slot),
           abs(x - (CGFloat(index) + 0.5) * cell) < cell / 2 + 4 { return }
        slot = slots[min(Int(x / cell), slots.count - 1)]
    }
}
