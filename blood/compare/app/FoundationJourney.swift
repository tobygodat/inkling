import XCTest

final class FoundationJourney: XCTestCase {
    @MainActor func testFoundation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let fixtures = ProcessInfo.processInfo.environment["INKLING_FIXTURES"] ?? ""
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_APPEARANCE": "light",
                                 "INKLING_SNAPSHOTS": "YES", "INKLING_DEMO": "bundled", "INKLING_FIXTURES": fixtures,
                                 "INKLING_DATA_DIR": NSTemporaryDirectory() + UUID().uuidString]
        app.launch()
        let walking = app.buttons["item-Walking"]
        XCTAssertTrue(walking.waitForExistence(timeout: 15))
        capture("inbox")
        let dock = app.otherElements["tab-bar"]
        // Its line and captions are buttons to XCUITest too, but have no name.
        XCTAssertEqual(dock.buttons.matching(NSPredicate(format: "identifier != ''")).count, 5)
        for id in ["tab-inbox", "tab-library", "ask", "tab-writing", "tab-pin-appearance"] {
            let frame = app.buttons[id].frame
            XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 44)
        }
        app.buttons["tab-library"].tap()
        XCTAssertTrue(app.buttons["item-Walden"].waitForExistence(timeout: 3))
        app.buttons["tab-inbox"].tap()
        XCTAssertTrue(walking.waitForExistence(timeout: 3))
        walking.tap()
        sleep(1)

        let back = app.buttons["BackButton"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        sleep(1)
        capture("detail")
        let start = app.coordinate(withNormalizedOffset: .init(dx: 0.02, dy: 0.3))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.29, dy: 0.3)), withVelocity: 240, thenHoldForDuration: 0.5)
        sleep(1)
        XCTAssertTrue(back.isHittable)
        back.tap()
        XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        app.terminate()
        app.launchEnvironment["INKLING_PAGE_PACE"] = "0.12"
        app.launch()
        XCTAssertTrue(walking.waitForExistence(timeout: 10))
        walking.tap()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        sleep(1)
        capture("in-flight")
        system.coordinate(withNormalizedOffset: .init(dx: 0.20, dy: 0.3)).press(forDuration: 0.05, thenDragTo: system.coordinate(withNormalizedOffset: .init(dx: 0.94, dy: 0.3)), withVelocity: 500, thenHoldForDuration: 0.4)
        XCTAssertTrue(back.waitForNonExistence(timeout: 8))
        XCTAssertTrue(walking.isHittable)
        app.terminate()
        app.launchEnvironment["INKLING_PAGE_PACE"] = "1"
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(walking.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(walking.frame.height, 120)
        capture("largest")
        walking.tap()
        sleep(1)

        XCTAssertTrue(back.waitForExistence(timeout: 5))
        sleep(1)
        capture("largest-detail")
        app.terminate()
    }
    @MainActor func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

/// Reuse one reference build and one simulator for both Dynamic Type sizes.
private func settingsVariants(_ size: String?) -> [(String, Bool, String)] {
    let sizes = size == "both" ? [false, true] : [size == "1"]
    return sizes.flatMap { large in
        ["light", "dark"].map { tone in
            (tone, large, (size == "both" && large ? "xxxl-" : "") + tone)
        }
    }
}

/// The same shell-only captures run against both executables on one simulator.
final class ShellPictures: XCTestCase {
    @MainActor func testInbox() {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        for (tone, large, label) in settingsVariants(env["INKLING_LARGE_SETTINGS"]) {
            let app = XCUIApplication()
            if large { app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"] }
            app.launchEnvironment = [
                "INKLING_SNAPSHOTS": "YES", "INKLING_FAKE_AI": "1", "INKLING_APPEARANCE": tone,
                "INKLING_DEMO": env["INKLING_DEMO"] ?? "", "INKLING_FIXTURES": env["INKLING_FIXTURES"] ?? "",
                "INKLING_DATA_DIR": NSTemporaryDirectory() + UUID().uuidString,
            ]
            app.launch()
            let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'item-Walking'")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 30))
            sleep(1)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "\(label)-shell"
            shot.lifetime = .keepAlways
            add(shot)
            app.terminate()
        }
    }
}

/// Inspect Settings without depending on the painting, annotations or writer
/// that the full every-screen journey reaches before opening Profile.
final class SettingsPictures: XCTestCase {
    @MainActor func testListsAndSettings() {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        for (tone, large, label) in settingsVariants(env["INKLING_LARGE_SETTINGS"]) {
            let app = XCUIApplication()
            if large { app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"] }
            app.launchEnvironment = [
                "INKLING_SNAPSHOTS": "YES", "INKLING_FAKE_AI": "1", "INKLING_APPEARANCE": tone,
                "INKLING_DEMO": env["INKLING_DEMO"] ?? "", "INKLING_FIXTURES": env["INKLING_FIXTURES"] ?? "",
                "INKLING_DATA_DIR": NSTemporaryDirectory() + UUID().uuidString,
            ]
            app.launch()
            defer { app.terminate() }
            @MainActor func tap(_ button: XCUIElement) {
                XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 10))
                button.tap()
            }
            @MainActor func shoot(_ name: String) {
                sleep(1)
                let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                shot.name = "\(label)-\(name)"
                shot.lifetime = .keepAlways
                add(shot)
            }
            // The Swift demo installs its library on first launch. Wait for
            // real Inbox content before querying a tab's activation point.
            let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'item-Walking'")).firstMatch
            XCTAssertTrue(first.waitForExistence(timeout: 45))
            let dock = app.otherElements["tab-bar"]
            let openProfile = app.navigationBars.buttons["open-profile"]
            let back = app.navigationBars.buttons.element(boundBy: 0)
            tap(dock.buttons["Library"])
            if large {
                XCTAssertTrue(app.buttons["item-Walden"].waitForExistence(timeout: 8))
            } else {
                XCTAssertTrue(app.buttons["library-filter-all"].waitForExistence(timeout: 5))
            }
            shoot("library")
            tap(openProfile)
            shoot("profile")
            tap(app.buttons["hub-edit-tabs"])
            shoot("customize-tab-bar")
            tap(app.navigationBars["Customize Tab Bar"].buttons["Done"])
            for name in ["sources", "provider", "archive", "highlights"] {
                tap(app.buttons["profile-\(name)"])
                shoot(name)
                tap(back)
            }
            tap(app.buttons["profile-appearance"])
            let density = app.otherElements["list-density"]
            tap(density.buttons["Comfortable"])
            shoot("reading-settings")
            tap(back)
            tap(dock.buttons["Inbox"])
            shoot("inbox-comfortable")
            tap(openProfile)
            tap(app.buttons["profile-appearance"])
            tap(density.buttons["Compact"])
            if env["INKLING_EXTRA_SETTINGS"] == "1" {
                tap(back)
                tap(app.buttons["profile-sources"])
                tap(app.buttons["sources-routing"])
                shoot("routing")
                tap(app.navigationBars["Where saves go"].buttons["Done"])
                tap(app.buttons["source-add-readwise"])
                shoot("readwise-setup")
            }
        }
    }
}
