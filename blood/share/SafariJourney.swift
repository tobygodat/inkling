import XCTest

extension FoundationJourney {
    @MainActor func testSafariShare() throws {
        continueAfterFailure = false
        let server = try SharedPageServer()
        defer { server.stop() }
        for _ in 0..<100 where server.port == nil { usleep(50_000) }
        let port = try XCTUnwrap(server.port)
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/pools"))
        let dir = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_DATA_DIR": dir.path, "INKLING_FAKE_AI": "1",
                                 "INKLING_TEST_SHARE": "1", "INKLING_SNAPSHOTS": "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 15))
        server.restore()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCUIDevice.shared.system.open(url)
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 30))
        let title = "Notes from the tidal pools"
        let heading = safari.webViews.staticTexts[title].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 45), safari.debugDescription)
        capture("safari")
        func tapCenter(_ element: XCUIElement) {
            let frame = element.frame
            safari.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
        }
        let share = safari.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Share'")).firstMatch
        let tip = safari.staticTexts["View Bookmarks, Share Menu, and Open Tabs"]
        for _ in 0..<3 {
            if share.exists { break }
            if tip.exists { tapCenter(safari.buttons["xmark.circle.fill"]) }
            let menu = safari.buttons["MoreMenuButton"]
            XCTAssertTrue(menu.waitForExistence(timeout: 10), safari.debugDescription)
            tapCenter(menu)
            if share.waitForExistence(timeout: 4) { break }
        }
        capture("safari-menu")
        XCTAssertTrue(share.exists, safari.debugDescription)
        tapCenter(share)
        let target = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'Inkling QA'")).firstMatch
        if !target.waitForExistence(timeout: 15) {
            capture("safari-sheet")
            let more = safari.buttons.matching(NSPredicate(format: "label == 'More' AND identifier != 'MoreMenuButton'")).firstMatch
            XCTAssertTrue(more.exists, safari.debugDescription)
            more.tap()
        }
        XCTAssertTrue(target.waitForExistence(timeout: 10), safari.debugDescription)
        capture("safari-activities")
        target.tap()
        let save = safari.buttons["share-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 25), safari.debugDescription)
        XCTAssertEqual(save.label, "Save to Inbox")
        capture("safari-share")
        server.disconnect()
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 8))
        app.activate()
        let retry = app.buttons["share-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 30), app.debugDescription)
        capture("queued")
        let article = app.buttons["item-\(title)"]
        XCTAssertFalse(article.exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(retry.waitForExistence(timeout: 30), app.debugDescription)
        server.restore()
        retry.tap()
        XCTAssertTrue(article.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(retry.waitForNonExistence(timeout: 5))
        capture("retried")
        app.terminate()
        server.disconnect()
        app.launch()
        XCTAssertTrue(article.waitForExistence(timeout: 15))
        XCTAssertFalse(retry.waitForExistence(timeout: 3))
        let data = try Data(contentsOf: dir.appending(path: "library/library.json"))
        let index = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let books = try XCTUnwrap(index["books"] as? [[String: Any]])
        XCTAssertEqual(books.map { $0["title"] as? String }, [title])
        capture("reopened")
    }
}
