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
        if !heading.waitForExistence(timeout: 5) {
            capture("safari-start")
            for button in ["Continue", "Not Now", "Done"] where safari.buttons[button].exists {
                safari.buttons[button].tap()
            }
        }
        XCTAssertTrue(heading.waitForExistence(timeout: 10), safari.debugDescription)
        capture("safari")
        let share = safari.buttons["Share"].firstMatch
        if !share.exists {
            safari.buttons["More"].firstMatch.tap()
        }
        XCTAssertTrue(share.waitForExistence(timeout: 5), safari.debugDescription)
        share.tap()
        let target = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'Inkling QA'")).firstMatch
        if !target.waitForExistence(timeout: 6) {
            safari.buttons["More"].firstMatch.tap()
        }
        XCTAssertTrue(target.waitForExistence(timeout: 5), safari.debugDescription)
        target.tap()
        let save = safari.buttons["share-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10), safari.debugDescription)
        XCTAssertEqual(save.label, "Save to Inbox")
        capture("safari-share")
        server.disconnect()
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 8))
        app.activate()
        let retry = app.buttons["share-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 15), app.debugDescription)
        capture("queued")
        let article = app.buttons["item-\(title)"]
        XCTAssertFalse(article.exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(retry.waitForExistence(timeout: 15))
        server.restore()
        retry.tap()
        XCTAssertTrue(article.waitForExistence(timeout: 15), app.debugDescription)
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
