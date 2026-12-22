#if os(iOS)
import SwiftUI
import UIKit

/// How far each tab is from its list (0) into the page it opened (1), and how much of that page
/// has been read. The title, the bars and the tab line all follow this one number, so a swipe can
/// hold them anywhere and a tap can turn them round halfway.
///
/// It moves every frame, so it isn't observable: a listener moves its own layers and no SwiftUI
/// body runs again.
final class PageTravel {
    struct Position: Equatable {
        var page: CGFloat = 0
        var read: CGFloat = 0
    }

    private struct Flight {
        var target: CGFloat
        var velocity: CGFloat
    }

    private struct Listener {
        weak var owner: AnyObject?
        let heard: (TabSlot, Position) -> Void
    }

    /// A journey slows the travel down to catch it on the way.
    private static let pace = ProcessInfo.processInfo.environment["INKLING_PAGE_PACE"].flatMap(Double.init) ?? 1

    private var positions: [TabSlot: Position] = [:]
    private var flights: [TabSlot: Flight] = [:]
    private var listeners: [Listener] = []
    private var link: CADisplayLink?

    subscript(slot: TabSlot) -> Position { positions[slot] ?? Position() }

    func isMoving(_ slot: TabSlot) -> Bool { flights[slot] != nil }

    /// Calls `heard` with each tab's position whenever it changes, and once more when it comes to
    /// rest, for as long as `owner` lives.
    func listen(_ owner: AnyObject, _ heard: @escaping (TabSlot, Position) -> Void) {
        listeners.append(Listener(owner: owner, heard: heard))
    }

    /// Springs to the page or back to the list from wherever it is, keeping its speed.
    /// `velocity` is a finger's, in pages a second.
    func go(toPage: Bool, in slot: TabSlot, velocity: CGFloat? = nil) {
        let target: CGFloat = toPage ? 1 : 0
        guard self[slot].page != target || flights[slot] != nil else { return }
        guard !UIAccessibility.isReduceMotionEnabled else { return place(at: target, in: slot) }
        flights[slot] = Flight(target: target, velocity: velocity ?? flights[slot]?.velocity ?? 0)
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Puts it exactly at `page`, as a finger holding it does.
    func place(at page: CGFloat, in slot: TabSlot) {
        flights[slot] = nil
        move(slot) { $0.page = min(1, max(0, page)) }
    }

    /// A tab that comes back later starts at its list.
    func forget(_ slot: TabSlot) {
        flights[slot] = nil
        positions[slot] = nil
    }

    func setRead(_ read: CGFloat, in slot: TabSlot) {
        move(slot) { $0.read = min(1, max(0, read)) }
    }

    private func move(_ slot: TabSlot, _ change: (inout Position) -> Void) {
        let old = self[slot]
        var new = old
        change(&new)
        guard new != old else { return }
        positions[slot] = new
        tell(slot)
    }

    private func tell(_ slot: TabSlot) {
        listeners.removeAll { $0.owner == nil }
        for listener in listeners { listener.heard(slot, self[slot]) }
    }

    @objc private func tick(_ link: CADisplayLink) {
        // A dropped frame moves on by one, rather than jumping by the time it lost.
        let step = min(1.0 / 30, link.targetTimestamp - link.timestamp) * Self.pace
        for (slot, flight) in flights {
            var page = self[slot].page
            var velocity = flight.velocity
            InklingMotion.pageSpring.update(value: &page, velocity: &velocity, target: flight.target, deltaTime: step)
            page = min(1, max(0, page))
            // A fast swipe reaches the end with speed to spare, and has nowhere further to go.
            let past = page == flight.target
            if past || abs(page - flight.target) < 0.0015 && abs(velocity) < 0.02 {
                flights[slot] = nil
                positions[slot, default: Position()].page = flight.target
                tell(slot)
            } else {
                flights[slot]?.velocity = velocity
                move(slot) { $0.page = page }
            }
        }
        if flights.isEmpty {
            link.invalidate()
            self.link = nil
        }
    }
}
#endif
