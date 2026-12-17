import XCTest

/// The iPhone app on the Simulator: every tab in Light and Dark, swiping to archive, the Ask bar
/// answering with a citation and keeping its conversation across tabs, and a highlight made in the
/// reader that is still there after the app is launched again. Each screenshot is an attachment
/// that apple/snap.sh exports.
nonisolated final class PhoneSnapshots: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }
    /// The appearance the app is launched in. The Simulator's own setting doesn't reach apps on a
    /// Simulator booted headless, so the app takes it from `INKLING_APPEARANCE`.
    private var appearance = "light"
    /// The appearances a journey runs in: both, or the ones apple/snap.sh gives it as `test@light`.
    @MainActor private var appearances: [String] {
        guard let runs = environment["INKLING_SNAP_APPEARANCE"] else { return ["light", "dark"] }
        let test = name.split(separator: " ").last.map { String($0.dropLast()) } ?? name
        let given = runs.split(separator: " ").compactMap { run -> String? in
            let parts = run.split(separator: "@")
            return parts.count == 2 && parts[0] == test ? String(parts[1]) : nil
        }
        if given.isEmpty { XCTFail("apple/snap.sh gave \(test) no appearance") }
        return given
    }

    override func setUp() {
        continueAfterFailure = false
    }


    @MainActor func testEveryScreenInLightAndDark() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        for name in appearances {
            appearance = name
            let app = launch(data: "\(base)/\(name)", demo: true)
            let tabs = app.otherElements["tab-bar"]
            XCTAssertTrue(tabs.waitForExistence(timeout: 5), "the custom tab bar exists")
            XCTAssertEqual(tabs.buttons.count, 4, "four tabs")
            for tab in ["Inbox", "Library", "Writing", "Profile"] {
                XCTAssertTrue(tabs.buttons[tab].exists, "\(tab) is a tab")
            }
            XCTAssertTrue(app.buttons["ask-bar"].waitForExistence(timeout: 5), "the Ask bar sits above the tabs")
            XCTAssertTrue(app.searchFields.firstMatch.isHittable, "search is at the top of the Inbox")
            toTop(app)
            let inboxBar = app.navigationBars["Inbox"]
            XCTAssertTrue(inboxBar.waitForExistence(timeout: 5), "Inbox navigation bar exists")
            let expandedBarHeight = inboxBar.frame.height
            let tabFrame = tabs.buttons["Inbox"].frame
            shoot("\(name)-inbox")

            row(app, "Walking").tap()
            let walking = app.textViews["reader"]
            XCTAssertTrue(walking.waitForExistence(timeout: 10))
            sleep(1)
            let nearTop = walking.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
            nearTop.tap()
            sleep(1)
            XCTAssertFalse(tabs.buttons["Inbox"].isHittable)
            nearTop.press(forDuration: 0.05, thenDragTo: nearTop.withOffset(CGVector(dx: 0, dy: 32)),
                          withVelocity: .slow, thenHoldForDuration: 0.25)
            sleep(1)
            shoot("\(name)-reader-top-pull")
            XCTAssertFalse(app.buttons["appearance"].isHittable, "a small pull leaves the toolbar hidden")
            XCTAssertFalse(tabs.buttons["Inbox"].isHittable, "a small pull at the top respects a deliberate hide")
            walking.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
                .press(forDuration: 0.05, thenDragTo: walking.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
            sleep(1)
            let painting = CGRect(x: 0.15, y: 0.15, width: 0.7, height: 0.7)
            // The picture decodes off the main thread, so on a slow runner it can still be drawing.
            for _ in 0..<40 where colouredShare(in: painting) <= 0.12 { usleep(250_000) }
            XCTAssertGreaterThan(colouredShare(in: painting), 0.12, "Walking's painting draws in the \(name) reader")
            shoot("\(name)-reader-picture")
            showChrome(app)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(row(app, "An Apology for Idlers").waitForExistence(timeout: 5))

            row(app, "An Apology for Idlers").tap()
            let reader = app.textViews["reader"]
            XCTAssertTrue(reader.waitForExistence(timeout: 10))
            sleep(1)
            XCTAssertEqual(tabs.buttons["Inbox"].frame.midX, tabFrame.midX, accuracy: 1, "opening a page keeps every tab under the same thumb")
            XCTAssertEqual(tabs.buttons["Inbox"].frame.midY, tabFrame.midY, accuracy: 1)
            XCTAssertTrue(app.buttons["reading-tools"].isHittable)
            XCTAssertFalse(app.buttons["ask-bar"].exists, "compact reading gives the prompt row back to the page")
            shoot("\(name)-reader")

            highlight(app, in: reader)
            shoot("\(name)-reader-highlight")
            XCTAssertEqual(highlights(app), 1, "the passage is highlighted")

            reader.swipeUp(velocity: .slow)
            sleep(1)
            XCTAssertFalse(app.buttons["appearance"].isHittable, "the bars get out of the way as the reader reads on")
            XCTAssertFalse(tabs.buttons["Inbox"].isHittable, "the tab bar hides in the immersive reader")
            // A small correction back up the paragraph must not uncover the controls.
            let middle = reader.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 52)),
                         withVelocity: .slow, thenHoldForDuration: 0.25)
            sleep(1)
            XCTAssertFalse(app.buttons["appearance"].isHittable, "a short reversal stays immersed")
            XCTAssertFalse(tabs.buttons["Inbox"].isHittable)
            shoot("\(name)-reader-immersed")
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 155)),
                         withVelocity: .slow, thenHoldForDuration: 0.25)
            let returned = app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 3)
            if !returned { shoot("\(name)-reader-after-reversal") }
            XCTAssertTrue(returned, "a deliberate scroll back reveals the controls")
            XCTAssertTrue(tabs.buttons["Inbox"].isHittable)
            showChrome(app)

            app.buttons["appearance"].tap()
            let sepia = app.buttons["tone-sepia"]
            XCTAssertTrue(sepia.waitForExistence(timeout: 5))
            sepia.tap()
            sleep(1)
            shoot("\(name)-reader-appearance")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            sleep(1)
            shoot("\(name)-reader-sepia")
            showChrome(app)
            app.navigationBars.buttons.element(boundBy: 0).tap()

            row(app, "Self-Reliance").swipeLeft()
            let archive = app.collectionViews.buttons["Archive"]
            XCTAssertTrue(archive.waitForExistence(timeout: 5))
            shoot("\(name)-inbox-swipe")
            archive.tap()
            XCTAssertTrue(row(app, "Self-Reliance").waitForNonExistence(timeout: 3), "archiving takes it out of the Inbox")

            app.buttons["add"].tap()
            XCTAssertTrue(app.textFields["link"].waitForExistence(timeout: 5))
            shoot("\(name)-save-link")
            app.buttons["Cancel"].tap()
            sleep(1)

            tapTab(app, "Library")
            sleep(1)
            let libraryBar = app.navigationBars["Library"]
            XCTAssertTrue(libraryBar.waitForExistence(timeout: 5), "Library navigation bar exists")
            XCTAssertGreaterThan(libraryBar.frame.height, 80, "Library opens with its large serif title expanded")
            XCTAssertGreaterThanOrEqual(libraryBar.frame.height, expandedBarHeight - 8, "Library opens with its large serif title expanded like Inbox")
            XCTAssertTrue(row(app, "Walden").exists && !row(app, "Walking").exists, "the Library holds books only")
            shoot("\(name)-library")

            tapTab(app, "Profile")
            sleep(1)
            shoot("\(name)-profile")
            app.buttons["hub-edit-tabs"].tap()
            let customize = app.navigationBars["Customize Tab Bar"]
            XCTAssertTrue(customize.waitForExistence(timeout: 5), "the pin opens Customize Tab Bar")
            sleep(1)
            shoot("\(name)-customize-tab-bar")
            customize.buttons["Done"].tap()
            sleep(1)
            app.buttons["profile-appearance"].tap()
            let density = app.otherElements["list-density"]
            XCTAssertTrue(density.waitForExistence(timeout: 5), "Profile's Appearance holds the Compact / Comfortable density setting")
            density.buttons["Comfortable"].tap()
            app.navigationBars.buttons.element(boundBy: 0).tap()
            tapTab(app, "Inbox")
            sleep(1)
            toTop(app)
            shoot("\(name)-inbox-comfortable")
            tapTab(app, "Profile")
            app.buttons["profile-appearance"].tap()
            XCTAssertTrue(density.waitForExistence(timeout: 5))
            density.buttons["Compact"].tap()
            app.buttons["reader-margin"].tap()
            app.buttons["Wide"].tap()
            sleep(1)
            shoot("\(name)-reading-settings")
            toggleCompactToolbar(app)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            app.buttons["profile-archive"].tap()
            XCTAssertTrue(row(app, "Self-Reliance").waitForExistence(timeout: 5), "what was archived is in the Archive, in Profile")
            shoot("\(name)-archive")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            app.buttons["profile-highlights"].tap()
            XCTAssertTrue(app.staticTexts["An Apology for Idlers"].waitForExistence(timeout: 5), "the highlight is in Highlights, in Profile, under its article")
            shoot("\(name)-highlights")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            tapTab(app, "Inbox")

            app.terminate()
            let again = launch(data: "\(base)/\(name)", demo: false)
            row(again, "An Apology for Idlers").tap()
            XCTAssertTrue(again.textViews["reader"].waitForExistence(timeout: 10))
            XCTAssertTrue(again.buttons["ask-bar"].waitForExistence(timeout: 5), "the full toolbar choice survives relaunch")
            XCTAssertTrue(again.buttons["listen"].isHittable && again.buttons["highlights"].isHittable)
            shoot("\(name)-reader-full")
            XCTAssertEqual(highlights(again), 1, "the highlight is kept through a relaunch")
            showChrome(again)
            again.buttons["appearance"].tap()
            XCTAssertTrue(again.buttons["tone-sepia"].waitForExistence(timeout: 5))
            XCTAssertTrue(again.buttons["tone-sepia"].isSelected, "the paper is kept through a relaunch")
            let margin = again.buttons["reader-margin"]
            XCTAssertEqual(margin.value as? String, "Wide", "Profile and the reader share the saved margin")
            margin.tap()
            again.buttons["Standard"].tap()
            toggleCompactToolbar(again)
            shoot("\(name)-reader-options")
            again.terminate()
        }
    }

    /// Ask in a book: + suggests for the screen, a question naming a book is answered with
    /// a citation that opens its passage, and the conversation is still there in another tab.
    @MainActor func testAskBarAnswersWithACitationAcrossTabs() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        for name in appearances {
            appearance = name
            let app = launch(data: "\(base)/ask-\(name)", demo: true)
            tapTab(app, "Library")
            row(app, "Walden").tap()
            XCTAssertTrue(app.textViews["reader"].waitForExistence(timeout: 10))
            sleep(1)
            app.buttons["reading-tools"].tap()
            XCTAssertTrue(app.buttons["ask-bar"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.buttons["ask-bar"].label, "Ask about Walden", "Ask knows what is on screen")
            shoot("\(name)-reading-tools")

            app.buttons["ask-add"].tap()
            XCTAssertTrue(app.buttons["suggest-explain"].waitForExistence(timeout: 5), "in the reader, + suggests Explain and Summarize")
            XCTAssertTrue(app.buttons["suggest-summarize"].exists && app.buttons["attach-item"].exists)
            sleep(1)
            shoot("\(name)-ask-add")
            app.buttons["ask-add-close"].tap()
            sleep(1)

            app.buttons["reading-tools"].tap()
            app.buttons["ask-bar"].tap()
            let field = app.descendants(matching: .any).matching(identifier: "ask-field").firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5), "Ask opens the composer from Reading tools")
            sleep(1)
            shoot("\(name)-ask-open")
            field.typeText("What does Walden say about simplicity?")
            app.buttons["ask-send"].tap()
            let citation = app.buttons["citation-1"]
            XCTAssertTrue(citation.waitForExistence(timeout: 30), "the answer cites a passage of Walden")
            sleep(1)
            shoot("\(name)-ask-answer")

            citation.tap()
            sleep(2)
            XCTAssertTrue(place(app).hasPrefix("Where I Lived, and What I Lived For · "), "the citation opens its passage: \(place(app))")

            tapTab(app, "Inbox")
            sleep(1)
            XCTAssertEqual(app.buttons["ask-bar"].label, "Ask", "in the Inbox the bar asks about nothing in particular")
            app.buttons["ask-bar"].tap()
            XCTAssertTrue(app.buttons["citation-1"].waitForExistence(timeout: 5), "the conversation survives a tab switch")
            app.terminate()
        }
    }

    /// On Auto paper, choosing Light or Dark in Appearance recolours the reader that is open.
    @MainActor func testAutoPaperFollowsTheAppearanceChosenWhileReading() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        appearance = ""
        let app = launch(data: "\(base)/picker", demo: true)
        row(app, "An Apology for Idlers").tap()
        XCTAssertTrue(app.textViews["reader"].waitForExistence(timeout: 10))
        choose(app, "Light")
        XCTAssertGreaterThan(ground(), 0.8, "Light draws the paper light")
        choose(app, "Dark")
        XCTAssertLessThan(ground(), 0.2, "Dark recolours the open reader")
        choose(app, "Light")
        tapTab(app, "Profile")
        app.buttons["profile-appearance"].tap()
        let mode = app.buttons["reader-controls"].firstMatch
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        mode.tap()
        app.buttons["Tap only"].tap()
        app.buttons["tone-night"].tap()
        let link = app.switches["match-paper"].firstMatch
        link.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        sleep(1)
        tapTab(app, "Library")
        sleep(1)
        XCTAssertLessThan(ground(), 0.2, "linked Night paper carries over to Library even with Light selected")
        shoot("dark-library-linked")
        tapTab(app, "Inbox")
        let reader = app.textViews["reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 5))
        sleep(1)
        reader.swipeUp(velocity: .slow)
        sleep(1)
        XCTAssertTrue(app.buttons["appearance"].isHittable, "Tap only ignores long scrolls")
        let tap = reader.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.5))
        tap.tap()
        sleep(1)
        XCTAssertFalse(app.buttons["reading-tools"].isHittable, "Tap only still lets a tap hide the bars")
        tap.tap()
        sleep(1)
        tapTab(app, "Profile")
        link.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        app.buttons["tone-auto"].tap()
        mode.tap()
        app.buttons["Always visible"].tap()
        tapTab(app, "Inbox")
        sleep(1)
        tap.tap()
        reader.swipeUp(velocity: .slow)
        sleep(1)
        XCTAssertTrue(app.buttons["appearance"].isHittable, "Always visible ignores taps and scrolls")
        XCTAssertTrue(app.otherElements["tab-bar"].buttons["Inbox"].isHittable)
        tapTab(app, "Profile")
        mode.tap()
        app.buttons["Automatic"].tap()
        tapTab(app, "Inbox")
        sleep(1)
        choose(app, "System")
        app.terminate()
    }

    /// A book's chapters: its footnote marks raised, "Next: …" at a chapter's end going on to the next,
    /// and Contents going back.
    @MainActor func testChaptersAndFootnotes() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        for name in appearances {
            appearance = name
            let app = launch(data: "\(base)/chapters-\(name)", demo: true)
            tapTab(app, "Library")
            row(app, "Walden").tap()
            let reader = app.textViews["reader"]
            XCTAssertTrue(reader.waitForExistence(timeout: 10))
            sleep(1)
            shoot("\(name)-reader-footnotes")
            XCTAssertTrue(place(app).hasPrefix("Where I Lived, and What I Lived For · "), place(app))

            let next = reader.links.matching(NSPredicate(format: "label BEGINSWITH 'Next: Economy'")).firstMatch
            XCTAssertTrue(next.waitForExistence(timeout: 5), "the chapter ends with \"Next: …\"")
            for _ in 0..<4 where !next.isHittable {
                reader.swipeUp(velocity: .slow)
                sleep(1)
            }
            shoot("\(name)-reader-next")
            next.tap()
            sleep(2)
            XCTAssertTrue(place(app).hasPrefix("Economy · "), "\"Next: …\" goes to the next chapter: \(place(app))")
            shoot("\(name)-reader-next-chapter")

            app.buttons["contents"].tap()
            let first = app.buttons["Where I Lived, and What I Lived For"]
            XCTAssertTrue(first.waitForExistence(timeout: 5), "Contents lists the chapters")
            shoot("\(name)-reader-contents")
            first.tap()
            sleep(2)
            XCTAssertTrue(place(app).hasPrefix("Where I Lived, and What I Lived For · "), "a chapter chosen in Contents opens: \(place(app))")
            app.terminate()
        }
    }

    /// A long book where it was left: scrolling on and back, slowly and in flings, and the bars going
    /// and coming back, by a tap or by scrolling back, never move the text on screen other than with
    /// the finger, as the frame-by-frame probe the app writes shows, and a new paper spreads over the
    /// page and leaves every line where it was.
    @MainActor func testReaderKeepsItsPlace() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        let probe = "\(base)/place/probe.csv"
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_DATA_DIR": "\(base)/place", "INKLING_FAKE_AI": "1", "INKLING_APPEARANCE": "light", "INKLING_SCROLL_PROBE": probe]
        app.launchEnvironment["INKLING_DEMO"] = environment["INKLING_DEMO"]
        app.launchEnvironment["INKLING_FIXTURES"] = environment["INKLING_FIXTURES"]
        app.launch()
        tapTab(app, "Library")
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "item-Pride")).firstMatch.tap()
        XCTAssertTrue(app.buttons["appearance"].waitForExistence(timeout: 20))
        sleep(3)
        // Touches go through SpringBoard by screen position, so no query asks the reader to
        // describe the whole book.
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let low = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        let high = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        low.press(forDuration: 0.05, thenDragTo: high, withVelocity: .slow, thenHoldForDuration: 0.5)
        high.press(forDuration: 0.05, thenDragTo: low, withVelocity: .slow, thenHoldForDuration: 0.5)
        sleep(1)
        for _ in 0..<3 { high.press(forDuration: 0.01, thenDragTo: low, withVelocity: .fast, thenHoldForDuration: 0); sleep(2) }
        for _ in 0..<3 { low.press(forDuration: 0.01, thenDragTo: high, withVelocity: .fast, thenHoldForDuration: 0); sleep(2) }
        for _ in 0..<4 { high.press(forDuration: 0.01, thenDragTo: low, withVelocity: .fast, thenHoldForDuration: 0); sleep(1) }
        sleep(2)
        // Reading on hides the bars, and a short drag back brings them in again.
        low.press(forDuration: 0.05, thenDragTo: high, withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(1)
        let little = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        high.press(forDuration: 0.05, thenDragTo: little, withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(1)
        // A tap on the page puts the bars away and brings them back.
        for _ in 0..<4 { little.tap(); sleep(1) }
        sleep(1)
        let jumps = try Self.jumps(in: String(contentsOfFile: probe, encoding: .utf8))
        XCTAssertEqual(jumps, [], "the text moves on screen only with the scroll, never as the bars go or the book is laid out")

        showChrome(app)
        let before = inkRows()
        shoot("light-reader-place")
        app.buttons["appearance"].tap()
        let sepia = app.buttons["tone-sepia"]
        XCTAssertTrue(sepia.waitForExistence(timeout: 5))
        sepia.tap()
        sleep(2)
        shoot("light-reader-place-sepia")
        XCTAssertLessThanOrEqual(mismatch(before, inkRows()), 2, "the page in its new paper keeps every line where it was")
        app.buttons["tone-night"].tap()
        sleep(2)
        shoot("light-reader-place-night")
        // Light ink on dark paper blurs into a letter's edge row differently. A line moved by a
        // single point changes two rows at each of its edges.
        XCTAssertLessThanOrEqual(mismatch(before, inkRows()), 6, "and in a dark one")
        // Exercise replacing a reader in the long-book probe, where XCTest
        // can inspect the controls without enumerating every paragraph of Pride.
        screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        sleep(1)
        showChrome(app)
        let library = app.otherElements["tab-bar"].buttons["Library"]
        let tools = app.buttons["reading-tools"]
        for book in ["Walden", "Pride"] {
            library.press(forDuration: 1)
            let choice = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", book)).firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            choice.tap()
            XCTAssertTrue(tools.waitForExistence(timeout: 15))
            sleep(1)
            XCTAssertFalse(app.buttons["ask-bar"].exists, "replacing a book keeps the compact toolbar")
            tools.tap()
            XCTAssertTrue(app.buttons["ask-bar"].label.hasPrefix("Ask about \(book)"))
            screen.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.68)).tap()
            sleep(1)
            showChrome(app)
        }
        library.tap()
        XCTAssertTrue(row(app, "Walden").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["ask-bar"].waitForExistence(timeout: 5), "returning to Library restores the prompt row")
        app.terminate()
    }

    /// The frames the probe wrote where the reader's line moved on screen by more than half a point
    /// beyond the scroll, the scroll moved with nothing driving it, or it left the finger that held
    /// it: a move the reader didn't make.
    private static func jumps(in probe: String) throws -> [String] {
        let rows = probe.split(separator: "\n").map { $0.split(separator: ",").map(String.init) }.filter { $0.count == 12 }
        XCTAssertGreaterThan(rows.count, 600, "the probe wrote a row for every frame")
        let number = { (row: [String], at: Int) in Double(row[at]) ?? 0 }
        // Each measure is held against where it started, so a slow drift over many frames counts
        // as much as a jump in one.
        func drift(_ start: inout Double?, to value: Double) -> Double? {
            guard let from = start else { start = value; return nil }
            guard abs(value - from) > 0.5 else { return nil }
            start = value
            return value - from
        }
        var found: [String] = []
        var line: Double?, rest: Double?, grip: Double?
        for (was, now) in zip(rows, rows.dropFirst()) {
            if now[8] != "T" { grip = nil }
            if now[8] != "-" { rest = nil }
            let held = number(now, 6) + number(now, 11)
            guard now[4] == was[4], now[7] == "0" else { line = held; rest = nil; continue }
            if let moved = drift(&line, to: held) {
                found.append(String(format: "line moved %.1f pt beyond the scroll at %@", moved, now[0]))
            }
            if now[8] == "-", let moved = drift(&rest, to: number(now, 1)) {
                found.append(String(format: "scrolled %.1f pt at rest at %@", moved, now[0]))
            }
            guard was[8] == "T", now[8] == "T", number(now, 1) != number(was, 1),
                  let moved = drift(&grip, to: number(now, 1) + number(now, 10)) else { continue }
            found.append(String(format: "left the finger by %.1f pt at %@", moved, now[0]))
        }
        return found
    }

    /// For each row of pixels across the column, between the bar and the middle of the screen,
    /// whether a letter's ink is in it: where the lines are, whatever the paper.
    @MainActor private func inkRows() -> [Bool] {
        guard let cg = XCUIScreen.main.screenshot().image.cgImage,
              // Below the fade under the bars, whose blend of ink into paper changes with the paper.
              let crop = cg.cropping(to: CGRect(x: 0, y: cg.height * 22 / 100, width: cg.width, height: cg.height * 30 / 100)) else { return [] }
        let width = crop.width, height = crop.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &rgba, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
        let light = { (i: Int) in 0.299 * Double(rgba[i]) + 0.587 * Double(rgba[i + 1]) + 0.114 * Double(rgba[i + 2]) }
        return (0..<height).map { y in
            let paper = light((y * width + 6) * 4)
            return stride(from: 0, to: width, by: 2).contains { abs(light((y * width + $0) * 4) - paper) > 60 }
        }
    }

    private func mismatch(_ a: [Bool], _ b: [Bool]) -> Int {
        a.isEmpty || a.count != b.count ? .max : zip(a, b).filter { $0 != $1 }.count
    }

    @MainActor func testFindHighlights() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        let app = launch(data: "\(base)/find-highlights", demo: true)
        let article = row(app, "An Apology for Idlers")
        XCTAssertTrue(article.waitForExistence(timeout: 10))
        article.tap()
        let reader = app.textViews["reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 10))
        sleep(1)
        highlight(app, in: reader)
        showChrome(app)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tapTab(app, "Profile")
        app.buttons["profile-highlights"].tap()
        let passage = app.buttons["saved-passage"].firstMatch
        XCTAssertTrue(passage.waitForExistence(timeout: 5))
        let words = passage.label
        XCTAssertFalse(words.isEmpty)
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("xyz")
        XCTAssertTrue(passage.waitForNonExistence(timeout: 5))
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3))
        XCTAssertTrue(passage.waitForExistence(timeout: 5))
        search.typeText(words.lowercased())
        sleep(1)
        XCTAssertTrue(passage.isHittable)
        shoot("light-highlight-search")
        passage.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Copy Quote"].waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        passage.tap()
        XCTAssertTrue(reader.waitForExistence(timeout: 10))
        XCTAssertEqual(highlights(app), 1)
    }

    /// The native writing page and inline review in Light and Dark: documents list, live Markdown
    /// canvas, Fix grammar inline review, accepting/rejecting changes and persisting across relaunch.
    @MainActor func testWritingPage() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        for name in appearances {
            appearance = name
            let dir = "\(base)/writing-\(name)"
            let app = launch(data: dir, demo: true)
            let writingTab = app.otherElements["tab-bar"].buttons["Writing"]
            XCTAssertTrue(writingTab.waitForExistence(timeout: 5), "Writing tab exists")
            writingTab.tap()
            sleep(1)
            shoot("\(name)-documents")

            let doc = app.buttons["doc-On Keeping a Quiet Desk"].firstMatch
            XCTAssertTrue(doc.waitForExistence(timeout: 5), "demo document appears in Writing list")
            doc.tap()
            let editor = app.textViews["editor"]
            XCTAssertTrue(editor.waitForExistence(timeout: 10), "TextKit 2 writing editor opens")
            sleep(1)
            shoot("\(name)-writing")

            // Ask Fix grammar (INKLING_FAKE_AI=1) and review inline.
            XCTAssertFalse(app.buttons["fix-grammar"].exists || app.buttons["ask-send"].exists, "the page has no chips or field of its own")
            app.buttons["ask-add"].tap()
            let fix = app.buttons["suggest-fixGrammar"]
            XCTAssertTrue(fix.waitForExistence(timeout: 5), "in Writing, + suggests Fix grammar")
            fix.tap()
            let useButton = app.buttons["review-use"]
            XCTAssertTrue(useButton.waitForExistence(timeout: 15), "inline review opens with Use/Keep controls")
            sleep(1)
            shoot("\(name)-writing-review")

            // Accept the first change, reject the second, then accept the rest.
            useButton.tap()
            sleep(1)
            let keepButton = app.buttons["review-keep"]
            XCTAssertTrue(keepButton.waitForExistence(timeout: 5))
            keepButton.tap()
            sleep(1)
            app.buttons["accept-rest"].tap()
            XCTAssertTrue(editor.waitForExistence(timeout: 5), "finishing review returns to the live editor")
            sleep(1)
            // The tapped line shows its Markdown; the others stay drawn.
            editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
            sleep(1)
            shoot("\(name)-writing-caret")

            // Verify accepted edits persisted to disk across a relaunch.
            app.terminate()
            let again = launch(data: dir, demo: false)
            tapTab(again, "Writing")
            again.buttons["doc-On Keeping a Quiet Desk"].firstMatch.tap()
            let reloadedEditor = again.textViews["editor"]
            XCTAssertTrue(reloadedEditor.waitForExistence(timeout: 10))
            let text = (reloadedEditor.value as? String) ?? ""
            XCTAssertTrue(text.contains("crosses the grain"), "accepted change survives relaunch")
            XCTAssertTrue(text.contains("i dont want"), "rejected change stays untouched")
            XCTAssertTrue(text.contains("which holds"), "remaining accepted changes survive relaunch")
            again.terminate()
        }
    }

    /// The caret on a new line is the size it stays once the line has text (TOB-566), measured in
    /// the screenshot as the tallest upright run of ink in the editor.
    @MainActor func testCaretKeepsOneSizeOnANewLine() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        appearance = "light"
        let app = launch(data: "\(base)/caret", demo: false)
        tapTab(app, "Writing")
        let new = app.buttons["new-document"]
        XCTAssertTrue(new.waitForExistence(timeout: 5))
        new.tap()
        let editor = app.textViews["editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        editor.typeText("# A quiet desk\n")
        let afterHeading = caretHeight(in: editor.frame, app: app)
        editor.typeText("W")
        let typed = caretHeight(in: editor.frame, app: app)
        XCTAssertGreaterThan(typed, 30, "the caret was found: \(typed) px")
        XCTAssertLessThanOrEqual(abs(afterHeading - typed), 3, "the line after a heading has a \(afterHeading) px caret, then \(typed) px once typed in")
        editor.typeText("\n\n> A quote\n")
        let afterQuote = caretHeight(in: editor.frame, app: app)
        editor.typeText("W")
        let typedAfterQuote = caretHeight(in: editor.frame, app: app)
        XCTAssertLessThanOrEqual(abs(afterQuote - typedAfterQuote), 3, "the line after a quote has a \(afterQuote) px caret, then \(typedAfterQuote) px once typed in")
        app.terminate()
    }

    /// Headless proof of Google sign-in, fake-server sync, Inbox with feed items, follow/unfollow
    /// feeds, Readwise connection (token never stored on device) and document round-trip in Light and Dark.
    @MainActor func testSignInSyncInboxFeedsAndReadwise() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        for name in appearances {
            appearance = name
            let dir = "\(base)/sync-\(name)"
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let serverPath = "\(dir)/fake-server.json"
            try seedFakeServer(at: serverPath)

            let app = launch(data: dir, demo: false)
            tapTab(app, "Profile")

            // 1. Signed-out state.
            let signIn = app.buttons["sign-in-google"]
            XCTAssertTrue(signIn.waitForExistence(timeout: 5), "Sign in with Google button shows when signed out")
            sleep(1)
            shoot("\(name)-sign-in")

            // 2. Sign in against the fake server (auto-syncs staged articles and remote doc).
            signIn.tap()
            let newsletter = app.buttons["copy-newsletter-address"]
            XCTAssertTrue(newsletter.waitForExistence(timeout: 10), "signed in, Profile has the newsletter address and Copy")
            sleep(1)
            shoot("\(name)-profile-signed-in")
            app.buttons["settings"].tap()
            let signOut = app.buttons["sign-out"]
            XCTAssertTrue(signOut.waitForExistence(timeout: 10), "Sign in succeeds and shows signed-in settings")

            // 3. Connect Readwise (token goes only to the server).
            let rwToken = "rw-iphone-test-token-never-local"
            app.buttons["readwise-connect"].tap()
            let tokenField = app.secureTextFields["readwise-token-field"]
            XCTAssertTrue(tokenField.waitForExistence(timeout: 5))
            tokenField.tap()
            tokenField.typeText(rwToken)
            app.buttons["readwise-submit"].tap()
            XCTAssertTrue(app.buttons["readwise-disconnect"].waitForExistence(timeout: 5), "Readwise connects")

            // 4. Follow two feeds and unfollow one.
            let feedField = app.textFields["feed-url-field"]
            XCTAssertTrue(feedField.waitForExistence(timeout: 5))
            feedField.tap()
            feedField.typeText("https://daringfireball.net/feeds/main")
            app.buttons["follow-feed"].tap()
            XCTAssertTrue(app.buttons["unfollow-feed-daringfireball.net"].waitForExistence(timeout: 5), "first feed appears")

            feedField.tap()
            feedField.typeText("https://temp-feed.example/rss.xml")
            app.buttons["follow-feed"].tap()
            let unfollowTemp = app.buttons["unfollow-feed-temp-feed.example"]
            XCTAssertTrue(unfollowTemp.waitForExistence(timeout: 5), "second feed appears")
            if !unfollowTemp.isHittable || unfollowTemp.frame.maxY > app.frame.height - 190 {
                app.collectionViews.firstMatch.swipeUp()
                sleep(1)
            }
            unfollowTemp.tap()
            XCTAssertTrue(unfollowTemp.waitForNonExistence(timeout: 5), "unfollowed feed is removed")

            app.collectionViews.firstMatch.swipeDown()
            sleep(1)
            shoot("\(name)-settings-account")

            // Verify Readwise token is not stored anywhere in the app's data folder.
            let files = FileManager.default.enumerator(atPath: dir)?.compactMap { $0 as? String } ?? []
            for rel in files where rel != "fake-server.json" {
                let path = "\(dir)/\(rel)"
                if let data = FileManager.default.contents(atPath: path) {
                    XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(rwToken), "Readwise token must never be stored in \(rel)")
                }
            }

            app.navigationBars.buttons.element(boundBy: 0).tap()
            sleep(1)

            // 5. Feed posts, the newsletter and the saved link are in the Inbox, each under its filter.
            tapTab(app, "Inbox")
            XCTAssertTrue(row(app, "Notes on Local-First Software").waitForExistence(timeout: 10), "feed item lands in Inbox")
            XCTAssertTrue(row(app, "Sunday Reading Dispatch").exists, "newsletter lands in Inbox")
            XCTAssertTrue(row(app, "A Field Guide to Quiet Tools").exists, "saved link lands in Inbox")
            let filter = app.otherElements["inbox-filter"]
            filter.buttons["Newsletters"].tap()
            XCTAssertTrue(row(app, "Sunday Reading Dispatch").waitForExistence(timeout: 5) && !row(app, "Notes on Local-First Software").exists, "Newsletters shows only newsletters")
            filter.buttons["Feeds"].tap()
            XCTAssertTrue(row(app, "Notes on Local-First Software").waitForExistence(timeout: 5) && !row(app, "Sunday Reading Dispatch").exists, "Feeds shows only feed posts")
            sleep(1)
            shoot("\(name)-inbox-feeds")
            filter.buttons["All"].tap()

            // 7. Verify remote document arrived in Writing, then write a new document and sync it back to fake-server.json.
            tapTab(app, "Writing")
            XCTAssertTrue(app.buttons["doc-Synced from Mac"].firstMatch.waitForExistence(timeout: 5), "remote document arrives on iPhone")
            app.buttons["new-document"].tap()
            let editor = app.textViews["editor"]
            XCTAssertTrue(editor.waitForExistence(timeout: 10))
            editor.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.25)).tap()
            editor.typeText("# Written on iPhone\n\nRound-trip through the fake server.")
            sleep(2)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            sleep(1)
            tapTab(app, "Profile")
            app.buttons["settings"].firstMatch.tap()
            let syncNow = app.buttons["sync-now"]
            XCTAssertTrue(syncNow.waitForExistence(timeout: 5))
            syncNow.tap()
            sleep(2)

            let serverJSON = try String(contentsOfFile: serverPath, encoding: .utf8)
            XCTAssertTrue(serverJSON.contains("Written on iPhone"), "document written on iPhone round-trips to fake-server.json")

            app.terminate()
        }
    }

    private func seedFakeServer(at path: String) throws {
        let body = String(repeating: "Software that keeps your data on your own device remains fast offline and respects the reader's attention. ", count: 8)
        let feedHTML = """
        <!doctype html><html><head><title>Notes on Local-First Software</title>
        <meta property="og:site_name" content="Ink &amp; Switch"><meta name="author" content="Martin Kleppmann">
        <meta name="description" content="Keeping your writing and reading library on your own devices while syncing quietly."></head>
        <body><article><h1>Notes on Local-First Software</h1><p>\(body)</p></article></body></html>
        """
        let newsletterHTML = """
        <!doctype html><html><head><title>Sunday Reading Dispatch</title>
        <meta property="og:site_name" content="Weekly Letters"><meta name="author" content="Weekly Letters">
        <meta name="description" content="Three essays from the week worth reading without hurry."></head>
        <body><article><h1>Sunday Reading Dispatch</h1><p>\(body)</p></article></body></html>
        """
        let savedHTML = """
        <!doctype html><html><head><title>A Field Guide to Quiet Tools</title>
        <meta property="og:site_name" content="Craft Notes"><meta name="author" content="Toby">
        <meta name="description" content="Why restrained interfaces leave room for thought."></head>
        <body><article><h1>A Field Guide to Quiet Tools</h1><p>\(body)</p></article></body></html>
        """
        let payload: [String: Any] = [
            "documents": [
                "remote-mac-note": [
                    "text": "# Synced from Mac\n\nThis draft crossed the fake server.",
                    "saved_at": 1_700_000_000_000,
                    "device": "mac-demo",
                    "version": 1,
                    "deleted": false,
                ],
            ],
            "files": [
                "incoming/feed-local-first": Data(feedHTML.utf8).base64EncodedString(),
                "incoming/newsletter-sunday": Data(newsletterHTML.utf8).base64EncodedString(),
                "incoming/save-quiet-tools": Data(savedHTML.utf8).base64EncodedString(),
            ],
            "incoming": [
                [
                    "id": "feed-local-first",
                    "source": "feed",
                    "destination": "inbox",
                    "url": "https://inkandswitch.example/local-first",
                    "title": "Notes on Local-First Software",
                    "state": "waiting",
                ],
                [
                    "id": "newsletter-sunday",
                    "source": "newsletter",
                    "destination": "inbox",
                    "url": "https://tobygodat.com/newsletters/sunday",
                    "title": "Sunday Reading Dispatch",
                    "state": "waiting",
                ],
                [
                    "id": "save-quiet-tools",
                    "source": "save",
                    "destination": "queue",
                    "url": "https://craft.example/quiet-tools",
                    "title": "A Field Guide to Quiet Tools",
                    "state": "waiting",
                ],
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        try data.write(to: URL(filePath: path))
    }

    /// Measures keystroke-to-painted-frame latency typing 50 characters into a 5,000-word draft on
    /// the Simulator (apples-to-apples with `ios/bench.sh`). Driven by `apple/bench.sh`.
    @MainActor func testTypingBenchmark5000Words() throws {
        guard let dir = environment["INKLING_BENCH_DATA"],
              let probeOut = environment["INKLING_PROBE_OUT"] else {
            throw XCTSkip("apple/bench.sh sets INKLING_BENCH_DATA and INKLING_PROBE_OUT")
        }
        appearance = "light"
        let app = XCUIApplication()
        app.launchEnvironment = [
            "INKLING_DATA_DIR": dir,
            "INKLING_FAKE_AI": "1",
            "INKLING_APPEARANCE": "light",
            "INKLING_PROBE_TYPING": "1",
            "INKLING_PROBE_OUT": probeOut,
        ]
        app.launch()
        let writingTab = app.otherElements["tab-bar"].buttons["Writing"]
        XCTAssertTrue(writingTab.waitForExistence(timeout: 10))
        writingTab.tap()
        let benchDoc = app.buttons["doc-Benchmark"].firstMatch
        XCTAssertTrue(benchDoc.waitForExistence(timeout: 5))
        benchDoc.tap()
        let editor = app.textViews["editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.25)).tap()
        sleep(1)

        // Clear any stray sample before typing starts.
        try? FileManager.default.removeItem(atPath: probeOut)
        let typed = "the light held over the river and the light held  "
        for ch in typed {
            editor.typeText(String(ch))
        }
        sleep(1)
        app.terminate()

        let saved = try String(contentsOfFile: "\(dir)/documents/bench.md", encoding: .utf8)
        XCTAssertTrue(saved.localizedCaseInsensitiveContains("the light held over the river and"), "typed text persisted to bench.md")
    }

    @MainActor func testListenFromHere() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        for name in appearances {
            appearance = name
            let app = launch(data: "\(base)/listen-\(name)", demo: true)
            row(app, "An Apology for Idlers").tap()
            XCTAssertTrue(app.textViews["reader"].waitForExistence(timeout: 10))
            let tools = app.buttons["reading-tools"]
            XCTAssertTrue(tools.waitForExistence(timeout: 5))
            highlight(app, in: app.textViews["reader"])
            XCTAssertEqual(highlights(app), 1)
            let title = try titlePixels()
            tools.tap()
            app.buttons["listen"].tap()
            let pause = app.buttons["pause-listening"]
            XCTAssertTrue(pause.waitForExistence(timeout: 5))
            shoot("\(name)-reader-listening")
            XCTAssertTrue(try titlePixels() != title, "the spoken word is underlined in the title")
            pause.tap()
            let resume = app.buttons["resume-listening"]
            XCTAssertTrue(resume.waitForExistence(timeout: 5))
            resume.tap()
            XCTAssertTrue(pause.waitForExistence(timeout: 5))
            app.buttons["stop-listening"].tap()
            XCTAssertTrue(pause.waitForNonExistence(timeout: 5))
            XCTAssertTrue(try titlePixels() == title, "stopping restores the same text and position")
            XCTAssertEqual(highlights(app), 1, "playback leaves the saved highlight alone")
            tools.tap()
            app.buttons["listen"].tap()
            tapTab(app, "Writing")
            XCTAssertTrue(app.buttons["doc-On Keeping a Quiet Desk"].waitForExistence(timeout: 5))
            tapTab(app, "Inbox")
            XCTAssertTrue(tools.waitForExistence(timeout: 5))
            XCTAssertFalse(pause.exists, "switching tabs stops narration")

            tapTab(app, "Library")
            row(app, "Walden").tap()
            XCTAssertTrue(tools.waitForExistence(timeout: 5))
            tools.tap()
            app.buttons["listen"].tap()
            XCTAssertTrue(pause.waitForExistence(timeout: 5))
            shoot("\(name)-book-listening")
            for control in ["contents", "pause-listening", "stop-listening", "appearance", "reading-tools"] {
                XCTAssertTrue(app.buttons[control].isHittable, control)
            }
            app.buttons["stop-listening"].tap()
            app.terminate()
        }
    }

    @MainActor private func titlePixels() throws -> Data {
        let cg = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let rect = CGRect(x: 0, y: cg.height * 14 / 100, width: cg.width, height: cg.height / 10)
        let title = try XCTUnwrap(cg.cropping(to: rect))
        return try XCTUnwrap(UIImage(cgImage: title).pngData())
    }

    /// Switching away from an open reader to another tab and back keeps the text steady in place
    /// on the very first frame with zero flitter or reload.
    @MainActor func testTabSwitchBackToReadingHasNoFlitter() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        appearance = "light"
        let app = launch(data: "\(base)/tab-return", demo: true)
        row(app, "An Apology for Idlers").tap()
        let reader = app.textViews["reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 10))
        sleep(1)
        reader.swipeUp(velocity: .slow)
        sleep(1)
        showChrome(app)
        let before = inkRows()
        let tabs = app.otherElements["tab-bar"]
        let center = CGVector(dx: 0.5, dy: 0.5)
        let start = tabs.buttons["Inbox"].coordinate(withNormalizedOffset: center)
        let away = tabs.buttons["Writing"].coordinate(withNormalizedOffset: center)
            .withOffset(CGVector(dx: 0, dy: -96))
        start.press(forDuration: 0.05, thenDragTo: away, withVelocity: .slow, thenHoldForDuration: 0.2)
        sleep(1)
        XCTAssertTrue(tabs.buttons["Inbox"].isSelected && reader.isHittable, "pulling away cancels a tab change")
        XCTAssertLessThanOrEqual(mismatch(before, inkRows()), 2, "cancelling keeps the reading position")
        tapTab(app, "Writing")
        XCTAssertTrue(app.buttons["doc-On Keeping a Quiet Desk"].waitForExistence(timeout: 5))
        tapTab(app, "Inbox")
        // Sample immediately (0 ms) right after the tap returns, then at 60 ms, 180 ms, and 350 ms:
        // no frame may flash, flitter, or reload.
        let returnedAt = ContinuousClock.continuous.now
        for offsetMs in [0, 60, 180, 350] {
            if offsetMs > 0 {
                let target = returnedAt.advanced(by: .milliseconds(offsetMs))
                let remaining = ContinuousClock.continuous.now.duration(to: target)
                if remaining > .zero {
                    let seconds = Double(remaining.components.seconds) + Double(remaining.components.attoseconds) / 1e18
                    Thread.sleep(forTimeInterval: seconds)
                }
            }
            XCTAssertLessThanOrEqual(
                mismatch(before, inkRows()),
                2,
                "returning to Reading stays steady at \(offsetMs) ms without flitter or reload"
            )
        }
        app.buttons["reading-tools"].tap()
        XCTAssertEqual(app.buttons["ask-bar"].label, "Ask about An Apology for Idlers", "Ask restores the open article's context on tab return")
        app.terminate()
    }

    /// Pinning a hub tile onto the bottom tab bar adds a quick icon slot and unpinning removes it.
    @MainActor func testPinShortcutToTabBar() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        appearance = "dark"
        let app = launch(data: "\(base)/pin-tab", demo: true)
        tapTab(app, "Profile")
        let highlightsTile = app.buttons["profile-highlights"]
        XCTAssertTrue(highlightsTile.waitForExistence(timeout: 5), "Highlights bento tile exists")
        highlightsTile.press(forDuration: 1.0)
        let pin = app.buttons["Pin to Tab Bar"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5), "long-pressing a hub tile offers Pin to Tab Bar")
        pin.tap()
        let pinnedTab = app.otherElements["tab-bar"].buttons["Highlights"]
        XCTAssertTrue(pinnedTab.waitForExistence(timeout: 5), "pinned Highlights icon appears in the tab bar")
        XCTAssertEqual(app.otherElements["tab-bar"].buttons.count, 5, "tab bar now holds 4 core tabs + 1 pinned shortcut")
        pinnedTab.tap()
        XCTAssertTrue(app.navigationBars["Highlights"].waitForExistence(timeout: 5), "tapping the pinned icon opens Highlights directly")
        shoot("dark-pinned-tab")

        let library = app.otherElements["tab-bar"].buttons["Library"]
        let center = CGVector(dx: 0.5, dy: 0.5)
        let start = pinnedTab.coordinate(withNormalizedOffset: center)
        let end = library.coordinate(withNormalizedOffset: center)
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        end.press(forDuration: 0.05, thenDragTo: start, withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(app.navigationBars["Highlights"].waitForExistence(timeout: 5), "scrubbing back selects the pinned shortcut")
        XCTAssertTrue(pinnedTab.isSelected)

        pinnedTab.press(forDuration: 1.0)
        let unpin = app.buttons["Remove from Tab Bar"]
        XCTAssertTrue(unpin.waitForExistence(timeout: 5), "long-pressing a pinned tab offers Remove from Tab Bar")
        unpin.tap()
        XCTAssertTrue(pinnedTab.waitForNonExistence(timeout: 5), "unpinning removes the shortcut from the tab bar")

        // Exercise the narrowest layout and keep the user's display choices
        // across a cold launch. Restore defaults for the next journey.
        tapTab(app, "Profile")
        app.buttons["hub-edit-tabs"].tap()
        let labels = app.switches["tab-labels"].firstMatch
        XCTAssertTrue(labels.waitForExistence(timeout: 5))
        let preview = app.otherElements["tab-bar-preview"]
        let previewInbox = preview.buttons["Inbox"]
        let previewWriting = preview.buttons["Writing"]
        previewInbox.tap()
        XCTAssertTrue(previewInbox.isSelected)
        previewInbox.coordinate(withNormalizedOffset: center).press(
            forDuration: 0.05, thenDragTo: previewWriting.coordinate(withNormalizedOffset: center),
            withVelocity: .slow, thenHoldForDuration: 0.2
        )
        XCTAssertTrue(previewWriting.isSelected)
        XCTAssertTrue(app.navigationBars["Customize Tab Bar"].exists, "the preview leaves the real stack alone")
        let original = labels.value as? String
        let haptics = app.switches["tab-haptics"].firstMatch
        let originalHaptics = haptics.value as? String
        haptics.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        labels.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        app.buttons["Highlights, not pinned"].tap()
        app.buttons["Archive, not pinned"].tap()
        app.navigationBars["Customize Tab Bar"].buttons["Done"].tap()
        sleep(1)
        shoot("dark-icons-only")
        app.terminate()

        let again = launch(data: "\(base)/pin-tab", demo: false)
        let tabs = again.otherElements["tab-bar"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 5))
        XCTAssertEqual(tabs.buttons.count, 6)
        for title in ["Inbox", "Library", "Writing", "Highlights", "Archive", "Profile"] {
            let tab = tabs.buttons[title]
            XCTAssertTrue(tab.isHittable)
            XCTAssertGreaterThanOrEqual(tab.frame.width, 44)
            XCTAssertGreaterThanOrEqual(tab.frame.height, 44)
        }
        tapTab(again, "Profile")
        again.buttons["hub-edit-tabs"].tap()
        let restored = again.switches["tab-labels"].firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        XCTAssertNotEqual(restored.value as? String, original, "tab names retain the new setting")
        let restoredHaptics = again.switches["tab-haptics"].firstMatch
        XCTAssertNotEqual(restoredHaptics.value as? String, originalHaptics, "tab haptics retain the new setting")
        restoredHaptics.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        restored.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        sleep(1)
        shoot("dark-six-tab-preview")
        again.buttons["Highlights, pinned"].tap()
        again.buttons["Archive, pinned"].tap()
        again.navigationBars["Customize Tab Bar"].buttons["Done"].tap()
        again.terminate()
    }

    /// The place in the reader's bar, the bars brought back first.
    @MainActor private func place(_ app: XCUIApplication) -> String {
        showChrome(app)
        return app.staticTexts["place"].label
    }

    @MainActor private func toggleCompactToolbar(_ app: XCUIApplication) {
        let toggle = app.switches["compact-reader"].firstMatch
        // In Profile the options scroll. In the reader the same gesture first
        // expands the sheet. A 44 pt menu row is too short for a swipe on it.
        for _ in 0..<2 where !toggle.isHittable {
            let start = app.buttons["reader-margin"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -280)),
                        withVelocity: .fast, thenHoldForDuration: 0)
            _ = toggle.wait(for: \.isHittable, toEqual: true, timeout: 2)
        }
        if !toggle.isHittable { shoot("\(appearance)-toolbar-unreachable") }
        XCTAssertTrue(toggle.isHittable, "Compact toolbar is reachable from the reader and Profile")
        let before = toggle.value as? String
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertNotEqual(toggle.value as? String, before)
    }

    /// Brings the reader's bars back with a tap if reading put them away.
    @MainActor private func showChrome(_ app: XCUIApplication) {
        guard !app.buttons["appearance"].isHittable else { return }
        app.textViews["reader"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        sleep(1)
    }

    /// Opens Appearance, picks Auto paper and `mode` for the app, and closes it again.
    @MainActor private func choose(_ app: XCUIApplication, _ mode: String) {
        app.buttons["appearance"].tap()
        XCTAssertTrue(app.buttons["tone-auto"].waitForExistence(timeout: 5))
        app.buttons["tone-auto"].tap()
        app.otherElements["appearance-mode"].buttons[mode].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        sleep(2)
    }

    /// How light the reader's paper is, from 0 to 1, sampled in the margin beside the column.
    @MainActor private func ground() -> CGFloat {
        let image = XCUIScreen.main.screenshot().image
        guard let cg = image.cgImage else { return -1 }
        let x = Int(CGFloat(cg.width) * 0.02), y = cg.height / 2
        guard let pixel = cg.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return -1 }
        var rgba = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (0.299 * CGFloat(rgba[0]) + 0.587 * CGFloat(rgba[1]) + 0.114 * CGFloat(rgba[2])) / 255
    }

    /// Share of sampled pixels in `region` (normalised `0...1`) that carry real colour rather than
    /// achromatic paper or ink, used to assert that an inline painting actually drew.
    @MainActor private func colouredShare(in region: CGRect) -> Double {
        guard let cg = XCUIScreen.main.screenshot().image.cgImage else { return 0 }
        let rect = CGRect(
            x: (CGFloat(cg.width) * region.minX).rounded(),
            y: (CGFloat(cg.height) * region.minY).rounded(),
            width: max(1, (CGFloat(cg.width) * region.width).rounded()),
            height: max(1, (CGFloat(cg.height) * region.height).rounded())
        )
        guard let crop = cg.cropping(to: rect) else { return 0 }
        let width = crop.width, height = crop.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &rgba, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
        var coloured = 0, total = 0
        for y in stride(from: 0, to: height, by: 4) {
            for x in stride(from: 0, to: width, by: 4) {
                let i = (y * width + x) * 4
                let r = Int(rgba[i]), g = Int(rgba[i + 1]), b = Int(rgba[i + 2])
                if max(r, g, b) - min(r, g, b) > 18 { coloured += 1 }
                total += 1
            }
        }
        return total > 0 ? Double(coloured) / Double(total) : 0
    }

    /// The tallest upright run of ink pixels in `frame`, the caret's height, over a few frames so a
    /// blink can't hide it.
    @MainActor private func caretHeight(in frame: CGRect, app: XCUIApplication) -> Int {
        var tallest = 0
        for _ in 0..<6 {
            guard let cg = XCUIScreen.main.screenshot().image.cgImage else { continue }
            let scale = CGFloat(cg.width) / app.frame.width
            let rect = CGRect(x: frame.minX * scale, y: frame.minY * scale, width: frame.width * scale, height: min(frame.height, 360) * scale).integral
            guard let crop = cg.cropping(to: rect) else { continue }
            let width = crop.width, height = crop.height
            var rgba = [UInt8](repeating: 0, count: width * height * 4)
            guard let context = CGContext(data: &rgba, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
            for x in 0..<width {
                var run = 0
                for y in 0..<height {
                    let i = (y * width + x) * 4
                    if max(rgba[i], rgba[i + 1], rgba[i + 2]) < 110 { run += 1; tallest = max(tallest, run) } else { run = 0 }
                }
            }
            usleep(120_000)
        }
        return tallest
    }

    @MainActor private func launch(data: String, demo: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "INKLING_DATA_DIR": data,
            "INKLING_FAKE_AI": "1",
            "INKLING_FAKE_DELAY_MS": environment["INKLING_FAKE_DELAY_MS"] ?? "5",
            "INKLING_SILENT_SPEECH": "1",
            "INKLING_APPEARANCE": appearance,
        ]
        if demo {
            app.launchEnvironment["INKLING_DEMO"] = environment["INKLING_DEMO"]
            app.launchEnvironment["INKLING_FIXTURES"] = environment["INKLING_FIXTURES"]
        }
        app.launch()
        return app
    }

    @MainActor private func tapTab(_ app: XCUIApplication, _ title: String) {
        let target = app.otherElements["tab-bar"].buttons[title]
        if !target.waitForExistence(timeout: 2) {
            app.collectionViews.firstMatch.swipeDown()
            _ = target.waitForExistence(timeout: 3)
        }
        target.tap()
    }

    /// The list scrolled to its top, with the large title, so the Inbox's shots are taken alike.
    @MainActor private func toTop(_ app: XCUIApplication) {
        for _ in 0..<2 { app.collectionViews.firstMatch.swipeDown(velocity: .fast) }
        sleep(1)
    }

    @MainActor private func row(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.buttons["item-\(title)"].firstMatch
    }

    /// Presses and holds a word of the reader's text and chooses Highlight from the edit menu.
    @MainActor private func highlight(_ app: XCUIApplication, in reader: XCUIElement) {
        reader.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.62)).press(forDuration: 1.2)
        // UIKit can expose the action as a menu item or a button. Wait for
        // the action itself instead of choosing a type as the menu appears.
        let item = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Highlight")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "the edit menu offers Highlight")
        item.tap()
        sleep(1)
    }

    /// Opens the reader's Highlights menu, counts the passages in it and closes it.
    @MainActor private func highlights(_ app: XCUIApplication) -> Int {
        sleep(1)
        showChrome(app)
        if app.buttons["reading-tools"].exists { app.buttons["reading-tools"].tap() }
        app.buttons["highlights"].tap()
        _ = app.buttons["passage"].waitForExistence(timeout: 3)
        let count = app.buttons.matching(identifier: "passage").count
        if count == 0 { add(XCTAttachment(string: app.debugDescription)) }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        sleep(1)
        // Dismissing the menu can also toggle the reader's bars on iOS 26.
        showChrome(app)
        return count
    }

    @MainActor private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "iphone-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
