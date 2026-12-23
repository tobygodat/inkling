import InklingCore
import XCTest

/// The words over a list and what else narrows the Inbox.
extension PhoneSnapshots {
    @MainActor func testSlideAlongAndNarrowTheInbox() throws {
        guard let base = ProcessInfo.processInfo.environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        let app = launch(data: "\(base)/narrow", demo: true)
        let walking = row(app, "Walking")
        XCTAssertTrue(walking.waitForExistence(timeout: 20))
        sleep(1)
        shoot("light-inbox-line")
        func word(_ name: String) -> XCUIElement { app.buttons["inbox-filter-\(name)"] }
        let line = word("all").frame

        word("newsletters").tap()
        XCTAssertTrue(word("newsletters").wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertTrue(walking.waitForNonExistence(timeout: 3), "its list has the screen")
        sleep(1)
        shoot("light-inbox-newsletters")

        // A finger along the words takes the list with it and settles on the nearest.
        let start = word("newsletters").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: word("saved").coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)),
                    withVelocity: 200, thenHoldForDuration: 0.2)
        XCTAssertTrue(word("saved").wait(for: \.isSelected, toEqual: true, timeout: 3), "the nearest word is chosen")
        XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 3))

        walking.swipeUp()
        XCTAssertEqual(word("all").frame.minY, line.minY, accuracy: 1, "the words stay put while the list scrolls")
        walking.swipeDown()
        word("all").tap()

        app.buttons["filter"].tap()
        let unread = app.buttons["filter-unread"]
        XCTAssertTrue(unread.wait(for: \.isHittable, toEqual: true, timeout: 5))
        sleep(1)
        shoot("light-inbox-filters")
        unread.tap()
        let sources = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'filter-source-'"))
        XCTAssertGreaterThan(sources.count, 0, "the sites in the Inbox are offered")
        let site = String(sources.element(boundBy: 0).identifier.dropFirst("filter-source-".count))
        sources.element(boundBy: 0).tap()
        sleep(1)
        shoot("light-inbox-filters-on")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        let chip = app.buttons["filter-chip-\(site)"]
        XCTAssertTrue(chip.wait(for: \.isHittable, toEqual: true, timeout: 5), "what is on shows over the list")
        sleep(1)
        shoot("light-inbox-narrowed")
        chip.tap()
        XCTAssertTrue(chip.waitForNonExistence(timeout: 3))
        app.buttons["filter-chip-Unread"].tap()
        XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 3))

        // A tap on Ask that rolls to the side is about the page it was on, not a slide to another tab.
        walking.tap()
        let ask = app.buttons["ask"], panel = app.otherElements["ask-panel"]
        XCTAssertTrue(ask.wait(for: \.label, toEqual: "Ask about Walking", timeout: 5))
        sleep(1)
        let middle = ask.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for roll in [14.0, -14] {
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: roll, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.1)
            XCTAssertTrue(panel.waitForExistence(timeout: 3), "a rolling tap opens Ask")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            XCTAssertTrue(panel.waitForNonExistence(timeout: 3))
            XCTAssertEqual(ask.label, "Ask about Walking", "and leaves the page open")
        }
        app.terminate()

        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXL"]
        app.launch()
        XCTAssertTrue(word("all").waitForExistence(timeout: 20), "one text size up, the words still fit on the line")
        sleep(1)
        shoot("light-inbox-line-larger")
        app.terminate()
    }

    /// An article saved without its site's icon gets it the next time the app is open, and nothing else changes.
    @MainActor func testAMissingIconComesByItself() throws {
        guard let base = ProcessInfo.processInfo.environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        let server = try SharedPageServer()
        defer { server.stop() }
        for _ in 0..<50 where server.port == nil { usleep(50_000) }
        let port = try XCTUnwrap(server.port)
        server.restore()
        let dir = "\(base)/icons"
        let app = launch(data: dir, demo: false)
        app.buttons["add"].tap()
        let field = app.textFields["link"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("http://127.0.0.1:\(port)/guide")
        app.buttons["save"].tap()
        XCTAssertTrue(row(app, "Reading the shore").waitForExistence(timeout: 10))
        let old = try XCTUnwrap(Library.open(data: dir).items().first)
        XCTAssertNil(old.icon)
        shoot("light-icon-missing")
        app.terminate()

        server.showArtwork(true)
        let again = launch(data: dir, demo: false, finishing: true)
        XCTAssertTrue(row(again, "Reading the shore").waitForExistence(timeout: 10))
        let come = NSPredicate { _, _ in (try? Library.open(data: dir).items().first?.icon) != nil }
        wait(for: [XCTNSPredicateExpectation(predicate: come, object: nil)], timeout: 15)
        let new = try XCTUnwrap(Library.open(data: dir).items().first)
        XCTAssertEqual([new.id, new.title], [old.id, old.title])
        XCTAssertEqual(new.added, old.added)
        XCTAssertEqual(new.progress, old.progress)
        sleep(1)
        shoot("light-icon-found")
        again.terminate()
    }
}
