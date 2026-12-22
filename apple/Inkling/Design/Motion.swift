import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Four speeds, picked by what moves. Each is a critically damped spring, so nothing bounces and
/// a second tap turns any of them round where it is.
enum InklingMotion {
    /// A finger on a control: presses, pills, small crossfades.
    static let touchSpring = Spring(duration: 0.12, bounce: 0)
    /// Something finding its place on the same page: the tab mark, a thumb, bars folding, a row.
    static let placeSpring = Spring(duration: 0.30, bounce: 0)
    /// The tab line's two edges: the one going first is quicker than the one it pulls along.
    static let leadingSpring = Spring(duration: 0.24, bounce: 0)
    static let trailingSpring = Spring(duration: 0.36, bounce: 0)
    /// The paper changing under the words.
    static let paperDuration = 0.36
    /// Going into a page and coming back.
    static let pageSpring = Spring(duration: 0.44, bounce: 0)

    static let touch = Animation.spring(touchSpring)
    static let place = Animation.spring(placeSpring)
    /// The Mac's wash, from its toolbar. The iPhone's is an `InkMask`.
    static let paper = Animation.timingCurve(0.36, 0.08, 0.78, 0.42, duration: paperDuration)
    /// Reduce Motion's crossfade, in place of anything that travels.
    static let reduced = Animation.easeOut(duration: reducedDuration)
    static let reducedDuration = 0.15

    /// How much of a tab's page is there from its first frame. From nothing, every change of tab
    /// would blink through an empty page.
    static let arriving = 0.4
}

#if os(iOS)
extension UIViewPropertyAnimator {
    convenience init(_ spring: Spring) {
        self.init(duration: spring.duration, timingParameters: UISpringTimingParameters(duration: spring.duration, bounce: spring.bounce))
    }
}
#endif
