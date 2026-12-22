import SwiftUI

/// Gaps and insets on iPhone, by what they hold apart.
nonisolated enum Space {
    /// A line and the line that belongs to it.
    static let tight: CGFloat = 4
    /// A symbol and its words.
    static let near: CGFloat = 8
    /// Things in a row, and the air above and below a row's words.
    static let row: CGFloat = 12
    /// Inside a filled shape: a card, a field, a button.
    static let inset: CGFloat = 16
    /// The page's edge, where every list, bar and sheet starts its words.
    static let page: CGFloat = 20
    /// One group and the next.
    static let group: CGFloat = 24
    /// Under the last row of a page.
    static let end: CGFloat = 32

    /// The least height of a settings row, a finger's 44 and a little air.
    static let rowHeight: CGFloat = 48
}

/// Corners on iPhone. Controls are capsules and circles. A corner inside another is the outer one
/// less the gap between them: `Corner.card - Space.tight`.
nonisolated enum Corner {
    /// Covers and small marks.
    static let mark: CGFloat = 4
    /// Cards, fields and pictures.
    static let card: CGFloat = 12
    /// A sheet that floats at the foot of the screen, inside the glass's own corners.
    static let sheet: CGFloat = 30
}

/// The only see-through things. Anything else that looks faint is a palette colour.
nonisolated enum Opacity {
    static let pressed = 0.86
    static let disabled = 0.4
    /// An accent behind its own symbol.
    static let wash = 0.12
}

nonisolated extension BinaryFloatingPoint {
    /// The Mac's own value where its denser window has one: `Space.page.mac(16)`.
    func mac(_ value: Self) -> Self {
        #if os(macOS)
        value
        #else
        self
        #endif
    }
}
