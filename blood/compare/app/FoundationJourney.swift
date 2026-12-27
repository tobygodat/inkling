import CoreGraphics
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
        XCTAssertFalse(app.buttons["ask"].exists)
        XCTAssertEqual(dock.buttons.matching(NSPredicate(format: "identifier != ''")).count, 4)
        for id in ["tab-inbox", "tab-library", "tab-writing", "tab-pin-appearance"] {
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
    @MainActor private func demo(_ tone: String = "light") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "INKLING_FAKE_AI": "1", "INKLING_FAKE_DELAY_MS": "180", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": tone,
            "INKLING_DEMO": "bundled", "INKLING_DATA_DIR": NSTemporaryDirectory() + UUID().uuidString,
        ]
        app.launch()
        XCTAssertTrue(app.buttons["item-Walking"].wait(for: \.isHittable, toEqual: true, timeout: 20))
        return app
    }

    @MainActor func testTabBar() {
        for tone in ["light", "dark"] {
            let app = demo(tone)
            defer { app.terminate() }
            let tabs = app.otherElements["tab-bar"]
            let buttons = ["Inbox", "Library", "Writing", "Appearance"].map { tabs.buttons[$0] }
            XCTAssertFalse(app.buttons["ask"].exists)
            XCTAssertEqual(tabs.buttons.matching(NSPredicate(format: "identifier != ''")).count, buttons.count)
            let pitch = buttons[1].frame.midX - buttons[0].frame.midX
            for (i, button) in buttons.enumerated() {
                XCTAssertGreaterThanOrEqual(min(button.frame.width, button.frame.height), 44)
                XCTAssertEqual(button.frame.midX, buttons[0].frame.midX + CGFloat(i) * pitch, accuracy: 1)
            }
            capture("\(tone)-tabs")
            let center = CGVector(dx: 0.5, dy: 0.5)
            buttons[0].coordinate(withNormalizedOffset: center).press(
                forDuration: 0.05, thenDragTo: buttons[2].coordinate(withNormalizedOffset: center),
                withVelocity: 220, thenHoldForDuration: 0.3)
            XCTAssertTrue(buttons[2].wait(for: \.isSelected, toEqual: true, timeout: 5))
            buttons[1].tap()
            buttons[0].tap()
            XCTAssertTrue(buttons[0].isSelected)
            app.buttons["item-Walking"].tap()
            let reader = app.textViews["reader"]
            XCTAssertTrue(reader.wait(for: \.isHittable, toEqual: true, timeout: 10))
            let inbox = buttons[0].coordinate(withNormalizedOffset: center)
            for dx in [14.0, -14.0] {
                inbox.press(forDuration: 0.05, thenDragTo: inbox.withOffset(.init(dx: dx, dy: 0)),
                            withVelocity: .slow, thenHoldForDuration: 0.1)
                XCTAssertTrue(buttons[0].isSelected)
                XCTAssertTrue(reader.isHittable, "Ending a slide on the same tab must not pop the page")
            }
            buttons[0].tap()
            XCTAssertTrue(reader.waitForNonExistence(timeout: 5), "A tap still returns to the list")
            app.navigationBars.buttons["open-profile"].tap()
            app.buttons["hub-edit-tabs"].tap()
            let preview = app.otherElements["tab-bar-preview"]
            XCTAssertTrue(preview.waitForExistence(timeout: 5))
            XCTAssertEqual(preview.buttons.matching(NSPredicate(format: "identifier != ''")).count, 4)
            XCTAssertFalse(preview.buttons["Ask"].exists)
            preview.buttons["Writing"].tap()
            XCTAssertTrue(preview.buttons["Writing"].isSelected)
            capture("\(tone)-preview")
            let labels = app.switches["tab-labels"]
            XCTAssertEqual(labels.value as? String, "0")
            if tone == "light" { continue }
            labels.coordinate(withNormalizedOffset: .init(dx: 0.92, dy: 0.5)).tap()
            XCTAssertEqual(labels.value as? String, "1")
            app.buttons["edit-archive"].tap()
            XCTAssertTrue(preview.buttons["Archive"].waitForExistence(timeout: 3))
            app.buttons["Done"].tap()
            let archive = tabs.buttons["tab-pin-archive"]
            XCTAssertTrue(archive.wait(for: \.isHittable, toEqual: true, timeout: 5))
            archive.tap()
            XCTAssertTrue(archive.isSelected)
            capture("\(tone)-labels")
            archive.press(forDuration: 1)
            app.buttons["Ask"].tap()
            XCTAssertTrue(app.buttons["ask-close"].waitForExistence(timeout: 5))
            app.buttons["ask-close"].tap()
            XCTAssertTrue(archive.wait(for: \.isHittable, toEqual: true, timeout: 5))
            buttons[0].tap()
            app.navigationBars.buttons["open-profile"].tap()
            app.buttons["hub-edit-tabs"].tap()
            XCTAssertEqual(labels.value as? String, "1")
            labels.coordinate(withNormalizedOffset: .init(dx: 0.92, dy: 0.5)).tap()
            app.buttons["edit-archive"].tap()
            XCTAssertTrue(preview.buttons["Archive"].waitForNonExistence(timeout: 3))
        }
    }

    @MainActor func testAskOnSelection() {
        let app = demo()
        defer { app.terminate() }
        app.buttons["item-Walking"].tap()
        let reader = app.textViews["reader"]
        XCTAssertTrue(reader.wait(for: \.isHittable, toEqual: true, timeout: 10))
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH 'Walking'"), object: reader)
        wait(for: [loaded], timeout: 20)
        sleep(1)
        app.coordinate(withNormalizedOffset: .init(dx: 0.46, dy: 0.326)).press(forDuration: 1.2)
        let ask = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Ask'")).firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        capture("reader-selection")
        ask.tap()
        XCTAssertTrue(app.buttons["ask-selection"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["suggest-explain"].isHittable)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        capture("reader-question")
        app.buttons["ask-close"].tap()
        XCTAssertTrue(reader.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    @MainActor func testAskOnDraftSelection() {
        let app = demo()
        defer { app.terminate() }
        app.buttons["tab-writing"].tap()
        app.buttons["doc-On Keeping a Quiet Desk"].tap()
        let editor = app.textViews["editor"]
        XCTAssertTrue(editor.wait(for: \.isHittable, toEqual: true, timeout: 10))
        let word = app.coordinate(withNormalizedOffset: .init(dx: 0.35, dy: 0.30))
        word.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        word.doubleTap()
        let ask = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Ask'")).firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        capture("draft-selection")
        ask.tap()
        XCTAssertTrue(app.buttons["ask-selection"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["suggest-fixGrammar"].isHittable)
        capture("draft-question")
        app.buttons["ask-close"].tap()
        XCTAssertTrue(editor.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    @MainActor func testAskFromMenus() {
        let app = demo()
        defer { app.terminate() }
        let ask = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Ask'")).firstMatch
        sleep(1)
        app.buttons["item-Walking"].press(forDuration: 1.5)
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        capture("row-menu")
        ask.tap()
        XCTAssertTrue(app.buttons["suggest-summarize"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["ask-selection"].exists)
        app.buttons["ask-close"].tap()
        app.buttons["tab-inbox"].press(forDuration: 1)
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        capture("tab-menu")
        ask.tap()
        XCTAssertTrue(app.buttons["suggest-summarize"].waitForExistence(timeout: 5))
        app.buttons["suggest-summarize"].tap()
        app.buttons["ask-close"].tap()
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.wait(for: \.isHittable, toEqual: true, timeout: 5))
        inbox.press(forDuration: 1)
        ask.tap()
        XCTAssertTrue(app.otherElements["ask-turn"].firstMatch.waitForExistence(timeout: 30))
        capture("reopened-answer")
        app.buttons["ask-close"].tap()
        let reader = app.textViews["reader"]
        reader.swipeUp(velocity: .slow)
        XCTAssertTrue(inbox.waitForNonExistence(timeout: 5))
        capture("folded-progress")
        reader.swipeDown(velocity: .slow)
        XCTAssertTrue(inbox.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    @MainActor func testAskWithoutAPage() {
        let app = demo()
        defer { app.terminate() }
        let field = app.descendants(matching: .any).matching(identifier: "ask-field").firstMatch
        for onProfile in [false, true] {
            if onProfile { app.navigationBars.buttons["open-profile"].tap() }
            let inbox = app.buttons["tab-inbox"]
            XCTAssertTrue(inbox.wait(for: \.isHittable, toEqual: true, timeout: 5))
            inbox.press(forDuration: 1.5)
            app.buttons["Ask"].tap()
            XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertEqual(field.label, "Ask")
            app.buttons["ask-close"].tap()
            XCTAssertTrue(inbox.wait(for: \.isHittable, toEqual: true, timeout: 5))
            if onProfile { XCTAssertTrue(app.navigationBars["Profile"].exists) }
        }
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
            app.otherElements["tab-bar"].buttons["Library"].tap()
            XCTAssertTrue(app.buttons["item-Walden"].waitForExistence(timeout: 8))
            sleep(1)
            let library = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            library.name = "\(label)-library-shell"
            library.lifetime = .keepAlways
            add(library)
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
            XCTAssertTrue(app.buttons["item-Walden"].waitForExistence(timeout: 8))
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

/// A table, a formula and code already on screen are drawn as the article opens, before any
/// scrolling. One that isn't leaves its room blank, so the page must hold no tall even band.
final class FirstScreen: XCTestCase {
    @MainActor func testBlocksAreDrawnWithoutScrolling() throws {
        let saved = try XCTUnwrap(ProcessInfo.processInfo.environment["INKLING_FIRST_SCREEN"])
        for (tone, reopened) in [("light", false), ("dark", false), ("light", true)] {
            let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
            try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
            let library = data.appendingPathComponent("library")
            try FileManager.default.copyItem(at: URL(fileURLWithPath: saved), to: library)
            if reopened {
                // Kept from an earlier visit, a place in the page brings it up already scrolled.
                let index = library.appendingPathComponent("library.json")
                let text = try String(contentsOf: index, encoding: .utf8)
                let moved = text.replacingOccurrences(of: "\"fraction\": 0.0", with: "\"fraction\": 0.08")
                XCTAssertNotEqual(text, moved)
                try moved.write(to: index, atomically: true, encoding: .utf8)
            }
            let app = XCUIApplication()
            app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_APPEARANCE": tone, "INKLING_DATA_DIR": data.path]
            app.launch()
            let row = app.buttons["item-First screen"]
            XCTAssertTrue(row.waitForExistence(timeout: 30))
            row.tap()
            // GitHub's simulator can drop a tap right after a slow launch.
            if !app.buttons["BackButton"].waitForExistence(timeout: 10) { row.tap() }
            XCTAssertTrue(app.buttons["BackButton"].waitForExistence(timeout: 10))
            sleep(2)
            let screen = XCUIScreen.main.screenshot()
            let shot = XCTAttachment(screenshot: screen)
            shot.name = "first-screen-\(tone)\(reopened ? "-reopened" : "")"
            shot.lifetime = .keepAlways
            add(shot)
            XCTAssertLessThan(try blankBand(screen), 70, "\(shot.name ?? "") has a block that wasn't drawn")
            app.terminate()
        }
    }

    /// The most points in a row, between the bars, where the reading column is all one color.
    private func blankBand(_ screen: XCUIScreenshot) throws -> Int {
        let image = try XCTUnwrap(screen.image.cgImage)
        let scale = Int((CGFloat(image.width) / screen.image.size.width).rounded())
        let (width, height) = (image.width / scale, image.height / scale)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var (best, run) = (0, 0)
        for y in 150..<(height - 130) {
            var (low, high) = (UInt8.max, UInt8.min)
            for x in 30..<(width - 30) {
                let green = pixels[(y * width + x) * 4 + 1]
                (low, high) = (min(low, green), max(high, green))
            }
            run = high - low < 10 ? run + 1 : 0
            best = max(best, run)
        }
        return best
    }
}
