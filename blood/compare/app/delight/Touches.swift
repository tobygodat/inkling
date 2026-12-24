import XCTest

/// A finger as XCTest's own synthesiser sends it, at exact times. XCUICoordinate waits more than half
/// a second between taps, so it never catches a move midway.
@MainActor struct Finger {
    private let path: NSObject

    init(at point: CGPoint, after start: TimeInterval = 0) {
        let made = (NSClassFromString("XCPointerEventPath") as! NSObject.Type).perform(NSSelectorFromString("alloc"))!.takeUnretainedValue() as! NSObject
        let make = NSSelectorFromString("initForTouchAtPoint:offset:")
        typealias Make = @convention(c) (NSObject, Selector, CGPoint, TimeInterval) -> NSObject
        path = unsafeBitCast(made.method(for: make), to: Make.self)(made, make, point, start)
    }

    func lift(at time: TimeInterval) {
        let lift = NSSelectorFromString("liftUpAtOffset:")
        typealias Lift = @convention(c) (NSObject, Selector, TimeInterval) -> Void
        unsafeBitCast(path.method(for: lift), to: Lift.self)(path, lift, time)
    }

    static func tap(_ point: CGPoint, at time: TimeInterval) -> Finger {
        let finger = Finger(at: point, after: time)
        finger.lift(at: time + 0.05)
        return finger
    }

    /// The synthesiser sends taps in one record together, whatever their times, so each has its own.
    static func taps(_ points: [CGPoint], apart: TimeInterval, in test: XCTestCase) {
        for point in points {
            send([.tap(point, at: 0)], in: test)
            usleep(useconds_t(apart * 1_000_000))
        }
    }

    static func send(_ fingers: [Finger], in test: XCTestCase) {
        let made = (NSClassFromString("XCSynthesizedEventRecord") as! NSObject.Type).perform(NSSelectorFromString("alloc"))!.takeUnretainedValue() as! NSObject
        let record = made.perform(NSSelectorFromString("initWithName:"), with: "Fingers")!.takeUnretainedValue() as! NSObject
        for finger in fingers { record.perform(NSSelectorFromString("addPointerEventPath:"), with: finger.path) }
        let sender = XCUIDevice.shared.value(forKey: "eventSynthesizer") as! NSObject
        let send = NSSelectorFromString("synthesizeEvent:completion:")
        typealias Send = @convention(c) (NSObject, Selector, NSObject, @escaping @convention(block) (Bool, NSError?) -> Void) -> Void
        let sent = test.expectation(description: "touches sent")
        unsafeBitCast(sender.method(for: send), to: Send.self)(sender, send, record) { @Sendable ok, error in
            if !ok { print("touches refused", error as Any) }
            sent.fulfill()
        }
        test.wait(for: [sent], timeout: 15)
    }
}
