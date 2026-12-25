import InklingCore
import XCTest

/// The iPhone app on the Simulator: every tab in Light and Dark, swiping to archive, Ask
/// answering with a citation and keeping its conversation across tabs, and a highlight made in the
/// reader that is still there after the app is launched again. Each screenshot is an attachment
/// that apple/snap.sh exports.
nonisolated final class PhoneSnapshots: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }
    /// The appearance the app is launched in. The Simulator's own setting doesn't reach apps on a
    /// Simulator booted headless, so the app takes it from `INKLING_APPEARANCE`.
    var appearance = "light"
    /// 44 pt. XCUI subtracts fractional origins and can report 43.99999999999999.
    private let touchTarget: CGFloat = 44 - 0.001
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
            let dir = "\(base)/\(name)"
            let app = launch(data: dir, demo: true)
            let tabs = app.otherElements["tab-bar"]
            XCTAssertTrue(tabs.waitForExistence(timeout: 5), "the custom tab bar exists")
            XCTAssertEqual(slots(tabs), 5, "four tabs and Ask")
            for tab in ["Inbox", "Library", "Writing", "Appearance"] {
                XCTAssertTrue(tabs.buttons[tab].exists, "\(tab) is a tab")
            }
            let ask = app.buttons["ask"]
            XCTAssertEqual(ask.frame.midX, app.frame.midX, accuracy: 1, "Ask is in the middle of the tabs")
            XCTAssertGreaterThanOrEqual(ask.frame.width, touchTarget)
            toTop(app)
            let inboxBar = app.navigationBars["Inbox"]
            XCTAssertTrue(inboxBar.waitForExistence(timeout: 5), "Inbox navigation bar exists")
            XCTAssertLessThanOrEqual(inboxBar.frame.height, 76, "title and actions share one row")
            XCTAssertTrue(inboxBar.buttons["Search"].isHittable)
            XCTAssertTrue(inboxBar.buttons["add"].isHittable)
            XCTAssertEqual(inboxBar.buttons["Search"].frame.midY, inboxBar.buttons["add"].frame.midY, accuracy: 2)
            XCTAssertLessThanOrEqual(row(app, "Walking").frame.minY - inboxBar.frame.maxY, 68,
                                     "only the filter row separates the header from the first article")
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
            XCTAssertEqual(ask.label, "Ask")

            row(app, "An Apology for Idlers").tap()
            let reader = app.textViews["reader"]
            XCTAssertTrue(reader.waitForExistence(timeout: 10))
            sleep(1)
            XCTAssertEqual(tabs.buttons["Inbox"].frame.midX, tabFrame.midX, accuracy: 1, "opening a page keeps every tab under the same thumb")
            XCTAssertEqual(tabs.buttons["Inbox"].frame.midY, tabFrame.midY, accuracy: 1)
            XCTAssertEqual(ask.label, "Ask about An Apology for Idlers")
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
            let undo = app.buttons["undo-archive"]
            XCTAssertTrue(undo.waitForExistence(timeout: 3))
            shoot("\(name)-archive-undo")
            undo.tap()
            XCTAssertTrue(row(app, "Self-Reliance").waitForExistence(timeout: 3))
            XCTAssertFalse(undo.exists)
            row(app, "Self-Reliance").swipeLeft()
            if archive.waitForExistence(timeout: 1) { archive.tap() }
            XCTAssertTrue(row(app, "Self-Reliance").waitForNonExistence(timeout: 3))

            app.buttons["add"].tap()
            XCTAssertTrue(app.textFields["link"].waitForExistence(timeout: 5))
            shoot("\(name)-save-link")
            app.buttons["Cancel"].tap()
            sleep(1)

            tapTab(app, "Library")
            sleep(1)
            let libraryBar = app.navigationBars["Library"]
            XCTAssertTrue(libraryBar.waitForExistence(timeout: 5), "Library navigation bar exists")
            XCTAssertLessThanOrEqual(libraryBar.frame.height, 76)
            XCTAssertTrue(libraryBar.buttons["Search"].isHittable)
            let libraryFilter = app.buttons["library-filter-all"]
            XCTAssertTrue(libraryFilter.isHittable)
            XCTAssertLessThanOrEqual(libraryFilter.frame.minY - libraryBar.frame.maxY, 12)
            XCTAssertLessThanOrEqual(row(app, "Walden").frame.minY - libraryFilter.frame.maxY, 20)
            XCTAssertTrue(row(app, "Walden").exists && !row(app, "Walking").exists, "the Library holds books only")
            shoot("\(name)-library")

            openProfile(app)
            sleep(1)
            shoot("\(name)-profile")
            app.buttons["hub-edit-tabs"].tap()
            let customize = app.navigationBars["Customize Tab Bar"]
            XCTAssertTrue(customize.waitForExistence(timeout: 5), "Tabs & haptics opens Customize Tab Bar")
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
            openProfile(app)
            app.buttons["profile-appearance"].tap()
            XCTAssertTrue(density.waitForExistence(timeout: 5))
            density.buttons["Compact"].tap()
            app.buttons["reader-margin"].tap()
            app.buttons["Wide"].tap()
            sleep(1)
            shoot("\(name)-reading-settings")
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
            let again = launch(data: dir, demo: false)
            row(again, "An Apology for Idlers").tap()
            XCTAssertTrue(again.textViews["reader"].waitForExistence(timeout: 10))
            XCTAssertTrue(again.buttons["listen"].isHittable)
            XCTAssertEqual(highlights(again), 1, "the highlight is kept through a relaunch")
            showChrome(again)
            again.buttons["appearance"].tap()
            XCTAssertTrue(again.buttons["tone-sepia"].waitForExistence(timeout: 5))
            XCTAssertTrue(again.buttons["tone-sepia"].isSelected, "the paper is kept through a relaunch")
            let margin = again.buttons["reader-margin"]
            XCTAssertEqual(margin.value as? String, "Wide", "Profile and the reader share the saved margin")
            margin.tap()
            again.buttons["Standard"].tap()
            shoot("\(name)-reader-options")
            if name == "dark" {
                // The last setting is past the sheet's first height.
                let start = margin.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -280)))
                for paper in ["dusk", "night"] {
                    let tone = again.buttons["tone-\(paper)"]
                    tone.tap()
                    XCTAssertTrue(tone.wait(for: \.isSelected, toEqual: true, timeout: 3))
                    XCTAssertTrue(again.switches["match-paper"].firstMatch.isHittable)
                    shoot("\(name)-reader-options-\(paper)")
                }
                again.buttons["tone-sepia"].tap()
            }
            again.terminate()
        }
    }

    /// Ask in a book: reading shortcuts are immediately available, a named book is answered with
    /// a citation that opens its passage, and the conversation is still there in another tab.
    @MainActor func testAskAnswersWithACitationAcrossTabs() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        for name in appearances {
            appearance = name
            let app = launch(data: "\(base)/ask-\(name)", demo: true)
            tapTab(app, "Library")
            row(app, "Walden").tap()
            XCTAssertTrue(app.textViews["reader"].waitForExistence(timeout: 10))
            sleep(1)
            let ask = app.buttons["ask"]
            XCTAssertEqual(ask.label, "Ask about Walden", "Ask knows what is on screen")
            ask.tap()
            let field = app.descendants(matching: .any).matching(identifier: "ask-field").firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5), "Ask opens the composer directly")
            XCTAssertTrue(app.buttons["suggest-summarize"].exists)
            XCTAssertTrue(app.buttons["suggest-explain"].exists || app.buttons["suggest-recap"].exists)
            sleep(1)
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            shoot("\(name)-ask-open")
            app.buttons["ask-composer-add"].tap()
            XCTAssertTrue(app.buttons["attach-item"].waitForExistence(timeout: 5))
            sleep(1)
            shoot("\(name)-ask-add")
            app.buttons["ask-add-close"].tap()
            sleep(1)
            if !field.exists { ask.tap() }
            field.tap()
            let draft = "What does Walden say about simplicity?"
            field.typeText("Wrong question")
            app.buttons["ask-clear"].tap()
            XCTAssertTrue(field.isHittable && !app.buttons["ask-send"].isEnabled)
            field.typeText(draft)
            app.buttons["ask-close"].tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))
            ask.tap()
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            shoot("\(name)-ask-draft")
            XCTAssertFalse(app.keyboards.firstMatch.exists, "A saved question shouldn't open the keyboard")
            XCTAssertTrue(app.buttons["suggest-summarize"].isHittable)
            XCTAssertEqual(field.value as? String, draft)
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
            XCTAssertEqual(ask.label, "Ask", "in the Inbox it asks about nothing in particular")
            ask.tap()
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
        tapTab(app, "Appearance")
        let mode = app.buttons["reader-controls"].firstMatch
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        mode.tap()
        app.buttons["Tap only"].tap()
        app.buttons["tone-night"].tap()
        let link = app.switches["match-paper"].firstMatch
        if !link.isHittable || link.frame.maxY > app.otherElements["tab-bar"].frame.minY {
            let start = app.buttons["reader-margin"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -260)),
                        withVelocity: .fast, thenHoldForDuration: 0)
        }
        if !link.wait(for: \.isHittable, toEqual: true, timeout: 3) { shoot("light-appearance-link-location") }
        XCTAssertTrue(link.isHittable)
        link.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(link.value as? String, "1", "Match tabs can be enabled at the bottom of Appearance")
        shoot("dark-matching-tabs")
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
        XCTAssertFalse(app.buttons["ask"].isHittable, "Tap only still lets a tap hide the bars")
        tap.tap()
        sleep(1)
        tapTab(app, "Appearance")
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
        tapTab(app, "Appearance")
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

            if name == "light" {
                // The same place has two different scopes. A recap looks back,
                // while a summary should cite the new chapter.
                for (action, question, chapter) in [("recap", "Recap what I’ve read so far.", "Where I Lived"),
                                                    ("summarize", "Summarize this chapter.", "Economy")] {
                    app.buttons["ask"].tap()
                    let shortcut = app.buttons["suggest-\(action)"]
                    XCTAssertTrue(shortcut.waitForExistence(timeout: 5))
                    shortcut.tap()
                    let answer = app.otherElements.matching(identifier: "ask-turn").containing(.staticText, identifier: question).firstMatch
                    let citation = answer.buttons["citation-1"]
                    XCTAssertTrue(citation.waitForExistence(timeout: 15))
                    XCTAssertTrue(citation.label.contains(chapter), "Unexpected source for \(action): \(citation.label.prefix(80))")
                    if action == "recap" { XCTAssertFalse(citation.label.contains("Next: Economy")) }
                    app.buttons["ask-close"].tap()
                    XCTAssertTrue(app.otherElements["ask-panel"].waitForNonExistence(timeout: 3))
                }
            }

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
        let tools = app.buttons["ask"]
        for book in ["Walden", "Pride"] {
            library.press(forDuration: 1)
            let choice = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", book)).firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            choice.tap()
            XCTAssertTrue(tools.waitForExistence(timeout: 15))
            sleep(1)
            XCTAssertTrue(tools.label.hasPrefix("Ask about \(book)"))
        }
        library.tap()
        XCTAssertTrue(row(app, "Walden").waitForExistence(timeout: 5))
        XCTAssertTrue(tools.wait(for: \.label, toEqual: "Ask", timeout: 5), "back in Library, Ask is about nothing in particular")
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
    @MainActor func inkRows() -> [Bool] {
        guard let cg = XCUIScreen.main.screenshot().image.cgImage,
              // Compare the same 28% of the screen, clear of both the top fade and the sheet.
              let crop = cg.cropping(to: CGRect(x: 0, y: cg.height * 18 / 100, width: cg.width, height: cg.height * 28 / 100)) else { return [] }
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

    func mismatch(_ a: [Bool], _ b: [Bool]) -> Int {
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
        openProfile(app)
        app.buttons["profile-highlights"].tap()
        let passage = app.buttons["saved-passage"].firstMatch
        XCTAssertTrue(passage.waitForExistence(timeout: 5))
        let words = passage.label
        XCTAssertFalse(words.isEmpty)
        app.navigationBars.buttons["Search"].tap()
        let search = app.textFields["list-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertTrue(search.isHittable)
        XCTAssertFalse(app.otherElements["tab-bar"].buttons["Inbox"].isHittable, "the dock leaves room for search")
        search.typeText("xyz")
        XCTAssertTrue(passage.waitForNonExistence(timeout: 5))
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3))
        XCTAssertTrue(passage.waitForExistence(timeout: 5))
        search.typeText(words.lowercased())
        sleep(1)
        XCTAssertTrue(passage.isHittable)
        shoot("light-highlight-search")
        XCTAssertFalse(app.otherElements["tab-bar"].exists)
        passage.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Copy Quote"].waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        passage.tap()
        XCTAssertTrue(reader.waitForExistence(timeout: 10))
        XCTAssertTrue(app.otherElements["tab-bar"].buttons["Inbox"].wait(for: \.isHittable, toEqual: true, timeout: 3))
        XCTAssertEqual(highlights(app), 1)
    }

    @MainActor func testRetryUnreadableDraft() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        let data = URL(filePath: base).appending(path: "draft-retry")
        let folder = data.appending(path: "documents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "field-notes.md")
        // A valid title in the first 512 bytes is enough for the document list.
        let text = "# Field notes\n\n" + String(repeating: "Morning light. ", count: 48)
        let broken = Data(text.utf8) + Data([0xff])
        try broken.write(to: file)
        let app = launch(data: data.path, demo: false)
        defer { app.terminate() }
        tapTab(app, "Writing")
        app.buttons["doc-Field notes"].firstMatch.tap()
        let retry = app.buttons["retry-draft"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertFalse(app.textViews["editor"].exists || app.staticTexts["writing-status"].exists)
        shoot("light-draft-retry")
        XCTAssertEqual(try Data(contentsOf: file), broken)
        try Data(text.utf8).write(to: file, options: .atomic)
        retry.tap()
        let editor = app.textViews["editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue((editor.value as? String)?.contains("Morning light.") == true)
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
            app.navigationBars["Writing"].buttons["Search"].tap()
            let search = app.textFields["list-search"]
            XCTAssertTrue(search.waitForExistence(timeout: 4))
            search.typeText("Quiet Desk")
            XCTAssertTrue(doc.isHittable)
            shoot("\(name)-draft-search")
            search.typeText("x")
            XCTAssertTrue(doc.waitForNonExistence(timeout: 3))
            app.buttons["close-search"].tap()
            XCTAssertTrue(doc.waitForExistence(timeout: 4))
            doc.tap()
            let editor = app.textViews["editor"]
            XCTAssertTrue(editor.waitForExistence(timeout: 10), "TextKit 2 writing editor opens")
            sleep(1)
            shoot("\(name)-writing")

            // Ask Fix grammar (INKLING_FAKE_AI=1) and review inline.
            XCTAssertFalse(app.buttons["fix-grammar"].exists || app.buttons["ask-send"].exists, "the page has no chips or field of its own")
            app.buttons["ask"].tap()
            let fix = app.buttons["suggest-fixGrammar"]
            XCTAssertTrue(fix.waitForExistence(timeout: 5), "in Writing, Ask offers Fix grammar")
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
            openProfile(app)

            // 1. Signed-out state.
            let signIn = app.buttons["sign-in-google"]
            XCTAssertTrue(signIn.waitForExistence(timeout: 5), "Sign in with Google button shows when signed out")
            sleep(1)
            shoot("\(name)-sign-in")

            // 2. Sign in against the fake server (auto-syncs staged articles and remote doc).
            signIn.tap()
            let newsletters = app.buttons["profile-newsletters"]
            XCTAssertTrue(newsletters.waitForExistence(timeout: 10), "signed in, Profile has the newsletter address")
            sleep(1)
            shoot("\(name)-profile-signed-in")

            // A new sender waits: approving lets their letter in, and mail that only claims an address is its own choice.
            newsletters.tap()
            let approve = app.buttons["approve-ana@shore.example"]
            XCTAssertTrue(approve.waitForExistence(timeout: 10), "a new sender waits for approval")
            XCTAssertTrue(app.buttons["copy-newsletter-address"].exists, "the address is here to copy")
            sleep(1)
            shoot("\(name)-newsletters")
            for control in [approve, app.buttons["block-ana@shore.example"]] {
                XCTAssertGreaterThanOrEqual(control.frame.height, 44, "\(control.label) has room for a finger")
            }
            app.buttons["block-unconfirmed editor@paper.example"].tap()
            XCTAssertTrue(app.buttons["approve-unconfirmed editor@paper.example"].waitForExistence(timeout: 5))
            approve.tap()
            XCTAssertTrue(approve.waitForNonExistence(timeout: 10) && app.buttons["block-ana@shore.example"].exists, "approved, the sender moves to the approved ones")
            sleep(1)
            shoot("\(name)-newsletters-decided")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            app.buttons["settings"].tap()
            let signOut = app.buttons["sign-out"]
            XCTAssertTrue(signOut.waitForExistence(timeout: 10), "Sign in succeeds and shows signed-in settings")
            signOut.tap()
            let cancel = app.buttons["Cancel"].firstMatch
            XCTAssertTrue(cancel.waitForExistence(timeout: 5))
            shoot("\(name)-confirm-sign-out")
            cancel.tap()
            XCTAssertTrue(signOut.wait(for: \.isHittable, toEqual: true, timeout: 5))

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
            XCTAssertTrue(row(app, "Letters from the Shore").waitForExistence(timeout: 10), "the approved sender's letter lands in Inbox")
            let waiting = app.buttons["waiting-senders"]
            XCTAssertTrue(waiting.waitForExistence(timeout: 5), "the Inbox says someone still waits")
            shoot("\(name)-inbox-waiting-sender")
            waiting.tap()
            XCTAssertTrue(app.buttons["approve-mara@field.example"].waitForExistence(timeout: 5), "and opens who")
            app.navigationBars.buttons.element(boundBy: 0).tap()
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
            openProfile(app)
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
            "held": [
                ["address": "mara@field.example", "verified": true, "name": "Field Notes Weekly", "subject": "Please confirm your subscription", "html": newsletterHTML],
                ["address": "editor@paper.example", "verified": false, "name": "The Evening Paper", "subject": "Your account needs attention", "html": newsletterHTML],
                ["address": "ana@shore.example", "verified": true, "name": "Letters from the Shore", "subject": "Letters from the Shore",
                 "html": newsletterHTML.replacing("Sunday Reading Dispatch", with: "Letters from the Shore")],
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
    /// the Simulator. Driven by `apple/bench.sh`.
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

    @MainActor func testReceiveSharedArticle() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        appearance = "light"
        let dir = "\(base)/shared-link"
        let server = try SharedPageServer()
        defer { server.stop() }
        for _ in 0..<50 where server.port == nil { usleep(50_000) }
        let port = try XCTUnwrap(server.port)
        let app = launch(data: dir, demo: false, sharing: true)
        XCTAssertTrue(app.otherElements["tab-bar"].waitForExistence(timeout: 8))
        // The isolated QA App Group survives interrupted runs, including their
        // stopped loopback servers. Exercise Remove on those fixtures first.
        let remove = app.buttons["share-remove"]
        if remove.waitForExistence(timeout: 2) {
            for _ in 0..<12 {
                guard remove.exists else { break }
                remove.tap()
                let alert = app.alerts.firstMatch
                let fixture = NSPredicate(format: "label BEGINSWITH 'http://127.0.0.1:' AND (label ENDSWITH '/pools' OR label ENDSWITH '/guide')")
                guard alert.staticTexts.matching(fixture).firstMatch.waitForExistence(timeout: 3) else {
                    XCTFail("Unexpected URL in the QA share queue")
                    return
                }
                alert.buttons["Remove from queue"].tap()
                XCTAssertTrue(alert.waitForNonExistence(timeout: 3))
            }
            XCTAssertTrue(remove.waitForNonExistence(timeout: 3))
        }
        let source = XCUIApplication(bundleIdentifier: "com.tobygodat.inkling.share-source")
        source.launchEnvironment["INKLING_FAKE_AI"] = "1"
        source.launchEnvironment["INKLING_DATA_DIR"] = dir
        source.launchEnvironment["INKLING_SHARE_URL"] = "http://127.0.0.1:\(port)/pools"
        source.launch()
        defer { source.terminate() }
        func send(asText: Bool, library: Bool = false) {
            let share = source.buttons[asText ? "send-text" : "send-article"]
            XCTAssertTrue(share.waitForExistence(timeout: 5))
            share.tap()
            let inkling = source.descendants(matching: .any).matching(NSPredicate(format: "label == 'Inkling QA'")).firstMatch
            if !inkling.waitForExistence(timeout: 10) {
                let more = source.buttons["More"].firstMatch
                XCTAssertTrue(more.exists)
                more.tap()
            }
            XCTAssertTrue(inkling.waitForExistence(timeout: 5))
            if !asText && !library {
                sleep(1)
                shoot("light-share-sheet")
            }
            inkling.tap()
            let save = source.buttons["share-save"]
            XCTAssertTrue(save.waitForExistence(timeout: 8))
            XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 4))
            XCTAssertEqual(save.label, library ? "Save to Library" : "Save to Inbox")
            XCTAssertLessThanOrEqual(save.frame.maxY, source.frame.maxY - 30,
                                     "Save is clear of the home indicator")
            shoot(library ? "light-share-to-library" : asText ? "light-save-from-text" : "light-save-to-inkling")
            save.tap()
            XCTAssertTrue(save.waitForNonExistence(timeout: 5))
            sleep(1)
        }
        send(asText: false)
        app.activate()
        XCTAssertTrue(app.buttons["share-retry"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Save a Link"].exists)
        XCTAssertTrue(app.buttons["share-remove"].isHittable)
        shoot("light-shared-link-waiting")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '503'")).firstMatch.exists, "The reason is visible before opening Details")
        app.buttons["share-remove"].tap()
        XCTAssertTrue(app.buttons["Remove from queue"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["share-failure"].tap()
        let keep = app.buttons["Keep for later"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        shoot("light-shared-link-details")
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS '/pools'")).firstMatch.exists)
        keep.tap()
        // The link must still be there after a failed request and a restart.
        app.terminate()
        let again = launch(data: dir, demo: false, sharing: true)
        let retry = again.buttons["share-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        server.restore()
        retry.tap()
        let article = row(again, "Notes from the tidal pools")
        XCTAssertTrue(article.waitForExistence(timeout: 10))
        XCTAssertFalse(retry.exists)
        sleep(1)
        shoot("light-shared-inbox")
        article.tap()
        XCTAssertTrue(again.textViews["reader"].waitForExistence(timeout: 10))
        sleep(1)
        shoot("light-shared-reader")
        again.buttons["place"].tap()
        let archive = again.buttons["archive-from-reader"]
        XCTAssertTrue(archive.waitForExistence(timeout: 5))
        XCTAssertTrue(again.descendants(matching: .any)["open-original"].isHittable)
        archive.tap()
        XCTAssertTrue(archive.wait(for: \.label, toEqual: "Bring back to Inbox", timeout: 3))
        shoot("light-reader-bring-back")
        archive.tap()
        XCTAssertTrue(archive.wait(for: \.label, toEqual: "Archive article", timeout: 3))
        again.buttons["close-reading-details"].tap()
        let done = again.links["Finish & archive"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(again.textViews["reader"].waitForNonExistence(timeout: 5))
        openProfile(again)
        again.buttons["profile-activity"].tap()
        let finished = again.buttons["activity-item-Notes from the tidal pools"]
        XCTAssertTrue(finished.waitForExistence(timeout: 5))
        XCTAssertTrue(finished.label.contains("Finished"), "Finishing a short article is counted even without a scroll")
        finished.tap()
        XCTAssertTrue(again.textViews["reader"].waitForExistence(timeout: 10))
        XCTAssertEqual(again.buttons["place"].label, "Finished", "The reader and activity agree even on a one-screen page")
        // Many apps share a title and a link as plain text. An anchor on the
        // same URL must restore the archived item with its saved place.
        tapTab(again, "Inbox")
        XCTAssertTrue(article.waitForNonExistence(timeout: 5))
        source.activate()
        send(asText: true)
        again.activate()
        XCTAssertTrue(article.waitForExistence(timeout: 10))
        article.tap()
        XCTAssertTrue(again.textViews["reader"].waitForExistence(timeout: 10))
        XCTAssertEqual(again.buttons["place"].label, "Finished")
        again.navigationBars.buttons.element(boundBy: 0).tap()
        openProfile(again)
        again.buttons["profile-sources"].tap()
        again.buttons["sources-routing"].tap()
        let links = again.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Shared links'")).firstMatch
        XCTAssertTrue(links.waitForExistence(timeout: 4))
        links.tap()
        let library = again.buttons.matching(NSPredicate(format: "label == 'Library' AND identifier != 'tab-library'")).firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 4))
        library.tap()
        let explanation = again.staticTexts["routing-explanation"]
        XCTAssertTrue(explanation.waitForExistence(timeout: 4))
        XCTAssertLessThanOrEqual(explanation.frame.maxY, again.frame.maxY - 30)
        shoot("light-source-routing")
        again.buttons["Done"].tap()
        tapTab(again, "Library")
        XCTAssertEqual(try SourceCatalog.load(at: URL(filePath: dir)).defaults["share"], .library)
        source.terminate()
        source.launchEnvironment["INKLING_SHARE_URL"] = "http://127.0.0.1:\(port)/guide"
        source.launch()
        send(asText: false, library: true)
        again.activate()
        XCTAssertTrue(row(again, "Reading the shore").waitForExistence(timeout: 12))
        XCTAssertFalse(article.exists, "Changing the destination keeps previous shares in place")
        shoot("light-shared-library")
        backgroundAndQuit(again)
        let catalog = try SourceCatalog.load(at: URL(filePath: dir))
        let saved = try XCTUnwrap(Library.open(data: dir).items().first { $0.title == "Reading the shore" })
        XCTAssertEqual(catalog.destinations[saved.id], .library)
    }

    @MainActor func testReadSourceNotesAndPreview() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        let server = try SharedPageServer()
        defer { server.stop() }
        for _ in 0..<50 where server.port == nil { usleep(50_000) }
        let port = try XCTUnwrap(server.port)
        for name in appearances {
            appearance = name
            server.restore()
            server.showArtwork(false)
            let dir = "\(base)/notes-\(name)"
            let app = launch(data: dir, demo: false)
            app.buttons["add"].tap()
            let field = app.textFields["link"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText("http://127.0.0.1:\(port)/guide")
            app.buttons["save"].tap()
            let article = row(app, "Reading the shore")
            XCTAssertTrue(article.waitForExistence(timeout: 10))
            let old = try XCTUnwrap(Library.open(data: dir).items().first)
            XCTAssertNil(old.icon)
            XCTAssertNil(old.picture)
            server.showArtwork(true)
            article.press(forDuration: 1)
            let restore = app.buttons["Restore images and notes"]
            XCTAssertTrue(restore.waitForExistence(timeout: 4))
            restore.tap()
            let restored = NSPredicate { _, _ in
                guard let item = try? Library.open(data: dir).items().first else { return false }
                return item.id == old.id && item.icon != nil && item.picture != nil && item.added == old.added
            }
            let ready = XCTNSPredicateExpectation(predicate: restored, object: nil)
            wait(for: [ready], timeout: 8)
            shoot("\(name)-restored-images")
            article.tap()
            let reader = app.textViews["reader"]
            XCTAssertTrue(reader.waitForExistence(timeout: 10))
            let link = reader.links["tidal pools"].firstMatch
            XCTAssertTrue(link.wait(for: \.isHittable, toEqual: true, timeout: 5))
            let place = app.buttons["place"].label
            let close = app.buttons["close-reference"].firstMatch
            let open = app.buttons["preview-open"]
            let save = app.buttons["preview-save"]
            let body = app.staticTexts["preview-body"].firstMatch
            shoot("\(name)-reader-sources")
            server.disconnect()
            link.tap()
            let retry = app.buttons["preview-retry"]
            XCTAssertTrue(retry.waitForExistence(timeout: 6))
            XCTAssertTrue(open.isHittable)
            shoot("\(name)-preview-offline")
            server.restore()
            retry.tap()
            XCTAssertTrue(body.waitForExistence(timeout: 5))
            XCTAssertTrue(body.label.contains("After the summer storms"))
            XCTAssertTrue(save.isEnabled)
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            // On a narrow phone this link wraps, and the middle of its frame falls between the words.
            reader.links["highest tide"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 1))
                .withOffset(CGVector(dx: 8, dy: -12)).tap()
            XCTAssertTrue(body.waitForExistence(timeout: 5))
            XCTAssertEqual(app.staticTexts["preview-title"].label, "Tide")
            XCTAssertTrue(body.label.contains("rise or fall in sea level"))
            shoot("\(name)-glossary-preview")
            // The page behind the sheet has the same link.
            let furtherReading = app.staticTexts["preview-paragraph-1"].links["Notes from the tidal pools"].firstMatch
            XCTAssertTrue(furtherReading.wait(for: \.isHittable, toEqual: true, timeout: 4))
            furtherReading.tap()
            let title = app.staticTexts["preview-title"].firstMatch
            XCTAssertTrue(title.wait(for: \.label, toEqual: "Notes from the tidal pools", timeout: 6))
            XCTAssertTrue(save.isEnabled, "Following a link is not a save")
            // A real external handoff with only a loopback URL. The sheet
            // and the whole path back to the reader survive it.
            open.tap()
            XCTAssertTrue(inBackground(app))
            app.activate()
            XCTAssertTrue(title.wait(for: \.label, toEqual: "Notes from the tidal pools", timeout: 5))
            app.navigationBars.buttons["Back"].firstMatch.tap()
            XCTAssertTrue(title.wait(for: \.label, toEqual: "Tide", timeout: 5))
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            let note = reader.links["1"].firstMatch
            XCTAssertTrue(note.wait(for: \.isHittable, toEqual: true, timeout: 5))
            // Aim beside the superscript as a finger would.
            note.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: -14, dy: 0)).tap()
            let source = app.staticTexts["reference-note"].links["Notes from the tidal pools"].firstMatch
            XCTAssertTrue(source.waitForExistence(timeout: 5))
            shoot("\(name)-margin-note")
            source.tap()
            XCTAssertTrue(body.waitForExistence(timeout: 5))
            XCTAssertTrue(open.isHittable)
            XCTAssertTrue(save.isHittable)
            shoot("\(name)-link-preview")
            XCTAssertGreaterThanOrEqual(save.frame.height, touchTarget)
            XCTAssertGreaterThanOrEqual(open.frame.height, touchTarget)
            save.tap()
            XCTAssertTrue(save.wait(for: \.label, toEqual: "Saved", timeout: 8))
            XCTAssertFalse(save.isEnabled)
            shoot("\(name)-link-saved")
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            XCTAssertEqual(app.buttons["place"].label, place)
            server.disconnect()
            link.tap()
            XCTAssertTrue(body.waitForExistence(timeout: 5), "The saved page previews offline")
            XCTAssertFalse(save.isEnabled)
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            reader.links["2"].firstMatch.tap()
            let more = app.staticTexts["reference-note"].firstMatch
            XCTAssertTrue(more.waitForExistence(timeout: 5))
            XCTAssertEqual(more.label, "Spring tides occur twice a month.")
            close.tap()
            app.terminate()
            let reopened = launch(data: dir, demo: false)
            XCTAssertTrue(row(reopened, "Reading the shore").waitForExistence(timeout: 6))
            XCTAssertTrue(row(reopened, "Notes from the tidal pools").exists)
            XCTAssertEqual(try Library.open(data: dir).items().count, 2, "Only Save adds a page")
            reopened.terminate()
        }
    }

    @MainActor func testReadingActivityAndProgress() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        for name in appearances {
            appearance = name
            let dir = "\(base)/activity-\(name)"
            let app = launch(data: dir, demo: true)
            let title = "An Apology for Idlers"
            let filters = app.otherElements["inbox-filter"]
            filters.buttons["In progress"].tap()
            XCTAssertTrue(row(app, title).waitForExistence(timeout: 5))
            XCTAssertFalse(row(app, "Walking").exists)
            sleep(1)
            shoot("\(name)-in-progress")
            filters.buttons["All"].tap()
            XCTAssertTrue(row(app, "Walking").waitForExistence(timeout: 5))
            row(app, title).tap()
            let reader = app.textViews["reader"]
            XCTAssertTrue(reader.waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["listen"].isHittable)
            sleep(1)
            shoot("\(name)-activity-reader")
            let folder = URL(filePath: dir)
            if name == "light" {
                XCUIDevice.shared.press(.home)
                XCTAssertTrue(inBackground(app))
                let paused = try ReadingHistory.load(from: folder).day(.now).seconds
                XCTAssertGreaterThan(paused, 0)
                sleep(4)
                let returned = Date.now
                app.activate()
                XCTAssertTrue(app.buttons["place"].wait(for: \.isHittable, toEqual: true, timeout: 4))
                app.buttons["place"].tap()
                XCTAssertTrue(app.buttons["close-reading-details"].waitForExistence(timeout: 4))
                let total = try ReadingHistory.load(from: folder).day(.now).seconds
                XCTAssertLessThan(total - paused, Date.now.timeIntervalSince(returned) + 1, "Time in the background is excluded")
                app.buttons["close-reading-details"].tap()
            }
            highlight(app, in: reader)
            showChrome(app)
            app.buttons["place"].tap()
            XCTAssertTrue(app.buttons["passage"].waitForExistence(timeout: 5))
            let elapsed = app.staticTexts["time-in-item"]
            XCTAssertTrue(elapsed.exists && !elapsed.label.hasPrefix("0 min"))
            sleep(1)
            shoot("\(name)-reading-details")
            app.buttons["close-reading-details"].tap()
            tapTab(app, "Library")
            openProfile(app)
            XCTAssertTrue(app.buttons["profile-activity"].waitForExistence(timeout: 5))
            sleep(1)
            shoot("\(name)-activity-profile")
            app.buttons["profile-activity"].tap()
            let entry = app.buttons["activity-item-\(title)"]
            XCTAssertTrue(entry.waitForExistence(timeout: 5))
            let today = app.staticTexts["activity-time"]
            let duration = today.label
            XCTAssertFalse(duration.isEmpty || duration == "0 min")
            app.buttons["reading-goal"].tap()
            app.buttons["15 min"].tap()
            sleep(1)
            shoot("\(name)-reading-activity")
            app.buttons["activity-day-5"].tap()
            XCTAssertTrue(entry.waitForNonExistence(timeout: 3))
            app.buttons["activity-previous"].tap()
            XCTAssertTrue(app.buttons["activity-next"].isEnabled)
            app.buttons["activity-next"].tap()
            app.buttons["activity-day-6"].tap()
            XCTAssertTrue(entry.waitForExistence(timeout: 5))
            XCTAssertEqual(today.label, duration, "Time in Profile is excluded")
            app.terminate()
            try addEarlierDays(to: folder)
            let again = launch(data: dir, demo: true)
            openProfile(again)
            again.buttons["profile-activity"].tap()
            let kept = again.buttons["activity-item-\(title)"]
            XCTAssertTrue(kept.waitForExistence(timeout: 5))
            XCTAssertEqual(again.staticTexts["activity-time"].label, duration)
            XCTAssertTrue(again.buttons["reading-goal"].label.contains("15 min"))
            let current = again.buttons["activity-day-6"]
            let yesterday = again.buttons["activity-day-5"]
            current.press(forDuration: 0.05, thenDragTo: yesterday, withVelocity: .slow, thenHoldForDuration: 0.1)
            XCTAssertTrue(yesterday.wait(for: \.isSelected, toEqual: true, timeout: 3))
            XCTAssertEqual(again.staticTexts["activity-time"].label, "17 min")
            sleep(1)
            shoot("\(name)-activity-example-week")
            current.tap()
            again.buttons["reading-goal"].tap()
            again.buttons["Off"].tap()
            kept.tap()
            XCTAssertTrue(again.textViews["reader"].waitForExistence(timeout: 10))
            XCTAssertEqual(again.buttons["ask"].label, "Ask about \(title)")
            again.terminate()
        }
    }

    /// The real session supplies today's totals and one real library ID. Only
    /// the earlier days are fixtures, confined to this test's temporary shelf.
    private func addEarlierDays(to folder: URL) throws {
        var history = try ReadingHistory.load(from: folder)
        let item = try XCTUnwrap(history.day(.now).byItem.keys.first)
        let calendar = Calendar.current
        let noon = try XCTUnwrap(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: .now))
        for (index, minutes) in [9, 22, 14, 0, 26, 17].enumerated() where minutes > 0 {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: index - 6, to: noon))
            let start = ContinuousClock.now
            var session = ReadingSession(item: item, now: start)
            for minute in 1...minutes {
                session.record(in: &history, now: start + .seconds(minute * 60),
                               date: day.addingTimeInterval(Double(minute * 60)), interacted: true)
            }
        }
        try history.save(to: folder)
    }

    @MainActor func testReadingControlsAtLargeType() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        appearance = "light"
        let app = launch(data: "\(base)/large-reader", demo: true, largeType: true)
        let article = row(app, "An Apology for Idlers")
        XCTAssertTrue(article.waitForExistence(timeout: 8))
        XCTAssertGreaterThan(article.frame.height, 90)
        shoot("light-large-inbox")
        article.tap()
        XCTAssertTrue(app.textViews["reader"].waitForExistence(timeout: 10))
        sleep(1)
        shoot("light-large-reader")
        for id in ["place", "appearance", "ask"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(button.frame.width, touchTarget)
            XCTAssertGreaterThanOrEqual(button.frame.height, touchTarget)
        }
        app.buttons["ask"].tap()
        XCTAssertTrue(app.buttons["suggest-summarize"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["suggest-recap"].isHittable)
        XCTAssertTrue(app.buttons["ask-close"].isHittable)
        shoot("light-large-ask")
        app.buttons["ask-close"].tap()
        XCTAssertTrue(app.otherElements["ask-panel"].waitForNonExistence(timeout: 3))
        app.buttons["place"].tap()
        XCTAssertTrue(app.buttons["close-reading-details"].waitForExistence(timeout: 5))
        shoot("light-large-details")
        app.buttons["close-reading-details"].tap()
        tapTab(app, "Library")
        let filters = app.otherElements["library-filter"]
        XCTAssertTrue(filters.waitForExistence(timeout: 5))
        let menu = app.buttons["library-filter-menu"]
        let choices = menu.exists ? ["menu"] : ["all", "reading", "finished", "archived"]
        // XCUI subtracts fractional origins and can report 43.999999999999986 for 44 pt.
        let minimum: CGFloat = 44 - 0.001
        var edge = app.frame.minX
        for choice in choices {
            let button = app.buttons["library-filter-\(choice)"]
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(button.frame.height, minimum)
            XCTAssertGreaterThanOrEqual(button.frame.width, minimum)
            XCTAssertGreaterThanOrEqual(button.frame.minX, edge)
            XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX)
            edge = button.frame.maxX
        }
        shoot("light-large-library")
        openProfile(app)
        app.buttons["profile-activity"].tap()
        XCTAssertTrue(app.buttons["activity-day-6"].waitForExistence(timeout: 5))
        shoot("light-large-activity")
        tapTab(app, "Inbox")
        let appearanceButton = app.buttons["appearance"]
        XCTAssertTrue(appearanceButton.wait(for: \.isHittable, toEqual: true, timeout: 5))
        appearanceButton.tap()
        let size = app.descendants(matching: .any)["size"].firstMatch
        XCTAssertTrue(size.waitForExistence(timeout: 5))
        let sizeValue = try XCTUnwrap(size.value as? String)
        XCTAssertGreaterThan(try XCTUnwrap(Double(sizeValue)), 19, "The page follows the larger system body size")
        shoot("light-large-appearance")
        app.terminate()

        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        tapTab(app, "Library")
        XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertGreaterThanOrEqual(menu.frame.height, minimum)
        menu.tap()
        let archived = app.buttons["Archived"].firstMatch
        XCTAssertTrue(archived.waitForExistence(timeout: 5))
        archived.tap()
        XCTAssertTrue(menu.wait(for: \.label, toEqual: "Archived", timeout: 5))
        shoot("light-largest-library-archive")
        app.terminate()
    }

    @MainActor func testListeningFollowsThePassage() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        for name in appearances {
            appearance = name
            let app = launch(data: "\(base)/listening-\(name)", demo: true, silentSpeech: true)
            let article = row(app, "An Apology for Idlers")
            XCTAssertTrue(article.waitForExistence(timeout: 6))
            article.tap()
            let reader = app.textViews["reader"]
            let listen = app.buttons["listen"]
            let pause = app.buttons["pause-listening"]
            let resume = app.buttons["resume-listening"]
            let stop = app.buttons["stop-listening"]
            XCTAssertTrue(listen.wait(for: \.isHittable, toEqual: true, timeout: 10))
            listen.tap()
            XCTAssertTrue(pause.waitForExistence(timeout: 5))
            for id in ["previous-sentence", "pause-listening", "next-sentence", "listening-speed", "stop-listening"] {
                let button = app.buttons[id]
                XCTAssertTrue(button.isHittable, id)
                XCTAssertGreaterThanOrEqual(button.frame.height, touchTarget, id)
                XCTAssertGreaterThanOrEqual(button.frame.width, touchTarget, id)
            }
            app.buttons["next-sentence"].tap()
            app.buttons["previous-sentence"].tap()
            shoot("\(name)-reader-listening")
            pause.tap()
            XCTAssertTrue(resume.waitForExistence(timeout: 3))
            app.buttons["listening-speed"].tap()
            let close = app.buttons["close-voice-settings"]
            XCTAssertTrue(close.waitForExistence(timeout: 3))
            XCTAssertTrue(app.buttons["download-voices"].isHittable)
            shoot("\(name)-reader-voices")
            close.tap()
            resume.tap()
            XCTAssertTrue(pause.waitForExistence(timeout: 3))
            reader.swipeUp(velocity: .slow)
            let follow = app.buttons["follow-listening"]
            XCTAssertTrue(follow.wait(for: \.isHittable, toEqual: true, timeout: 4))
            follow.tap()
            XCTAssertTrue(follow.waitForNonExistence(timeout: 3))
            stop.tap()
            showChrome(app)
            XCTAssertTrue(listen.isHittable)
            reader.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.62)).press(forDuration: 1.2)
            let selected = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Listen")).firstMatch
            XCTAssertTrue(selected.waitForExistence(timeout: 4))
            selected.tap()
            XCTAssertTrue(pause.waitForExistence(timeout: 3))
            stop.tap()
            XCTAssertTrue(listen.waitForExistence(timeout: 3))
            app.terminate()
        }
    }

    @MainActor func testReadingShortcuts() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        appearance = "light"
        let app = launch(data: "\(base)/reading-shortcuts", demo: true)
        row(app, "An Apology for Idlers").tap()
        let reader = app.textViews["reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 10))
        sleep(1)
        let word = reader.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.62))
        word.press(forDuration: 1.2)
        let ask = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Ask")).firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        ask.tap()
        XCTAssertTrue(app.buttons["ask-selection"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["suggest-explain"].isHittable)
        XCTAssertTrue(app.buttons["suggest-summarize"].isHittable)
        shoot("light-ask-selection")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "Ask on a selection should open the actions first")
        app.buttons["ask-close"].tap()
        XCTAssertTrue(app.otherElements["ask-panel"].waitForNonExistence(timeout: 3))
        word.press(forDuration: 1.2)
        let explain = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Explain")).firstMatch
        XCTAssertTrue(explain.waitForExistence(timeout: 5))
        shoot("light-reading-selection")
        explain.tap()
        XCTAssertTrue(app.buttons["citation-1"].firstMatch.waitForExistence(timeout: 15))
        sleep(1)
        shoot("light-explanation")
        app.buttons["ask-close"].tap()
        reader.swipeUp(velocity: .slow)
        sleep(1)
        showChrome(app)
        for (action, question) in [("recap", "Recap what I’ve read so far."), ("summarize", "Summarize this article.")] {
            app.buttons["ask"].tap()
            let button = app.buttons["suggest-\(action)"]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            XCTAssertFalse(app.keyboards.firstMatch.exists, "Reading shortcuts leave the page visible until someone taps the field")
            if action == "recap" { shoot("light-reading-recap-actions") }
            button.tap()
            let answer = app.otherElements.matching(identifier: "ask-turn").containing(.staticText, identifier: question).firstMatch
            XCTAssertTrue(answer.buttons["citation-1"].waitForExistence(timeout: 15))
            XCTAssertFalse(answer.buttons["citation-1"].label.contains("Wikisource"), "An article citation should skip the generated site and reading time")
            sleep(1)
            shoot("light-reading-\(action)")
            app.buttons["ask-close"].tap()
            XCTAssertTrue(app.otherElements["ask-panel"].waitForNonExistence(timeout: 3))
        }
        app.terminate()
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
        XCTAssertEqual(app.buttons["ask"].label, "Ask", "what Ask is about stays with its page")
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
        XCTAssertEqual(app.buttons["ask"].label, "Ask about An Apology for Idlers", "Ask restores the open article's context on tab return")
        tapTab(app, "Inbox")
        let search = app.navigationBars["Inbox"].buttons["Search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        let field = app.textFields["list-search"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText("Walking")
        row(app, "Walking").tap()
        XCTAssertTrue(reader.waitForExistence(timeout: 10))
        XCTAssertTrue(tabs.buttons["Inbox"].isHittable)
        for tab in ["Writing", "Library"] {
            tapTab(app, tab)
            XCTAssertTrue(app.buttons["ask"].wait(for: \.isHittable, toEqual: true, timeout: 3), "\(tab) keeps Ask")
            XCTAssertTrue(tabs.buttons[tab].isHittable, "a search open in one tab leaves the others their bar")
        }
        tapTab(app, "Inbox")
        XCTAssertTrue(reader.waitForExistence(timeout: 5))
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        let close = app.buttons["close-search"]
        // iOS now and then snaps a test's swipe back, even in an app that is only a list and a page.
        var back = false
        for _ in 0..<3 where !back {
            edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)))
            back = close.wait(for: \.isHittable, toEqual: true, timeout: 5)
        }
        XCTAssertTrue(back, "an edge swipe leaves a way out of search")
        XCTAssertEqual(field.value as? String, "Walking")
        XCTAssertFalse(row(app, "An Apology for Idlers").exists)
        shoot("light-search-return")
        close.tap()
        XCTAssertTrue(row(app, "An Apology for Idlers").waitForExistence(timeout: 3))
        XCTAssertTrue(tabs.buttons["Inbox"].isHittable)
        app.terminate()
    }

    @MainActor func testProfileFromEveryTab() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        appearance = "light"
        let app = launch(data: "\(base)/profile", demo: true)
        let tabs = app.otherElements["tab-bar"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 5))
        XCTAssertFalse(tabs.buttons["Profile"].exists)
        let button = app.navigationBars.buttons["open-profile"]
        var first: CGRect?
        for title in ["Inbox", "Library", "Writing", "Appearance"] {
            if title != "Inbox" { tapTab(app, title) }
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 4))
            shoot("light-root-\(title.lowercased())")
            if let first {
                XCTAssertEqual(button.frame.midX, first.midX, accuracy: 1)
                XCTAssertEqual(button.frame.midY, first.midY, accuracy: 1)
            } else { first = button.frame }
            XCTAssertGreaterThanOrEqual(button.frame.minX, 9)
            XCTAssertLessThan(button.frame.minX, 32)
            let heading = app.navigationBars[title].staticTexts["page-heading"]
            XCTAssertTrue(heading.exists)
            XCTAssertEqual(heading.label, title)
            let titles = app.staticTexts.matching(NSPredicate(format: "label == %@", title))
            XCTAssertEqual(titles.count, 1, "The drag title is absent while the tabs are at rest")
            XCTAssertGreaterThan(heading.frame.width, 50)
            XCTAssertGreaterThanOrEqual(heading.frame.minX, button.frame.maxX - 1)
            XCTAssertEqual(heading.frame.midY, button.frame.midY, accuracy: 4)
            XCTAssertLessThan(heading.frame.maxX, app.frame.width)
            if title == "Appearance" {
                XCTAssertTrue(app.otherElements["list-density"].waitForExistence(timeout: 5))
            }
            openProfile(app)
            let photo = app.buttons["profile-photo"]
            XCTAssertTrue(photo.wait(for: \.isHittable, toEqual: true, timeout: 3))
            XCTAssertGreaterThanOrEqual(photo.frame.width, touchTarget)
            XCTAssertGreaterThanOrEqual(photo.frame.height, touchTarget)
            XCTAssertTrue(tabs.buttons[title].isSelected)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
        }
        app.terminate()
    }

    /// Pinning a Profile row onto the bottom tab bar adds a quick icon slot and unpinning removes it.
    @MainActor func testPinShortcutToTabBar() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        appearance = "dark"
        let app = launch(data: "\(base)/pin-tab", demo: true)
        openProfile(app)
        let highlightsTile = app.buttons["profile-highlights"]
        XCTAssertTrue(highlightsTile.waitForExistence(timeout: 5), "Highlights is available in Profile")
        highlightsTile.press(forDuration: 1.0)
        let pin = app.buttons["Pin to Tab Bar"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5), "long-pressing a hub tile offers Pin to Tab Bar")
        pin.tap()
        let pinnedTab = app.otherElements["tab-bar"].buttons["Highlights"]
        XCTAssertTrue(pinnedTab.waitForExistence(timeout: 5), "pinned Highlights icon appears in the tab bar")
        XCTAssertEqual(slots(app.otherElements["tab-bar"]), 6, "four tabs, a pinned one and Ask")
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

        XCTAssertTrue(library.isSelected)
        openProfile(app)
        app.buttons["profile-activity"].press(forDuration: 1)
        pin.tap()
        let activity = app.otherElements["tab-bar"].buttons["Reading activity"]
        XCTAssertTrue(activity.waitForExistence(timeout: 5))
        activity.tap()
        XCTAssertTrue(app.buttons["activity-day-6"].waitForExistence(timeout: 5))
        activity.press(forDuration: 1)
        unpin.tap()
        XCTAssertTrue(activity.waitForNonExistence(timeout: 5))

        // Exercise the narrowest layout and keep the user's display choices
        // across a cold launch. Restore defaults for the next journey.
        XCTAssertTrue(app.buttons["hub-edit-tabs"].waitForExistence(timeout: 5))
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
        XCTAssertEqual(slots(tabs), 7)
        for title in ["Inbox", "Library", "Writing", "Appearance", "Highlights", "Archive"] {
            let tab = tabs.buttons[title]
            XCTAssertTrue(tab.isHittable)
            XCTAssertGreaterThanOrEqual(tab.frame.width, touchTarget)
            XCTAssertGreaterThanOrEqual(tab.frame.height, touchTarget)
        }
        openProfile(again)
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
        backgroundAndQuit(again)
    }

    /// The place in the reader's bar, the bars brought back first.
    @MainActor func place(_ app: XCUIApplication) -> String {
        showChrome(app)
        return app.buttons["place"].label
    }

    @MainActor func testReadwiseBackfillAndRefresh() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("Needs a snapshot folder") }
        for name in appearances {
            appearance = name
            let directory = URL(filePath: "\(base)/sources-\(name)", directoryHint: .isDirectory)
            let fixtures = directory.appending(path: "SourceFixtures", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: fixtures, withIntermediateDirectories: true)
            func write(_ file: String, _ contents: String) throws {
                try Data(contents.utf8).write(to: fixtures.appending(path: file), options: .atomic)
            }
            let article = """
                {"id":"tidal","source_url":"https://coast.example/tides?utm_source=reader","title":"Ebb and Flow",
                 "category":"article","author":"Mae West","tags":["Ocean"],"reading_progress":0.43,
                 "html_content":"<p>The tide rises with a gentle lift. Waves roll through the shallows and leave a thin ribbon of foam in the sand. From the pier every little boat seems to be moving as one.</p>"}
                """
            let older = """
                {"id":"old","source_url":"https://coast.example/prior","title":"An Older Crossing",
                 "location":"archive","reading_progress":1.0,"category":"article",
                 "html_content":"<p>At low tide the crossing disappears. The first boats of the day wait with their lines coiled neatly on the pier while passengers finish breakfast.</p>"}
                """
            let app = launch(data: directory.path, demo: false)
            openProfile(app)
            app.buttons["profile-sources"].tap()
            XCTAssertTrue(app.buttons["source-add-readwise"].waitForExistence(timeout: 5))
            shoot("\(name)-sources")
            app.buttons["source-add-readwise"].tap()
            let token = app.secureTextFields["source-token"]
            XCTAssertTrue(token.waitForExistence(timeout: 4))
            let submit = app.buttons["source-connect"]
            XCTAssertFalse(submit.isEnabled)
            shoot("\(name)-readwise-setup")
            token.tap()
            token.typeText("fixture\n")
            submit.tap()
            XCTAssertTrue(app.staticTexts["source-error"].waitForExistence(timeout: 5))
            XCTAssertTrue(try SourceCatalog.load(at: directory).connections.isEmpty, "No connection is stored on a failed first request")
            try write("reader.json", #"{"results":[\#(article)],"nextPageCursor":"page2"}"#)
            try write("page2.json", #"{"results":[\#(older),\#(article)]}"#)
            try write("marks.json", """
                {"results":[{"user_book_id":474,"category":"books","source":"kindle","title":"The Edge of the Sea",
                  "author":"Rachel Carson","highlights":[{"id":74,"text":"The shore is always changing.","note":"Return at low tide."}]},
                 {"user_book_id":475,"source":"reader","document_id":"tidal","title":"Ebb and Flow","author":"Mae West",
                  "highlights":[{"id":75,"text":"The tide rises with a gentle lift.","note":"A precise description."}]}]}
                """)
            submit.tap()
            let ready = app.buttons["sources-refresh"]
            XCTAssertTrue(ready.waitForExistence(timeout: 8))
            let connected = app.buttons["source-open-readwise"]
            XCTAssertTrue(connected.exists)
            let catalog = try SourceCatalog.load(at: directory)
            XCTAssertNil(catalog.connections.first?.problem)
            XCTAssertEqual(catalog.items(for: "readwise").count, 2)
            XCTAssertEqual(catalog.notebooks.count, 2)
            let items = try Library.open(data: directory.path).items()
            XCTAssertEqual(items.count, 2)
            XCTAssertEqual(try XCTUnwrap(items.first { $0.title == "Ebb and Flow" }).progress, 0.43, accuracy: 0.001)
            XCTAssertGreaterThan(try XCTUnwrap(items.first { $0.title == "An Older Crossing" }).archived, 0)
            shoot("\(name)-sources-connected")
            connected.tap()
            XCTAssertTrue(row(app, "An Older Crossing").waitForExistence(timeout: 4))
            XCTAssertTrue(row(app, "Ebb and Flow").exists)
            shoot("\(name)-readwise-saved")
            app.buttons["source-settings"].tap()
            let explanation = app.staticTexts["disconnect-explanation"]
            XCTAssertTrue(explanation.waitForExistence(timeout: 4))
            XCTAssertTrue(app.buttons["source-disconnect"].isHittable)
            XCTAssertLessThanOrEqual(explanation.frame.maxY, app.frame.maxY - 30)
            shoot("\(name)-readwise-settings")
            app.buttons["Done"].tap()
            XCTAssertTrue(explanation.waitForNonExistence(timeout: 4))
            let tags = app.buttons["source-tags"]
            tags.tap()
            let ocean = app.buttons["Ocean"].firstMatch
            XCTAssertTrue(ocean.waitForExistence(timeout: 4))
            ocean.tap()
            XCTAssertTrue(row(app, "An Older Crossing").waitForNonExistence(timeout: 4))
            XCTAssertTrue(row(app, "Ebb and Flow").isHittable)
            tags.tap()
            app.buttons["All"].firstMatch.tap()
            XCTAssertTrue(row(app, "An Older Crossing").waitForExistence(timeout: 4))
            app.navigationBars.buttons["Search"].tap()
            let search = app.textFields["list-search"]
            XCTAssertTrue(search.waitForExistence(timeout: 4))
            search.typeText("Crossing")
            XCTAssertTrue(row(app, "Ebb and Flow").waitForNonExistence(timeout: 4))
            XCTAssertTrue(row(app, "An Older Crossing").isHittable)
            shoot("\(name)-readwise-archive-search")
            app.buttons["close-search"].tap()
            XCTAssertTrue(row(app, "Ebb and Flow").waitForExistence(timeout: 4))
            app.buttons["imported-highlights"].firstMatch.tap()
            let journal = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Edge of the Sea'")).firstMatch
            XCTAssertTrue(journal.waitForExistence(timeout: 5))
            journal.tap()
            XCTAssertTrue(app.staticTexts["The shore is always changing."].waitForExistence(timeout: 4))
            XCTAssertTrue(app.staticTexts["Return at low tide."].exists)
            shoot("\(name)-kindle-notebook")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            app.buttons.matching(NSPredicate(format: "label CONTAINS 'Ebb and Flow'")).firstMatch.tap()
            let jump = app.buttons["imported-passage"]
            XCTAssertTrue(jump.waitForExistence(timeout: 5))
            jump.tap()
            XCTAssertTrue(app.textViews["reader"].waitForExistence(timeout: 6))
            app.buttons["place"].tap()
            XCTAssertTrue(jump.waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["A precise description."].exists)
            shoot("\(name)-imported-note")
            jump.tap()
            XCTAssertTrue(jump.waitForNonExistence(timeout: 5))
            backgroundAndQuit(app)
            let fresh = """
                {"id":"fresh","source_url":"https://coast.example/seasons","title":"The Winter Beach",
                 "category":"email","html_content":"<p>The beaches are empty most days in December. On sunny days the oyster boats leave the harbor just before dawn, following the channel out to sea.</p>"}
                """
            try write("updates.json", #"{"results":[\#(fresh)]}"#)
            app.launch()
            XCTAssertTrue(row(app, "The Winter Beach").waitForExistence(timeout: 8), "Foreground update reads the incremental page")
            XCTAssertFalse(row(app, "An Older Crossing").exists)
            app.buttons["Newsletters"].firstMatch.tap()
            XCTAssertTrue(row(app, "The Winter Beach").waitForExistence(timeout: 5))
            XCTAssertFalse(row(app, "Ebb and Flow").exists)
            openProfile(app)
            app.buttons["profile-sources"].tap()
            try FileManager.default.removeItem(at: fixtures.appending(path: "updates.json"))
            ready.tap()
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Check your connection'")).firstMatch.waitForExistence(timeout: 5))
            let offline = try SourceCatalog.load(at: directory)
            XCTAssertEqual(offline.notebooks.values.flatMap(\.marks).count, 2)
            XCTAssertNotNil(offline.connections.first?.problem)
            connected.tap()
            row(app, "The Winter Beach").tap()
            XCTAssertTrue(app.textViews["reader"].waitForExistence(timeout: 6), "A saved page still opens offline")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            try write("updates.json", #"{"results":[\#(fresh),\#(older)]}"#)
            app.buttons["source-refresh"].tap()
            for _ in 0..<40 {
                if try SourceCatalog.load(at: directory).connections.first?.problem == nil { break }
                usleep(100_000)
            }
            let final = try SourceCatalog.load(at: directory)
            XCTAssertNil(final.connections.first?.problem)
            XCTAssertEqual(final.items(for: "readwise").count, 3)
            XCTAssertEqual(final.notebooks.values.flatMap(\.marks).count, 2)
            backgroundAndQuit(app)
            XCTAssertEqual(try Library.open(data: directory.path).items().count, 3)
        }
    }

    @MainActor func testReadwiseResumesAnInterruptedImport() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("Needs a snapshot folder") }
        let folder = URL(filePath: "\(base)/resume", directoryHint: .isDirectory)
        let fixtures = folder.appending(path: "SourceFixtures", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: fixtures, withIntermediateDirectories: true)
        func write(_ file: String, _ contents: String) throws {
            try Data(contents.utf8).write(to: fixtures.appending(path: file), options: .atomic)
        }
        let text = "<p>" + String(repeating: "The light on the rocks turns gold as the sun sets. ", count: 6) + "</p>"
        try write("marks.json", #"{"results":[]}"#)
        try write("reader.json", """
            {"results":[{"id":"first","title":"First Page","source_url":"https://coast.example/1",
            "html_content":"\(text)"}],"nextPageCursor":"page2"}
            """)
        let app = launch(data: folder.path, demo: false)
        openProfile(app)
        app.buttons["profile-sources"].tap()
        app.buttons["source-add-readwise"].tap()
        let token = app.secureTextFields["source-token"]
        token.tap()
        token.typeText("fixture\n")
        app.buttons["source-connect"].tap()
        let ready = app.buttons["sources-refresh"]
        XCTAssertTrue(ready.waitForExistence(timeout: 8))
        let first = try SourceCatalog.load(at: folder)
        XCTAssertNotNil(first.connections.first?.problem)
        XCTAssertNil(first.connections.first?.since)
        XCTAssertEqual(first.items(for: "readwise").count, 1)
        backgroundAndQuit(app)

        // Only the next page is available. One document on it cannot be downloaded yet.
        try FileManager.default.removeItem(at: fixtures.appending(path: "reader.json"))
        try write("page2.json", """
            {"results":[{"id":"second","title":"Second Page","source_url":"https://coast.example/2","html_content":"\(text)"},
                        {"id":"third","title":"Last Article","source_url":"https://coast.example/3"}]}
            """)
        app.launch()
        XCTAssertTrue(row(app, "Second Page").waitForExistence(timeout: 7))
        let second = try SourceCatalog.load(at: folder)
        XCTAssertNotNil(second.connections.first?.since)
        XCTAssertNotNil(second.connections.first?.problem)
        XCTAssertEqual(second.items(for: "readwise").count, 2)
        openProfile(app)
        app.buttons["profile-sources"].tap()
        try FileManager.default.removeItem(at: fixtures.appending(path: "page2.json"))
        try write("updates.json", #"{"results":[]}"#)
        try write("repair.json", """
            {"results":[{"id":"third","title":"Last Article","source_url":"https://coast.example/3","html_content":"\(text)"}]}
            """)
        ready.tap()
        let three = app.buttons.matching(NSPredicate(format: "label CONTAINS '3 items'")).firstMatch
        XCTAssertTrue(three.waitForExistence(timeout: 5))
        let repaired = try SourceCatalog.load(at: folder)
        XCTAssertNil(repaired.connections.first?.problem)
        XCTAssertEqual(repaired.items(for: "readwise").count, 3)
        backgroundAndQuit(app)
    }

    @MainActor func testFollowAndFileInLibrary() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("Needs a snapshot folder") }
        for name in appearances {
            appearance = name
            let directory = URL(filePath: "\(base)/follow-\(name)", directoryHint: .isDirectory)
            let fixtures = directory.appending(path: "SourceFixtures", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: fixtures, withIntermediateDirectories: true)
            let rss = """
                <rss version="2.0"><channel><title>Curated</title>
                <item><title>Following the Tide</title><link>https://coast.example/reading</link></item>
                </channel></rss>
                """
            let page = """
                <html><head><title>Following the Tide</title></head><body><article><p>At first light, the water along the beach is perfectly still. The boats in the harbor are just starting out for the day. We follow the edge of the shore and count the little sandpipers.</p></article></body></html>
                """
            try Data(rss.utf8).write(to: fixtures.appending(path: "posts.xml"))
            try Data(page.utf8).write(to: fixtures.appending(path: "article.html"))
            let app = launch(data: directory.path, demo: false)
            openProfile(app)
            app.buttons["profile-sources"].tap()
            app.buttons["source-add-lessWrong"].tap()
            let destination = app.buttons["source-destination"]
            XCTAssertTrue(destination.waitForExistence(timeout: 5))
            destination.tap()
            let fileInLibrary = app.buttons.matching(NSPredicate(format: "label == 'Library' AND identifier != 'tab-library'")).firstMatch
            XCTAssertTrue(fileInLibrary.waitForExistence(timeout: 3))
            fileInLibrary.tap()
            shoot("\(name)-follow-source")
            app.buttons["source-connect"].tap()
            let source = app.buttons["source-open-lessWrong"]
            XCTAssertTrue(source.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["sources-refresh"].waitForExistence(timeout: 6))
            XCTAssertEqual(try SourceCatalog.load(at: directory).connections.first?.destination, .library)
            source.tap()
            let saved = row(app, "Following the Tide")
            XCTAssertTrue(saved.waitForExistence(timeout: 5))
            app.buttons["source-settings"].tap()
            XCTAssertTrue(app.buttons["source-disconnect"].waitForExistence(timeout: 5))
            shoot("\(name)-source-settings")
            app.buttons["Done"].tap()
            tapTab(app, "Library")
            XCTAssertTrue(saved.waitForExistence(timeout: 5))
            shoot("\(name)-source-library")
            backgroundAndQuit(app)
            app.launch()
            XCTAssertTrue(app.otherElements["tab-bar"].waitForExistence(timeout: 5))
            XCTAssertFalse(saved.exists)
            openProfile(app)
            app.buttons["profile-sources"].tap()
            source.tap()
            app.buttons["source-settings"].tap()
            app.buttons["source-disconnect"].tap()
            app.buttons["Stop importing"].tap()
            XCTAssertTrue(app.buttons["source-add-lessWrong"].waitForExistence(timeout: 5))
            XCTAssertFalse(source.exists)
            tapTab(app, "Library")
            XCTAssertTrue(saved.waitForExistence(timeout: 4), "Unfollowing keeps the saved post and its destination")
            backgroundAndQuit(app)
            XCTAssertTrue(try SourceCatalog.load(at: directory).connections.isEmpty)
            XCTAssertEqual(try Library.open(data: directory.path).items().count, 1)
        }
    }

    @MainActor func testImportReaderBooksAndFiles() throws {
        guard let base = environment["INKLING_SNAP_DATA"], let files = environment["INKLING_FIXTURES"] else {
            throw XCTSkip("Needs the book fixtures")
        }
        let folder = URL(filePath: "\(base)/book-import", directoryHint: .isDirectory)
        let fixtures = folder.appending(path: "SourceFixtures", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: fixtures, withIntermediateDirectories: true)
        for file in ["walden.epub", "rfc2616.pdf"] {
            try FileManager.default.copyItem(at: URL(filePath: files).appending(path: file), to: fixtures.appending(path: file))
        }
        let books = """
            {"results":[{"id":"a","title":"Walden","category":"epub","reading_progress":0.35},
                        {"id":"b","title":"HTTP","category":"pdf","location":"archive","reading_progress":1}]}
            """
        let links = """
            {"results":[{"id":"a","category":"epub","raw_source_url":"https://coast.example/book.epub?temporary=fixture"},
                        {"id":"b","category":"pdf","raw_source_url":"https://coast.example/standard.pdf?temporary=fixture"}]}
            """
        try Data(books.utf8).write(to: fixtures.appending(path: "reader.json"))
        try Data(links.utf8).write(to: fixtures.appending(path: "repair.json"))
        try Data(#"{"results":[]}"#.utf8).write(to: fixtures.appending(path: "marks.json"))
        let app = launch(data: folder.path, demo: false)
        openProfile(app)
        app.buttons["profile-sources"].tap()
        app.buttons["source-add-readwise"].tap()
        let token = app.secureTextFields["source-token"]
        token.tap()
        token.typeText("fixture\n")
        app.buttons["source-connect"].tap()
        XCTAssertTrue(app.buttons["sources-refresh"].waitForExistence(timeout: 20))
        let items = try Library.open(data: folder.path).items()
        let book = try XCTUnwrap(items.first { $0.kind == .epub })
        let pdf = try XCTUnwrap(items.first { $0.kind == .pdf })
        XCTAssertEqual(book.progress, 0.35, accuracy: 0.001)
        XCTAssertGreaterThan(pdf.archived, 0)
        XCTAssertFalse(try String(contentsOf: folder.appending(path: "sources.json"), encoding: .utf8).contains("temporary="))
        tapTab(app, "Library")
        app.buttons["library-filter-archived"].tap()
        XCTAssertTrue(row(app, pdf.title).waitForExistence(timeout: 5))
        app.buttons["library-filter-reading"].tap()
        row(app, book.title).tap()
        XCTAssertTrue(app.textViews["reader"].waitForExistence(timeout: 10))
        app.buttons["place"].tap()
        let completion = app.buttons["toggle-finished-from-reader"]
        let archive = app.buttons["archive-from-reader"]
        XCTAssertTrue(completion.waitForExistence(timeout: 4))
        shoot("light-book-controls")
        completion.tap()
        XCTAssertTrue(completion.wait(for: \.label, toEqual: "Mark as Unread", timeout: 4))
        archive.tap()
        XCTAssertTrue(archive.wait(for: \.label, toEqual: "Bring back to Library", timeout: 4))
        backgroundAndQuit(app)
        let closed = try XCTUnwrap(Library.open(data: folder.path).items().first { $0.kind == .epub })
        XCTAssertEqual(closed.progress, 1, accuracy: 0.001)
        XCTAssertGreaterThan(closed.archived, 0)
    }

    @MainActor func testOtherSourcesShareAnArticle() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("Needs a snapshot folder") }
        let folder = URL(filePath: "\(base)/connections", directoryHint: .isDirectory)
        let fixtures = folder.appending(path: "SourceFixtures", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: fixtures, withIntermediateDirectories: true)
        func write(_ file: String, _ contents: String) throws {
            try Data(contents.utf8).write(to: fixtures.appending(path: file))
        }
        let text = String(repeating: "The river winds its way to the sea through a meadow. ", count: 6)
        try write("article.html", "<html><head><title>River Walk</title></head><body><article><p>\(text)</p></article></body></html>")
        try write("database.json", #"{"object":"database","data_sources":[{"id":"11111111-1111-1111-1111-111111111111","name":"Reading"}]}"#)
        try write("notion.json", """
            {"object":"list","results":[{"object":"page","id":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
             "properties":{"Name":{"type":"title","title":[{"plain_text":"Walk"}]},
                           "URL":{"type":"url","url":"https://coast.example/river?utm_medium=notion"}}}],
             "has_more":false,"next_cursor":null}
            """)
        try write("collections.json", #"{"result":true,"items":[]}"#)
        try write("bookmarks.json", """
            {"result":true,"count":1,"items":[{"_id":21,"link":"https://coast.example/river#section","type":"article",
             "title":"Walk","tags":["Water"],"highlights":[{"_id":"44","text":"The river winds its way to the sea"}]}]}
            """)
        let app = launch(data: folder.path, demo: false)
        openProfile(app)
        app.buttons["profile-sources"].tap()
        for kind in ["notion", "raindrop"] {
            app.buttons["source-add-\(kind)"].tap()
            if kind == "notion" {
                let address = app.textFields["source-address"]
                address.tap()
                address.typeText("842a0286cef046a8abbaeac4c8ca644e\n")
            }
            let field = app.secureTextFields["source-token"]
            field.tap()
            field.typeText("fixture\n")
            app.buttons["source-connect"].tap()
            XCTAssertTrue(app.buttons["source-open-\(kind)"].waitForExistence(timeout: 6))
            XCTAssertTrue(app.buttons["sources-refresh"].waitForExistence(timeout: 5))
            if kind == "notion" { try FileManager.default.removeItem(at: fixtures.appending(path: "article.html")) }
        }
        let sources = try SourceCatalog.load(at: folder)
        XCTAssertTrue(sources.connections.allSatisfy { $0.problem == nil })
        let stored = try XCTUnwrap(Library.open(data: folder.path).items().first)
        XCTAssertEqual(sources.items(for: "notion"), [stored.id])
        XCTAssertEqual(sources.items(for: "raindrop"), [stored.id])
        XCTAssertEqual(sources.notebooks.values.first?.marks.count, 1)
        XCTAssertTrue(sources.tags(for: "raindrop", item: stored.id).contains("Water"))
        app.buttons["source-open-raindrop"].tap()
        XCTAssertTrue(row(app, "River Walk").waitForExistence(timeout: 4))
        backgroundAndQuit(app)
        XCTAssertEqual(try Library.open(data: folder.path).items().count, 1)
    }

    @MainActor func testLibraryFiltersAndArchive() throws {
        guard let base = environment["INKLING_SNAP_DATA"] else { throw XCTSkip("Needs a snapshot folder") }
        for name in appearances {
            appearance = name
            let dir = "\(base)/library-status-\(name)"
            let app = launch(data: dir, demo: true)
            tapTab(app, "Library")
            let walden = row(app, "Walden")
            XCTAssertTrue(walden.waitForExistence(timeout: 6))
            for choice in ["all", "reading", "finished", "archived"] {
                let target = app.buttons["library-filter-\(choice)"]
                XCTAssertGreaterThanOrEqual(target.frame.height, touchTarget)
                XCTAssertGreaterThanOrEqual(target.frame.width, touchTarget)
            }
            shoot("\(name)-library-filters")
            app.buttons["library-filter-reading"].tap()
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'item-Pride'")).firstMatch.waitForExistence(timeout: 4))
            app.buttons["library-filter-all"].tap()
            func action(_ label: String) {
                XCTAssertTrue(walden.wait(for: \.isHittable, toEqual: true, timeout: 5))
                walden.press(forDuration: 1)
                let option = app.buttons[label].firstMatch
                XCTAssertTrue(option.waitForExistence(timeout: 4))
                option.tap()
            }
            action("Mark as Finished")
            app.buttons["library-filter-finished"].tap()
            XCTAssertTrue(walden.waitForExistence(timeout: 4), "A finish does not archive the book")
            shoot("\(name)-library-finished")
            action("Archive")
            XCTAssertTrue(walden.waitForNonExistence(timeout: 4))
            app.buttons["library-filter-archived"].tap()
            XCTAssertTrue(walden.waitForExistence(timeout: 4))
            backgroundAndQuit(app)
            let saved = try XCTUnwrap(Library.open(data: dir).items().first { $0.title == "Walden" })
            XCTAssertGreaterThan(saved.archived, 0)
            XCTAssertEqual(saved.progress, 1, accuracy: 0.001)
            _ = launch(data: dir, demo: false)
            tapTab(app, "Library")
            XCTAssertFalse(walden.exists)
            app.buttons["library-filter-archived"].tap()
            XCTAssertTrue(walden.waitForExistence(timeout: 4))
            shoot("\(name)-library-archived")
            action("Bring Back")
            app.buttons["library-filter-finished"].tap()
            action("Mark as Unread")
            XCTAssertTrue(walden.waitForNonExistence(timeout: 4))
            app.buttons["library-filter-all"].tap()
            XCTAssertTrue(walden.waitForExistence(timeout: 4))
            backgroundAndQuit(app)
            let restored = try XCTUnwrap(Library.open(data: dir).items().first { $0.title == "Walden" })
            XCTAssertEqual(restored.archived, 0)
            XCTAssertEqual(restored.progress, 0, accuracy: 0.001)
        }
    }

    /// A slow machine can take ten seconds to open Safari and tell the test about it.
    @MainActor private func inBackground(_ app: XCUIApplication) -> Bool {
        app.wait(for: .runningBackground, timeout: 30) || app.state == .runningBackgroundSuspended
    }

    @MainActor private func backgroundAndQuit(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(inBackground(app))
        app.terminate()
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
        // A slow machine draws the last line typed a moment after typing returns.
        sleep(2)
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

    @MainActor func launch(data: String, demo: Bool, sharing: Bool = false, largeType: Bool = false, pace: Double? = nil, finishing: Bool = false, silentSpeech: Bool = false, bookPower: Bool? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        if largeType { app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"] }
        app.launchEnvironment = [
            "INKLING_DATA_DIR": data,
            "INKLING_FAKE_AI": "1",
            "INKLING_FAKE_DELAY_MS": environment["INKLING_FAKE_DELAY_MS"] ?? "5",
            "INKLING_APPEARANCE": appearance,
        ]
        if silentSpeech || environment["INKLING_SILENT_SPEECH"] == "1" { app.launchEnvironment["INKLING_SILENT_SPEECH"] = "1" }
        if let bookPower { app.launchEnvironment["INKLING_TEST_BOOK_POWER"] = bookPower ? "1" : "0" }
        if sharing { app.launchEnvironment["INKLING_TEST_SHARE"] = "1" }
        if finishing { app.launchEnvironment["INKLING_FINISH_ARTICLES"] = "1" }
        if let pace { app.launchEnvironment["INKLING_PAGE_PACE"] = "\(pace)" }
        if demo {
            app.launchEnvironment["INKLING_DEMO"] = environment["INKLING_DEMO"]
            app.launchEnvironment["INKLING_FIXTURES"] = environment["INKLING_FIXTURES"]
        }
        app.launch()
        return app
    }

    @MainActor private func openProfile(_ app: XCUIApplication) {
        let button = app.navigationBars.buttons["open-profile"]
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertGreaterThanOrEqual(button.frame.width, touchTarget)
        XCTAssertGreaterThanOrEqual(button.frame.height, touchTarget)
        button.tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
    }

    @MainActor func tapTab(_ app: XCUIApplication, _ title: String) {
        let target = app.otherElements["tab-bar"].buttons[title]
        if !target.waitForExistence(timeout: 2) {
            app.collectionViews.firstMatch.swipeDown()
            _ = target.waitForExistence(timeout: 3)
        }
        target.tap()
    }

    /// Start each Inbox capture at the same scroll position.
    @MainActor private func toTop(_ app: XCUIApplication) {
        for _ in 0..<2 { app.collectionViews.firstMatch.swipeDown(velocity: .fast) }
        sleep(1)
    }

    /// The buttons of the tab bar. XCUITest calls every view in a view with the tab bar trait a
    /// button, so its line and captions count too, though VoiceOver never lands on them.
    @MainActor private func slots(_ bar: XCUIElement) -> Int {
        bar.buttons.matching(NSPredicate(format: "identifier != ''")).count
    }

    @MainActor func row(_ app: XCUIApplication, _ title: String) -> XCUIElement {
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

    /// How many passages the progress sheet has.
    @MainActor private func highlights(_ app: XCUIApplication) -> Int {
        sleep(1)
        showChrome(app)
        app.buttons["place"].tap()
        _ = app.buttons["passage"].waitForExistence(timeout: 3)
        let count = app.buttons.matching(identifier: "passage").count
        if count == 0 { add(XCTAttachment(string: app.debugDescription)) }
        app.buttons["close-reading-details"].tap()
        sleep(1)
        showChrome(app)
        return count
    }

    @MainActor func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "iphone-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
