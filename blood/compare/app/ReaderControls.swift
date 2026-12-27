import XCTest

/// The reader portion of the journeys, independent of the other lanes'
/// Profile, Inbox and Ask UI. Keep the original journeys as the full proof.
final class ReaderControls: XCTestCase {
    @MainActor func testLinkedFootnote() throws {
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_APPEARANCE": "light",
            "INKLING_SNAPSHOTS": "YES", "INKLING_DEMO": "bundled",
            "INKLING_FIXTURES": try XCTUnwrap(ProcessInfo.processInfo.environment["INKLING_FIXTURES"]),
            "INKLING_DATA_DIR": NSTemporaryDirectory() + UUID().uuidString]
        app.launch()
        defer { app.terminate() }
        let library = app.otherElements["tab-bar"].buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 12))
        library.tap()
        app.buttons["item-Walden"].tap()
        let mark = app.textViews["reader"].links["1"].firstMatch
        XCTAssertTrue(mark.wait(for: \.isHittable, toEqual: true, timeout: 10))
        mark.tap()
        let note = app.descendants(matching: .any)["reference-note"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertTrue(note.label.contains("Written at the pond in the spring of 1846."))
        app.buttons["close-reference"].tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 3))
    }

    @MainActor func testShortFlicksMoveTheBars() throws {
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_APPEARANCE": "light",
            "INKLING_SNAPSHOTS": "YES", "INKLING_DEMO": "bundled",
            "INKLING_DATA_DIR": NSTemporaryDirectory() + UUID().uuidString]
        app.launch()
        defer { app.terminate() }
        let article = app.buttons["item-An Apology for Idlers"]
        XCTAssertTrue(article.waitForExistence(timeout: 12))
        article.tap()
        let reader = app.textViews["reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 10))
        sleep(1)
        let inbox = app.buttons["tab-inbox"]
        let middle = reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        for _ in 0..<2 {
            XCTAssertTrue(inbox.isHittable)
            middle.press(forDuration: 0, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -48)), withVelocity: 1600, thenHoldForDuration: 0)
            XCTAssertTrue(inbox.wait(for: \.isHittable, toEqual: false, timeout: 4), "a flick on through the page folds the bars")
            middle.press(forDuration: 0, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 64)), withVelocity: 1600, thenHoldForDuration: 0)
            XCTAssertTrue(inbox.wait(for: \.isHittable, toEqual: true, timeout: 4), "a flick back brings them out")
        }
    }

    @MainActor func testASmallPullKeepsTheBarsHidden() throws {
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_APPEARANCE": "light",
            "INKLING_SNAPSHOTS": "YES", "INKLING_DEMO": "bundled",
            "INKLING_DATA_DIR": NSTemporaryDirectory() + UUID().uuidString]
        app.launch()
        defer { app.terminate() }
        let article = app.buttons["item-Walking"].firstMatch
        XCTAssertTrue(article.waitForExistence(timeout: 12))
        article.tap()
        let reader = app.textViews["reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 10))
        sleep(1)
        let inbox = app.buttons["tab-inbox"]
        let spot = reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
        spot.tap()
        XCTAssertTrue(inbox.wait(for: \.isHittable, toEqual: false, timeout: 4))
        for rest in [0.25, 0] {
            spot.press(forDuration: 0.05, thenDragTo: spot.withOffset(CGVector(dx: 0, dy: 32)), withVelocity: .slow, thenHoldForDuration: rest)
            sleep(1)
            XCTAssertFalse(inbox.isHittable, "a small pull at the top respects a deliberate hide")
        }
    }

    @MainActor func testReaderControls() throws {
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_APPEARANCE": "light",
            "INKLING_SNAPSHOTS": "YES", "INKLING_DEMO": "bundled",
            "INKLING_DATA_DIR": NSTemporaryDirectory() + UUID().uuidString]
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        app.launch()
        defer { app.terminate() }
        let article = app.buttons["item-An Apology for Idlers"]
        XCTAssertTrue(article.waitForExistence(timeout: 12))
        article.tap()
        let reader = app.textViews["reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertFalse(app.buttons["ask"].exists)
        for id in ["place", "appearance"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(min(button.frame.width, button.frame.height), 43.999, id)
        }
        let tabs = app.otherElements["tab-bar"]
        tabs.buttons["Appearance"].tap()
        let controls = app.buttons["reader-controls"]
        XCTAssertTrue(controls.waitForExistence(timeout: 4))
        controls.tap()
        app.buttons["Tap only"].tap()
        app.buttons["tone-night"].tap()
        XCTAssertEqual(controls.value as? String, "Tap only")
        let link = app.switches["match-paper"].firstMatch
        XCTAssertTrue(link.wait(for: \.isHittable, toEqual: true, timeout: 3))
        link.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(link.value as? String, "1")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "iphone-dark-matching-tabs"
        shot.lifetime = .keepAlways
        add(shot)
        tabs.buttons["Inbox"].tap()
        reader.swipeUp(velocity: .slow)
        sleep(1)
        XCTAssertTrue(app.buttons["appearance"].isHittable)
        // Both choices outlive this app's data folder. Put them back for the next journey.
        tabs.buttons["Appearance"].tap()
        XCTAssertTrue(link.wait(for: \.isHittable, toEqual: true, timeout: 3))
        link.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(link.value as? String, "0")
        controls.tap()
        app.buttons["Automatic"].tap()
        XCTAssertEqual(controls.value as? String, "Automatic")
        tabs.buttons["Inbox"].tap()
        reader.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.62)).press(forDuration: 1.2)
        let mark = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Highlight")).firstMatch
        XCTAssertTrue(mark.waitForExistence(timeout: 5))
        mark.tap()
        sleep(2)
        app.buttons["place"].tap()
        XCTAssertTrue(app.buttons["passage"].firstMatch.waitForExistence(timeout: 5))
    }
}
