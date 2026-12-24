import XCTest

/// The same untouched library and the same actions in both executables.
extension PhoneSnapshots {
    @MainActor func testEmptySections() throws {
        let base = try XCTUnwrap(ProcessInfo.processInfo.environment["INKLING_SNAP_DATA"])
        let app = XCUIApplication()
        app.launchEnvironment = [
            "INKLING_DATA_DIR": "\(base)/empty", "INKLING_SNAPSHOTS": "YES",
            "INKLING_FAKE_AI": "1", "INKLING_APPEARANCE": "light"
        ]
        app.launch()
        func capture(_ name: String, _ title: String) {
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch.waitForExistence(timeout: 5), title)
            usleep(550_000)
            shoot("empty-\(name)")
        }
        capture("inbox", "Nothing to read yet")
        for (filter, title) in [("progress", "No unfinished articles"), ("newsletters", "Newsletters and feeds"), ("feeds", "Newsletters and feeds")] {
            let id = filter == "progress" && app.buttons["inbox-filter-inProgress"].exists ? "inProgress" : filter
            app.buttons["inbox-filter-\(id)"].tap()
            capture(filter, title)
        }
        app.buttons["tab-library"].tap()
        capture("library", "Your library is empty")
        for (filter, title) in [("reading", "Nothing in progress"), ("finished", "No finished books"), ("archived", "No archived books")] {
            app.buttons["library-filter-\(filter)"].tap()
            capture(filter, title)
        }
        app.buttons["tab-writing"].tap()
        capture("writing", "Nothing written yet")
        app.buttons["tab-inbox"].tap()
        app.buttons["Open Profile"].tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
    }
}
