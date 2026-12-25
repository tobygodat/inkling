import XCTest

/// The way into a page and back out of it, held, turned round and let go by a finger.
extension PhoneSnapshots {
    /// Touches go through SpringBoard by screen position: they don't wait for the app to come to
    /// rest, so they can land while a page is on its way.
    @MainActor private func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        XCUIApplication(bundleIdentifier: "com.apple.springboard").coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    @MainActor private func swipe(from: CGFloat, to: CGFloat, at y: CGFloat = 0.6, hold: TimeInterval = 0.4) {
        point(from, y).press(forDuration: 0.05, thenDragTo: point(to, y), withVelocity: 500, thenHoldForDuration: hold)
    }

    /// The page is up, alone, and at the place it was left at: to the pixel while it stayed open,
    /// and to the line once it has been closed, which is how the place is kept.
    @MainActor private func assertReading(_ app: XCUIApplication, at place: String, _ lines: [Bool], reopened: Bool = false, _ message: String) {
        sleep(2)
        XCTAssertEqual(self.place(app), place, "\(message): the place is kept")
        XCTAssertTrue(app.buttons["appearance"].isHittable, "\(message): the page is there")
        XCTAssertEqual(app.buttons["ask"].label, "Ask about Walking", "\(message): Ask is the page's")
        let now = inkRows(), line = reopened ? 100 : 0
        let shift = (-line...line).first { mismatch(Array(lines.dropFirst(max(0, $0)).dropLast(max(0, -$0))), Array(now.dropFirst(max(0, -$0)).dropLast(max(0, $0)))) <= 6 }
        XCTAssertNotNil(shift, "\(message): the same lines are on the page, where they were")
    }

    /// The list is back, with nothing left of the page.
    @MainActor private func assertList(_ app: XCUIApplication, _ title: String, _ message: String) {
        XCTAssertTrue(app.buttons["ask"].wait(for: \.label, toEqual: "Ask", timeout: 5), "\(message): Ask is the list's again")
        XCTAssertTrue(row(app, title).wait(for: \.isHittable, toEqual: true, timeout: 5), "\(message): the row is back")
        XCTAssertTrue(app.textViews["reader"].waitForNonExistence(timeout: 5), "\(message): the page is gone")
        XCTAssertTrue(app.navigationBars.buttons["open-profile"].isHittable, "\(message): the list's own bar is back")
    }

    @MainActor func testSwipeAPageBackAndTurnItRound() throws {
        guard let base = ProcessInfo.processInfo.environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        var app = launch(data: "\(base)/pages", demo: true)
        let walking = row(app, "Walking")
        XCTAssertTrue(walking.waitForExistence(timeout: 20))
        walking.tap()
        XCTAssertTrue(app.buttons["appearance"].waitForExistence(timeout: 10))
        sleep(1)
        // Read on, so there is a place to lose.
        point(0.5, 0.75).press(forDuration: 0.05, thenDragTo: point(0.5, 0.2), withVelocity: .slow, thenHoldForDuration: 0.4)
        point(0.5, 0.75).press(forDuration: 0.05, thenDragTo: point(0.5, 0.2), withVelocity: .slow, thenHoldForDuration: 0.4)
        sleep(1)
        let start = place(app), lines = inkRows()
        shoot("light-page-title-in-the-bar")

        swipe(from: 0.01, to: 0.36)
        assertReading(app, at: start, lines, "after a swipe let go before halfway")
        swipe(from: 0.3, to: 0.62)
        assertReading(app, at: start, lines, "after one from the middle of the page")

        swipe(from: 0.01, to: 0.9)
        assertList(app, "Walking", "after a swipe all the way")
        row(app, "Walking").tap()
        assertReading(app, at: start, lines, reopened: true, "opened again")
        swipe(from: 0.25, to: 0.95)
        assertList(app, "Walking", "after a swipe from the middle")

        // The pushes beside it are still the system's.
        app.navigationBars.buttons["open-profile"].tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
        app.buttons["profile-sources"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Sources"].waitForExistence(timeout: 5))
        swipe(from: 0.01, to: 0.9)
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5), "Sources swipes back to Profile")
        swipe(from: 0.01, to: 0.9)
        assertList(app, "Walking", "after Profile")
        app.terminate()

        // Slow enough to be caught on the way.
        app = launch(data: "\(base)/pages", demo: true, pace: 0.12)
        XCTAssertTrue(row(app, "Walking").waitForExistence(timeout: 20))
        let tapped = row(app, "Walking").frame, screen = app.frame
        let title = point(0.3, tapped.midY / screen.height)
        title.tap()
        sleep(1)
        shoot("light-page-on-its-way")
        swipe(from: 0.2, to: 0.95)
        assertList(app, "Walking", "an opening swiped back on the way")

        title.tap()
        usleep(2_500_000)
        // Its own way back is there to tap before it has landed.
        point(38 / screen.width, 81 / screen.height).tap()
        assertList(app, "Walking", "an opening turned round by its back button")

        title.tap()
        XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 10))
        sleep(6)
        assertReading(app, at: start, lines, reopened: true, "opened after all that")
        point(38 / screen.width, 81 / screen.height).tap()
        usleep(3_000_000)
        title.tap()
        sleep(7)
        assertReading(app, at: start, lines, reopened: true, "a way back turned round by its row")
        app.terminate()

        scrollARowUnderTheSwipe(data: "\(base)/pages-row")
    }

    /// A row that has been scrolled along goes back to its start before the page does.
    @MainActor private func scrollARowUnderTheSwipe(data: String) {
        let app = launch(data: data, demo: true, largeType: true)
        XCTAssertTrue(row(app, "Walking").waitForExistence(timeout: 20))
        app.buttons["tab-writing"].tap()
        let draft = app.buttons["doc-On Keeping a Quiet Desk"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        draft.tap()
        let editor = app.textViews["editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        sleep(1)
        let ask = app.buttons["ask"], foot = ask.frame.minY
        point(0.35, 0.4).tap()
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        sleep(1)
        point(0.35, 0.4).doubleTap()
        sleep(1)
        done.tap()
        XCTAssertTrue(ask.wait(for: \.frame.minY, toEqual: foot, timeout: 5), "the page takes the keyboard's room back")
        ask.tap()
        let find = app.buttons["suggest-findWord"]
        XCTAssertTrue(find.waitForExistence(timeout: 5))
        find.tap()
        let wording = app.buttons["✓ hushed"]
        XCTAssertTrue(wording.waitForExistence(timeout: 15))
        sleep(1)
        let start = wording.frame.minX, y = wording.frame.midY / app.frame.height
        swipe(from: 0.9, to: 0.4, at: y)
        XCTAssertLessThan(wording.frame.minX, start - 15, "the wordings run past the edge")
        swipe(from: 0.4, to: 0.95, at: y)
        sleep(1)
        XCTAssertTrue(wording.exists, "the draft stays open with its wordings")
        XCTAssertEqual(wording.frame.minX, start, accuracy: 1, "the row went back to its start")
        swipe(from: 0.2, to: 0.95, at: y)
        XCTAssertTrue(draft.wait(for: \.isHittable, toEqual: true, timeout: 5), "at its start, the page goes back")
        app.terminate()
    }
}
