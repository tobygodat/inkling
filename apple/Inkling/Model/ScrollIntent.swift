import Foundation

/// Net travel from the furthest point in this gesture. Small corrections subtract
/// from the distance instead of accumulating or cancelling a deliberate swipe.
struct ScrollIntent {
    private var travel: CGFloat = 0

    mutating func hidden(after delta: CGFloat, currently hidden: Bool) -> Bool {
        travel = hidden ? min(0, travel + delta) : max(0, travel + delta)
        // Make room after about two lines. Reading back a line should still feel safe.
        guard hidden ? travel <= -88 : travel >= 56 else { return hidden }
        travel = 0
        return !hidden
    }
}

#if os(iOS)
enum ReaderControls: String, CaseIterable {
    case automatic, tap, visible

    var detail: String {
        switch self {
        case .automatic: "Scroll down to hide the bars. Scroll back or tap the page to show them."
        case .tap: "Tap the page to hide or show the bars. Scrolling leaves them in place."
        case .visible: "The bars stay on screen as you read."
        }
    }

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .tap: "Tap only"
        case .visible: "Always visible"
        }
    }
}
#endif
