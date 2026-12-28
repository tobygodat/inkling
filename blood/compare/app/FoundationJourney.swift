import Vision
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

    /// Folders and notes on the Writing list: made, named, nested, moved, searched, deleted and put back.
    @MainActor func testWritingFolders() {
        let app = demo()
        defer { app.terminate() }
        app.buttons["tab-writing"].tap()
        sleep(1)
        capture("folders-top")
        func menu(_ name: String) {
            app.buttons["folder-menu"].tap()
            let item = app.buttons[name]
            XCTAssertTrue(item.waitForExistence(timeout: 4), name)
            item.tap()
        }
        func answer(_ name: String, _ action: String) {
            let field = app.alerts.textFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 4))
            field.typeText(name)
            app.alerts.buttons[action].tap()
        }
        menu("New Folder…")
        answer("Essays", "Create")
        let essays = app.buttons["doc-Essays"]
        XCTAssertTrue(essays.waitForExistence(timeout: 5))
        essays.tap()
        XCTAssertTrue(app.buttons["folder-back"].waitForExistence(timeout: 4))
        capture("folders-empty")
        menu("New Folder…")
        answer("Travel", "Create")
        XCTAssertTrue(app.buttons["doc-Travel"].waitForExistence(timeout: 5))
        app.buttons["new-document"].tap()
        let editor = app.textViews["editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        sleep(1)
        editor.tap()
        editor.typeText("Winter light\nThe harbour freezes in January.")
        sleep(1)
        capture("folders-note")
        app.buttons["BackButton"].tap()
        let note = app.buttons["doc-Winter light"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        sleep(1)
        capture("folders-inside")
        note.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Move to"].waitForExistence(timeout: 4))
        capture("folders-held")
        app.buttons["Move to"].tap()
        app.buttons["Essays / Travel"].tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 5))
        app.buttons["doc-Travel"].tap()
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        capture("folders-nested")
        app.buttons["folder-back"].tap()
        app.buttons["folder-back"].tap()
        XCTAssertTrue(essays.waitForExistence(timeout: 5))
        app.buttons["list-search"].tap()
        app.typeText("harbour")
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        capture("folders-search")
        app.buttons["close-search"].firstMatch.tap()
        XCTAssertTrue(essays.waitForExistence(timeout: 5))
        essays.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Agents"].waitForExistence(timeout: 4))
        app.buttons["Agents"].tap()
        sleep(1)
        capture("folders-agents")
        app.buttons["Ask me first"].tap()
        sleep(1)
        essays.press(forDuration: 1)
        app.buttons["Delete"].tap()
        XCTAssertTrue(essays.waitForNonExistence(timeout: 5))
        menu("Recently Deleted")
        XCTAssertTrue(essays.waitForExistence(timeout: 5))
        capture("folders-deleted")
        essays.tap()
        app.alerts.buttons["Put Back"].tap()
        app.buttons["folder-back"].tap()
        XCTAssertTrue(essays.waitForExistence(timeout: 5))
        essays.tap()
        app.buttons["doc-Travel"].tap()
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.tap()
        sleep(1)
        XCTAssertTrue((editor.value as? String ?? "").contains("harbour freezes"))
        app.buttons["BackButton"].tap()
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.press(forDuration: 1)
        app.buttons["Rename…"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        field.buttons.firstMatch.tap()
        answer("Zinnias", "Rename")
        let renamed = app.buttons["doc-Zinnias"]
        XCTAssertTrue(renamed.waitForExistence(timeout: 5))
        app.buttons["new-document"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        sleep(1)
        editor.tap()
        editor.typeText("Apples\nIn the cellar.")
        sleep(1)
        app.buttons["BackButton"].tap()
        let apples = app.buttons["doc-Apples"]
        XCTAssertTrue(apples.waitForExistence(timeout: 5))
        renamed.tap()
        sleep(1)
        editor.tap()
        editor.typeText(" More.")
        sleep(1)
        app.buttons["BackButton"].tap()
        XCTAssertTrue(apples.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertLessThan(renamed.frame.minY, apples.frame.minY)
        func sort(_ name: String) {
            app.buttons["folder-menu"].tap()
            app.buttons["Sort By"].tap()
            app.buttons[name].tap()
            sleep(1)
        }
        sort("Name")
        XCTAssertLessThan(apples.frame.minY, renamed.frame.minY)
        capture("folders-sorted")
        sort("Last Edited")
        XCTAssertLessThan(renamed.frame.minY, apples.frame.minY)
    }

    /// Notes that hold notes: a first page, one in it, moving a note in, the line of pages, and deleting them together.
    @MainActor func testPagesInNotes() throws {
        let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
        let writing = data.appending(path: "Writing")
        try FileManager.default.createDirectory(at: writing, withIntermediateDirectories: true)
        try "# The harbour in winter\n\nIt freezes in January, and the ferries stop.".write(to: writing.appending(path: "The harbour in winter.md"), atomically: true, encoding: .utf8)
        try "Four by the tide table.".write(to: writing.appending(path: "Tides.md"), atomically: true, encoding: .utf8)
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": ProcessInfo.processInfo.environment["INKLING_APPEARANCE"] ?? "light", "INKLING_DEMO": "bundled", "INKLING_DATA_DIR": data.path]
        app.launch()
        defer { app.terminate() }
        app.buttons["tab-writing"].tap()
        let harbour = app.buttons["doc-The harbour in winter"], tides = app.buttons["doc-Tides"], editor = app.textViews["editor"]
        XCTAssertTrue(harbour.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["doc-New Folder"].exists, "the first folder is offered")
        sleep(1)
        capture("pages-first")

        harbour.press(forDuration: 1)
        XCTAssertTrue(app.buttons["New Page Inside"].waitForExistence(timeout: 4))
        capture("pages-held")
        app.buttons["New Page Inside"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        sleep(1)
        editor.tap()
        editor.typeText("Ice reports\nThree centimetres by the pier.")
        sleep(1)
        app.buttons["BackButton"].tap()
        let ice = app.buttons["doc-Ice reports"]
        XCTAssertTrue(ice.waitForExistence(timeout: 5), "back is the list of the pages")
        XCTAssertTrue(harbour.exists, "with the note's own words first")
        XCTAssertLessThan(harbour.frame.minY, ice.frame.minY)
        sleep(1)
        capture("pages-inside")

        // The open note shows its pages over its words, and goes to one of them.
        harbour.tap()
        let strip = app.buttons["note-pages"]
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        sleep(1)
        capture("pages-open")
        strip.tap()
        let entry = app.buttons["Ice reports"]
        XCTAssertTrue(entry.waitForExistence(timeout: 4))
        capture("pages-listed")
        entry.tap()
        sleep(1)
        XCTAssertTrue((editor.value as? String ?? "").contains("Three centimetres"))
        app.buttons["new-page-inside"].tap()
        sleep(1)
        editor.tap()
        editor.typeText("Thursday\nThinner.")
        sleep(1)
        app.buttons["BackButton"].tap()
        XCTAssertTrue(app.buttons["doc-Thursday"].waitForExistence(timeout: 5))
        app.buttons["folder-back"].tap()
        XCTAssertTrue(ice.waitForExistence(timeout: 5))
        app.buttons["folder-back"].tap()
        XCTAssertTrue(tides.waitForExistence(timeout: 5))

        tides.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Move to"].waitForExistence(timeout: 4))
        app.buttons["Move to"].tap()
        sleep(1)
        capture("pages-move")
        app.buttons["The harbour in winter"].firstMatch.tap()
        XCTAssertTrue(tides.waitForNonExistence(timeout: 5))
        sleep(1)
        capture("pages-top")
        XCTAssertTrue(harbour.label.contains("2 pages"), harbour.label)
        XCTAssertEqual(app.buttons["pages-The harbour in winter"].label, "2 pages inside The harbour in winter")
        app.buttons["pages-The harbour in winter"].tap()
        XCTAssertTrue(tides.waitForExistence(timeout: 5))
        app.buttons["folder-back"].tap()
        XCTAssertTrue(tides.waitForNonExistence(timeout: 5))

        harbour.press(forDuration: 1)
        let delete = app.buttons["Delete with 3 pages"]
        XCTAssertTrue(delete.waitForExistence(timeout: 4))
        delete.tap()
        XCTAssertTrue(harbour.waitForNonExistence(timeout: 5))
        app.buttons["folder-menu"].tap()
        app.buttons["Recently Deleted"].tap()
        XCTAssertTrue(harbour.waitForExistence(timeout: 5))
        harbour.tap()
        app.alerts.buttons["Put Back"].tap()
        app.buttons["folder-back"].tap()
        app.buttons["pages-The harbour in winter"].tap()
        XCTAssertTrue(ice.waitForExistence(timeout: 5))
        XCTAssertTrue(tides.exists)
    }

    /// Notes that link to each other: opening one, the way back, names in place of the buttons, and a new note.
    @MainActor func testLinksInNotes() throws {
        let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
        let writing = data.appending(path: "Writing")
        try FileManager.default.createDirectory(at: writing.appending(path: "Essays"), withIntermediateDirectories: true)
        let harbour = writing.appending(path: "The harbour in winter.md")
        try "[[A walk at dusk]] has the light.\n\n[[Ice reports]] is still to write.\n\nIt freezes in January, and the ferries stop.\n".write(to: harbour, atomically: true, encoding: .utf8)
        try "A kingfisher dips below the bridge.".write(to: writing.appending(path: "Essays/A walk at dusk.md"), atomically: true, encoding: .utf8)
        try "Stone.".write(to: writing.appending(path: "Walls by the water.md"), atomically: true, encoding: .utf8)
        func text(_ path: String) -> String { (try? String(contentsOf: writing.appending(path: path), encoding: .utf8)) ?? "" }
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": ProcessInfo.processInfo.environment["INKLING_APPEARANCE"] ?? "light", "INKLING_DEMO": "bundled", "INKLING_DATA_DIR": data.path]
        app.launch()
        defer { app.terminate() }
        app.buttons["tab-writing"].tap()
        let editor = app.textViews["editor"], row = app.buttons["doc-The harbour in winter"], back = app.buttons["BackButton"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        sleep(1)
        capture("links-note")
        func words() -> String { editor.value as? String ?? "" }
        func tap(_ x: CGFloat, _ y: CGFloat) { editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)).tap() }
        let first = CGPoint(x: 90, y: 36)

        tap(first.x, first.y)
        sleep(1)
        XCTAssertTrue(words().contains("kingfisher"), words())
        XCTAssertFalse(app.keyboards.firstMatch.exists, "opening a link leaves the keyboard down")
        XCTAssertEqual(back.label, "The harbour in winter")
        capture("links-opened")
        back.tap()
        sleep(1)
        XCTAssertTrue(words().contains("ferries"), "back is the note the link is in")
        XCTAssertEqual(back.label, "Writing")
        tap(first.x, first.y)
        sleep(1)
        editor.swipeRight()
        sleep(1)
        XCTAssertTrue(words().contains("ferries"), "a swipe goes back there too")

        // The end of a line is no link, so the keyboard comes up.
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        editor.typeText("I think of [[wal")
        let name = app.buttons["link-note-1"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertTrue(name.label.hasPrefix("A walk at dusk"), name.label)
        sleep(1)
        capture("links-names")
        name.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["format-1"].isHittable, "the buttons are back")
        editor.typeText(" and ")
        app.buttons["format-6"].tap()
        XCTAssertTrue(app.buttons["link-note-0"].waitForExistence(timeout: 5), "the Link button offers notes")
        sleep(1)
        capture("links-button")
        editor.typeText("Low water")
        let fresh = app.buttons["New note “Low water”"]
        XCTAssertTrue(fresh.waitForExistence(timeout: 5))
        capture("links-new")
        fresh.tap()
        sleep(2)
        XCTAssertTrue(words().contains("I think of [[A walk at dusk]] and [[Low water]]"), words())
        XCTAssertTrue(FileManager.default.fileExists(atPath: writing.appending(path: "Low water.md").path))
        app.buttons["done-typing"].tap()
        sleep(1)

        back.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.buttons["doc-Essays"].tap()
        let walk = app.buttons["doc-A walk at dusk"]
        XCTAssertTrue(walk.waitForExistence(timeout: 5))
        walk.press(forDuration: 1)
        app.buttons["Rename…"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.buttons.firstMatch.tap()
        field.typeText("A walk at dawn")
        app.alerts.buttons["Rename"].tap()
        XCTAssertTrue(app.buttons["doc-A walk at dawn"].waitForExistence(timeout: 5))
        for _ in 0..<20 where text("The harbour in winter.md").contains("dusk") { usleep(250_000) }
        XCTAssertTrue(text("The harbour in winter.md").hasPrefix("[[A walk at dawn]] has the light."), text("The harbour in winter.md"))
        XCTAssertFalse(text("The harbour in winter.md").contains("dusk"))
    }

    /// What leads to a note, at the foot of its page: found by VoiceOver, opened without the keyboard, gone while he
    /// writes, and a name made a link and taken back.
    @MainActor func testNoteLeads() throws {
        let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
        let writing = data.appending(path: "Writing")
        try FileManager.default.createDirectory(at: writing.appending(path: "Days"), withIntermediateDirectories: true)
        func write(_ path: String, _ words: String) throws { try words.write(to: writing.appending(path: path), atomically: true, encoding: .utf8) }
        func text(_ path: String) -> String { (try? String(contentsOf: writing.appending(path: path), encoding: .utf8)) ?? "" }
        let letters = "You asked about a walk at DUSK, and I never answered."
        try write("A walk at dusk.md", "# A walk at dusk\n\nA kingfisher dips below the bridge, and the river takes the last of the light with it.")
        try write("The harbour in winter.md", "# The harbour in winter\n\n" + String(repeating: "It freezes in January, and the ferries stop.\n\n", count: 40)
            + "I wrote about the light here in [[A walk at dusk]], the year before the bridge was closed.\n\n" + String(repeating: "Nobody crosses now.\n\n", count: 20))
        try write("Letters.md", letters)
        for n in 1...7 { try write("Days/Day \(n).md", "High water at \(n), after [[A walk at dusk|the walk]].") }
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": ProcessInfo.processInfo.environment["INKLING_APPEARANCE"] ?? "light", "INKLING_DEMO": "bundled", "INKLING_DATA_DIR": data.path]
        continueAfterFailure = false
        app.launch()
        defer { app.terminate() }
        app.buttons["tab-writing"].tap()
        let editor = app.textViews["editor"], row = app.buttons["doc-A walk at dusk"], back = app.buttons["BackButton"], keys = app.keyboards.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        func words() -> String { editor.value as? String ?? "" }
        let mention = app.buttons["mention-Letters"], link = app.buttons["link-Letters"], linked = app.buttons["linked-Letters"]
        XCTAssertTrue(app.staticTexts["Linked from"].waitForExistence(timeout: 10), app.debugDescription)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'linked-'"))
        XCTAssertEqual(rows.count, 4, "four, and the rest behind a button")
        sleep(1)
        capture("leads-top")

        // Every row says its note and the words around the place, and is as big as a finger.
        for i in 0..<4 {
            XCTAssertTrue(rows.element(boundBy: i).label.contains("walk"), rows.element(boundBy: i).label)
            XCTAssertGreaterThanOrEqual(rows.element(boundBy: i).frame.height, 44)
        }
        let more = app.buttons["Show 4 more"]
        XCTAssertTrue(more.exists)
        XCTAssertGreaterThanOrEqual(more.frame.height, 44)
        func reach(_ button: XCUIElement) { for _ in 0..<8 where !button.isHittable || button.frame.maxY > app.frame.height - 110 { editor.swipeUp(velocity: .slow) } }
        reach(more)
        more.tap()
        XCTAssertTrue(app.buttons["linked-The harbour in winter"].waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 8)
        XCTAssertFalse(more.exists)
        XCTAssertFalse(keys.exists, "showing more leaves the keyboard down")
        reach(link)
        sleep(1)
        capture("leads-foot")
        XCTAssertTrue(app.staticTexts["Mentioned in"].exists)
        XCTAssertEqual(mention.label, "Letters. \(letters)")
        XCTAssertEqual(link.label, "Link the name in Letters")
        XCTAssertGreaterThanOrEqual(min(link.frame.width, link.frame.height), 44)

        // One tap makes the link and keeps his words, and the notice takes it back.
        link.tap()
        XCTAssertTrue(linked.waitForExistence(timeout: 5))
        XCTAssertFalse(mention.exists)
        XCTAssertEqual(text("Letters.md"), "You asked about [[A walk at dusk|a walk at DUSK]], and I never answered.")
        XCTAssertFalse(keys.exists)
        let undo = app.buttons["undo-archive"]
        XCTAssertTrue(undo.exists)
        capture("leads-linked")
        undo.tap()
        XCTAssertTrue(mention.waitForExistence(timeout: 5))
        XCTAssertEqual(text("Letters.md"), letters)
        XCTAssertFalse(undo.exists)

        // A tap on a row opens its note at the place, with no caret and no keyboard, and Back is where he was.
        let harbour = app.buttons["linked-The harbour in winter"]
        for _ in 0..<8 where !harbour.isHittable { editor.swipeDown(velocity: .slow) }
        sleep(1)
        let place = harbour.frame
        harbour.tap()
        sleep(1)
        XCTAssertTrue(words().contains("Nobody crosses now."), words())
        XCTAssertFalse(keys.exists, "opening a row leaves the keyboard down")
        XCTAssertEqual(back.label, "A walk at dusk")
        capture("leads-opened")
        back.tap()
        XCTAssertTrue(harbour.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertTrue(words().contains("kingfisher"))
        XCTAssertFalse(keys.exists)
        XCTAssertEqual(harbour.frame.minY, place.minY, accuracy: 2, "the page is where it was")
        capture("leads-back")

        // While he writes there is only the writing, and nothing on the page moves.
        for _ in 0..<4 { editor.swipeDown() }
        sleep(1)
        let before = editor.screenshot().image
        // Between his last line and the foot, where a tap goes on writing.
        editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 330, dy: 150)).tap()
        XCTAssertTrue(keys.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Linked from"].waitForNonExistence(timeout: 3), "gone while he writes")
        XCTAssertEqual(rows.count, 0)
        XCTAssertFalse(mention.exists)
        editor.typeText(" Quietly.")
        sleep(1)
        capture("leads-writing")
        XCTAssertEqual(rows.count, 0)
        app.buttons["done-typing"].tap()
        XCTAssertTrue(keys.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Linked from"].waitForExistence(timeout: 5))
        XCTAssertTrue(words().hasSuffix("with it. Quietly."), words())
        sleep(1)
        let first = XCTAttachment(image: before)
        first.name = "leads-before-writing"
        first.lifetime = .keepAlways
        add(first)
        capture("leads-written")
        XCTAssertTrue(text("A walk at dusk.md").contains("Quietly."))

        // The note changed elsewhere since: no link, and its words are as they are there.
        reach(link)
        try write("Letters.md", "Never mind a walk at dusk.")
        link.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        capture("leads-changed")
        app.alerts.buttons.firstMatch.tap()
        XCTAssertEqual(text("Letters.md"), "Never mind a walk at dusk.")
        XCTAssertFalse(keys.exists)
    }

    /// Three notes of one name: told apart, scrolled to, linked, and still the right one after a rename and a new launch.
    @MainActor func testLinksToNotesOfOneName() throws {
        let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
        let writing = data.appending(path: "Writing")
        for (path, body) in [("Home/Drafts/Poem", "The kettle sings at home."), ("Work/Drafts/Poem", "The lift hums at work."), ("Workshop/Poem", "The plane curls the oak."), ("Reading list", "First")] {
            let file = writing.appending(path: "\(path).md")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try body.write(to: file, atomically: true, encoding: .utf8)
        }
        func text(_ path: String) -> String { (try? String(contentsOf: writing.appending(path: path), encoding: .utf8)) ?? "" }
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": ProcessInfo.processInfo.environment["INKLING_APPEARANCE"] ?? "light", "INKLING_DEMO": "bundled", "INKLING_DATA_DIR": data.path]
        app.launch()
        defer { app.terminate() }
        app.buttons["tab-writing"].tap()
        let editor = app.textViews["editor"], list = app.buttons["doc-Reading list"], back = app.buttons["BackButton"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        list.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        sleep(1)
        func words() -> String { editor.value as? String ?? "" }
        /// The labels VoiceOver reads, for as many names as are offered.
        func offered() -> [String] {
            (0..<8).compactMap { let b = app.buttons["link-note-\($0)"]; return b.exists ? b.label : nil }
        }
        func offer(_ query: String) {
            editor.typeText(query)
            XCTAssertTrue(app.buttons["link-note-0"].waitForExistence(timeout: 5))
            sleep(1)
        }
        func chip(_ label: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'link-note-' AND label == %@", label)).firstMatch }
        let screen = app.windows.firstMatch.frame

        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        offer(" [[Poem")
        XCTAssertEqual(offered().sorted(), ["Poem, in Home/Drafts", "Poem, in Work/Drafts", "Poem, in Workshop"])
        capture("twins-offered")
        let last = app.buttons["link-note-2"], first = app.buttons["link-note-0"]
        XCTAssertGreaterThan(last.frame.maxX, screen.maxX, "they don't fit side by side")
        first.swipeLeft()
        sleep(1)
        XCTAssertTrue(last.isHittable)
        XCTAssertLessThanOrEqual(last.frame.maxX, screen.maxX)
        capture("twins-scrolled")
        last.swipeRight()
        sleep(1)
        XCTAssertGreaterThanOrEqual(first.frame.minX, 0, "and back again")
        XCTAssertEqual(words(), "First [[Poem", "a swipe picks nothing")
        let work = chip("Poem, in Work/Drafts")
        work.tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        XCTAssertEqual(words(), "First [[Work/Drafts/Poem]]")

        // "Work" is a folder, and "Workshop" only begins like it.
        editor.typeText(" [[")
        offer("Work/")
        XCTAssertEqual(offered(), ["Poem, in Work/Drafts"], "and no new note without a name")
        editor.typeText("Drafts/Poem")
        sleep(1)
        XCTAssertEqual(offered(), ["Poem, in Work/Drafts"], "nor one that is there")
        for _ in 0..<11 { editor.typeText(XCUIKeyboardKey.delete.rawValue) }
        capture("twins-folder")
        for _ in 0..<5 { editor.typeText(XCUIKeyboardKey.delete.rawValue) }
        offer("Works/")
        XCTAssertEqual(offered(), ["Poem, in Workshop"])
        for _ in 0..<9 { editor.typeText(XCUIKeyboardKey.delete.rawValue) }
        app.buttons["done-typing"].tap()
        sleep(1)
        XCTAssertEqual(words(), "First [[Work/Drafts/Poem]]")

        func open(_ body: String, _ shot: String) {
            editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 150, dy: 36)).tap()
            sleep(1)
            XCTAssertEqual(words(), body)
            XCTAssertEqual(back.label, "Reading list")
            capture(shot)
            back.tap()
            sleep(1)
        }
        open("The lift hums at work.", "twins-opened")

        back.tap()
        app.buttons["doc-Work"].tap()
        app.buttons["doc-Drafts"].tap()
        let poem = app.buttons["doc-Poem"]
        XCTAssertTrue(poem.waitForExistence(timeout: 5))
        poem.press(forDuration: 1)
        app.buttons["Rename…"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.buttons.firstMatch.tap()
        field.typeText("Lift")
        app.alerts.buttons["Rename"].tap()
        XCTAssertTrue(app.buttons["doc-Lift"].waitForExistence(timeout: 5))
        for _ in 0..<20 where text("Reading list.md").contains("Poem") { usleep(250_000) }
        XCTAssertEqual(text("Reading list.md"), "First [[Work/Drafts/Lift]]")
        XCTAssertEqual(text("Work/Drafts/Lift.md"), "The lift hums at work.")

        app.terminate()
        app.launch()
        app.buttons["tab-writing"].tap()
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        list.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertEqual(words(), "First [[Work/Drafts/Lift]]")
        open("The lift hums at work.", "twins-reopened")

        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        offer(" [[Poem")
        XCTAssertEqual(offered().sorted(), ["Poem, in Home/Drafts", "Poem, in Workshop"])
        chip("Poem, in Home/Drafts").tap()
        sleep(1)
        XCTAssertEqual(words(), "First [[Work/Drafts/Lift]] [[Home/Drafts/Poem]]")
        XCTAssertEqual(text("Home/Drafts/Poem.md"), "The kettle sings at home.")
        XCTAssertEqual(text("Workshop/Poem.md"), "The plane curls the oak.")
    }

    /// Links from a note's own folder to notes there are none of yet.
    @MainActor func testLinksThatMakeNotes() throws {
        let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
        let writing = data.appending(path: "Writing"), plan = writing.appending(path: "Work/Plan")
        try FileManager.default.createDirectory(at: plan, withIntermediateDirectories: true)
        try "[[./Nearby]]\n\n[[../Up]]\n\n[[Work/.]]\n".write(to: plan.appending(path: "Notes.md"), atomically: true, encoding: .utf8)
        func files() -> [String] {
            (FileManager.default.enumerator(atPath: writing.path)?.allObjects as? [String] ?? []).filter { !$0.hasPrefix(".") }.sorted()
        }
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": ProcessInfo.processInfo.environment["INKLING_APPEARANCE"] ?? "light", "INKLING_DEMO": "bundled", "INKLING_DATA_DIR": data.path]
        app.launch()
        defer { app.terminate() }
        app.buttons["tab-writing"].tap()
        let editor = app.textViews["editor"], back = app.buttons["BackButton"], make = app.alerts.buttons["Make Note"]
        for name in ["doc-Work", "doc-Plan", "doc-Notes"] {
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 10))
            app.buttons[name].tap()
        }
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        sleep(1)
        let words = editor.value as? String ?? ""
        func tap(_ line: CGFloat) { editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 75, dy: line)).tap() }
        func empty() -> Bool { !(editor.value as? String ?? "").contains("[[") }
        // Each paragraph is about 43 points under the last.
        for (line, path) in [(CGFloat(36), "Work/Plan/Nearby.md"), (79, "Work/Up.md")] {
            let before = files()
            tap(line)
            XCTAssertTrue(make.waitForExistence(timeout: 5))
            capture("makes-asked")
            make.tap()
            sleep(1)
            XCTAssertEqual(files(), (before + [path]).sorted())
            XCTAssertTrue(empty(), "the new note is open")
            back.tap()
            sleep(1)
            XCTAssertEqual(editor.value as? String, words)
            tap(line)
            sleep(1)
            XCTAssertFalse(make.exists, "the link has its note now")
            XCTAssertTrue(empty())
            back.tap()
            sleep(1)
        }
        let before = files()
        tap(122)
        sleep(1)
        XCTAssertFalse(make.exists)
        XCTAssertEqual(editor.value as? String, words)
        XCTAssertEqual(files(), before)
        capture("makes-none")
    }

    /// Run by compare/notes/phone.mjs, which has the server and the Mac's side.
    /// Driven by compare/fresh/fresh.mjs.
    @MainActor func testNewPhone() async throws {
        let env = ProcessInfo.processInfo.environment
        let server = try XCTUnwrap(env["INKLING_PROOF_SERVER"])
        func step(_ name: String) async throws {
            var ask = URLRequest(url: URL(string: "\(server)/proof/\(name)")!)
            ask.timeoutInterval = 900
            let (data, answer) = try await URLSession.shared.data(for: ask)
            XCTAssertEqual((answer as? HTTPURLResponse)?.statusCode, 200, "\(name): \(String(decoding: data, as: UTF8.self))")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": "light", "INKLING_PROOF_SIGN_IN": "1",
            "INKLING_DATA_DIR": try XCTUnwrap(env["INKLING_PROOF_DATA"]), "INKLING_PROOF_SERVER": server,
        ]
        app.launch()
        capture("new-empty")
        app.buttons["open-profile"].tap()
        try await step("slow")
        let sign = app.buttons["sign-in-google"]
        XCTAssertTrue(sign.waitForExistence(timeout: 10))
        sign.tap()
        let ask = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Continue"]
        let asked = ask.waitForExistence(timeout: 15)
        capture("new-sign-in")
        if !asked { print(app.debugDescription) }
        XCTAssertTrue(asked)
        ask.tap()
        try await step("signed")
        sleep(2)
        capture("new-signed")
        app.buttons["BackButton"].firstMatch.tap()
        sleep(1)
        capture("new-coming")
        XCTAssertTrue(app.staticTexts["Getting your library"].exists)
        try await step("first")
        sleep(1)
        capture("new-first")
        app.buttons["open-profile"].tap()
        sleep(1)
        capture("new-left")
        app.buttons["BackButton"].firstMatch.tap()
        // He reads while the rest comes.
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'item-Piece'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        XCTAssertTrue(app.textViews["reader"].firstMatch.waitForExistence(timeout: 10))
        sleep(1)
        capture("new-reading")
        try await step("lost")
        try await step("back")
        capture("new-reading-later")
        XCTAssertTrue(app.textViews["reader"].firstMatch.isHittable)
        if !app.buttons["BackButton"].isHittable { app.textViews["reader"].firstMatch.tap(); sleep(1) }
        app.buttons["BackButton"].tap()
        sleep(1)
        capture("new-back")
        try await step("all")
        sleep(2)
        capture("new-all")
        try await step("same")
        func open(_ title: String, in tab: String) {
            app.buttons[tab].tap()
            let row = app.buttons["item-\(title)"].firstMatch
            for _ in 0..<40 where !(row.exists && row.isHittable) { app.swipeUp(velocity: .fast) }
            XCTAssertTrue(row.isHittable, title)
            row.tap()
            XCTAssertTrue(app.textViews["reader"].firstMatch.waitForExistence(timeout: 10), title)
            sleep(2)
            capture("new-open-\(title)")
            if !app.buttons["BackButton"].isHittable { app.textViews["reader"].firstMatch.tap(); sleep(1) }
            app.buttons["BackButton"].tap()
            sleep(1)
        }
        open("Piece 60", in: "tab-inbox")
        open("Piece 0", in: "tab-inbox")
        open("Walden", in: "tab-library")
        app.buttons["tab-writing"].tap()
        XCTAssertTrue(app.buttons["doc-Essays"].waitForExistence(timeout: 10))
        capture("new-writing")
        app.buttons["doc-Essays"].tap()
        XCTAssertTrue(app.buttons["doc-Winter light"].waitForExistence(timeout: 5))
        app.terminate()
    }

    @MainActor func testWritingSync() async throws {
        let server = try XCTUnwrap(ProcessInfo.processInfo.environment["INKLING_PROOF_SERVER"])
        func step(_ name: String) async throws {
            var ask = URLRequest(url: URL(string: "\(server)/proof/\(name)")!)
            ask.timeoutInterval = 60
            let (data, answer) = try await URLSession.shared.data(for: ask)
            XCTAssertEqual((answer as? HTTPURLResponse)?.statusCode, 200, "\(name): \(String(decoding: data, as: UTF8.self))")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": "light", "INKLING_DEMO": "bundled",
            "INKLING_DATA_DIR": NSTemporaryDirectory() + UUID().uuidString, "INKLING_PROOF_SERVER": server,
        ]
        app.launch()
        app.buttons["tab-writing"].tap()
        XCTAssertTrue(app.buttons["doc-Field Notes from the Coast"].waitForExistence(timeout: 10))
        try await step("drafts")
        app.buttons["folder-menu"].tap()
        app.buttons["New Folder…"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        field.typeText("Essays")
        app.alerts.buttons["Create"].tap()
        let essays = app.buttons["doc-Essays"]
        XCTAssertTrue(essays.waitForExistence(timeout: 5))
        capture("sync-before")
        try await step("update")
        essays.tap()
        app.buttons["new-document"].tap()
        let editor = app.textViews["editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        sleep(1)
        editor.tap()
        editor.typeText("Winter light\nThe harbour freezes in January.")
        sleep(1)
        app.buttons["BackButton"].tap()
        let note = app.buttons["doc-Winter light"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        try await step("mac")
        func again() {
            XCUIDevice.shared.press(.home)
            sleep(16)
            app.activate()
        }
        again()
        let letters = app.buttons["doc-Letters"]
        XCTAssertTrue(letters.waitForExistence(timeout: 20))
        capture("sync-from-mac")
        letters.tap()
        app.buttons["doc-2026"].tap()
        XCTAssertTrue(app.buttons["doc-To Ada"].waitForExistence(timeout: 5))
        capture("sync-nested")
        app.buttons["folder-back"].tap()
        app.buttons["folder-back"].tap()
        // The same line, here and there.
        try await step("clash")
        note.tap()
        sleep(1)
        editor.tap()
        for _ in 0..<19 { editor.typeText(XCUIKeyboardKey.delete.rawValue) }
        editor.typeText("opens in June.")
        sleep(1)
        app.buttons["BackButton"].tap()
        try await step("same")
        let other = app.buttons["doc-Winter light, edited on Mac"]
        XCTAssertTrue(other.waitForExistence(timeout: 20))
        capture("sync-both")
        note.press(forDuration: 1)
        app.buttons["Open Other Version"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertTrue((editor.value as? String ?? "").contains("thaws in March"))
        app.buttons["BackButton"].tap()
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        app.buttons["folder-back"].tap()
        // What agents may do goes with the folder, both ways.
        XCTAssertTrue(essays.waitForExistence(timeout: 5))
        essays.press(forDuration: 1)
        app.buttons["Agents"].tap()
        app.buttons["Agents Can Read"].tap()
        try await step("agents")
        again()
        XCTAssertTrue(essays.waitForExistence(timeout: 5))
        sleep(3)
        essays.press(forDuration: 1)
        app.buttons["Agents"].tap()
        XCTAssertTrue(app.buttons["Ask me first"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["Ask me first"].isSelected)
        XCTAssertTrue(app.buttons["Agents Can Read"].isSelected)
        capture("sync-agents")
        app.buttons["Ask me first"].tap()
        sleep(1)
        XCTAssertTrue(app.buttons["doc-Field Notes from the Coast"].waitForExistence(timeout: 5))
        capture("sync-after")
        app.terminate()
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

    @MainActor func testCommandKLinksASelection() {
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
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Ask'")).firstMatch.waitForExistence(timeout: 5))
        let plain = (editor.value as? String ?? "").count
        editor.typeKey("k", modifierFlags: .command)
        capture("draft-link")
        XCTAssertEqual((editor.value as? String ?? "").count, plain + 4)
    }

    @MainActor func testEmptyAndFailingLists() throws {
        let app = XCUIApplication()
        let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
        let index = data.appendingPathComponent("library/library.json")
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": "light", "INKLING_DATA_DIR": data.path]
        app.launch()
        defer { app.terminate() }

        // Every empty page begins at one height, on the lists' margin, with its button there too.
        let inbox = app.staticTexts["Nothing to read yet"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 15))
        let top = inbox.frame
        XCTAssertEqual(top.minX, 24, accuracy: 0.5)
        XCTAssertEqual(app.buttons["Save a Link"].frame.minX, 24, accuracy: 0.5)
        app.buttons["tab-library"].tap()
        XCTAssertTrue(app.staticTexts["Your library is empty"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["Your library is empty"].frame.minY, top.minY, accuracy: 1)
        app.buttons["tab-writing"].tap()
        XCTAssertTrue(app.staticTexts["Nothing written yet"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["Nothing written yet"].frame.minY, top.minY, accuracy: 1)
        capture("empty-writing")
        app.terminate()

        // A library that can't be read never looks like an empty one, and comes back without a restart.
        try Data("{".utf8).write(to: index)
        app.launch()
        let again = app.buttons["open-library"]
        XCTAssertTrue(again.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Couldn’t open your library"].exists && !inbox.exists)
        capture("library-lost")
        again.tap()
        XCTAssertTrue(app.staticTexts["Couldn’t open your library"].waitForExistence(timeout: 5))
        XCTAssertEqual(try Data(contentsOf: index), Data("{".utf8), "the file is left as it was")
        try Data(#"{"books":[]}"#.utf8).write(to: index)
        again.tap()
        XCTAssertTrue(inbox.waitForExistence(timeout: 5))
    }

    @MainActor func testSearchInTheThreeLists() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let fixtures = ProcessInfo.processInfo.environment["INKLING_FIXTURES"] ?? ""
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": ProcessInfo.processInfo.environment["INKLING_APPEARANCE"] ?? "light", "INKLING_DEMO": "bundled",
                                 "INKLING_FIXTURES": fixtures, "INKLING_DATA_DIR": NSTemporaryDirectory() + UUID().uuidString]
        app.launch()
        defer { app.terminate() }
        let walking = app.buttons["item-Walking"], idlers = app.buttons["item-An Apology for Idlers"], emerson = app.buttons["item-Self-Reliance"]
        let field = app.textFields["list-search"], close = app.buttons["close-search"], clear = app.buttons["clear-draft-search"]
        XCTAssertTrue(walking.waitForExistence(timeout: 15))

        // The field takes the title's place and the list stands still until something is typed.
        let before = walking.frame
        app.buttons["list-search"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(walking.frame.minY, before.minY, accuracy: 0.5)
        XCTAssertTrue(idlers.exists)
        XCTAssertFalse(clear.exists && clear.isHittable)

        // Every list searches everything, by any word inside it. A row shows the words around what it found.
        let austen = app.buttons["item-Pride and Prejudice"]
        field.typeText("pemberley housekeeper")
        XCTAssertTrue(austen.waitForExistence(timeout: 30))
        XCTAssertTrue(austen.label.lowercased().contains("housekeeper"), "a row shows where: \(austen.label)")
        XCTAssertTrue(idlers.waitForNonExistence(timeout: 5))
        capture("search-inside")
        clear.tap()
        XCTAssertTrue(idlers.waitForExistence(timeout: 5))

        field.typeText("admonition")
        XCTAssertTrue(walking.waitForNonExistence(timeout: 5))
        XCTAssertTrue(emerson.label.contains("admonition"), "\(emerson.label)")
        clear.tap()
        field.typeText("the woods")
        XCTAssertTrue(austen.waitForExistence(timeout: 5))
        sleep(1)
        capture("search-found")
        clear.tap()
        field.typeText("zzqqxv")
        XCTAssertTrue(app.staticTexts["No Results for “zzqqxv”"].waitForExistence(timeout: 5))
        capture("search-none")
        clear.tap()

        // A slip is forgiven. A book opens at the words, in its own list, and Back is to the results.
        field.typeText("pemberly housekeeper")
        XCTAssertTrue(austen.waitForExistence(timeout: 5))
        austen.tap()
        XCTAssertTrue(app.buttons["BackButton"].waitForExistence(timeout: 10))
        sleep(2)
        XCTAssertTrue(app.descendants(matching: .any)["place"].firstMatch.label.contains("XLIII"), "the bar says where the words are")
        capture("search-opened")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 38, dy: 84)).tap()
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5), "the words are still there after a book")
        XCTAssertEqual(field.value as? String, "pemberly housekeeper")
        XCTAssertTrue(austen.exists)
        XCTAssertFalse(app.buttons["item-Walden"].exists)
        close.tap()
        XCTAssertTrue(app.buttons["item-Walden"].waitForExistence(timeout: 5))
        XCTAssertFalse(field.exists)
        app.buttons["tab-inbox"].tap()
        XCTAssertTrue(idlers.waitForExistence(timeout: 5))
        XCTAssertFalse(field.exists, "the search went to the Library")

        // A draft is found from any list too, and opens in Writing.
        app.buttons["list-search"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("quiet desk")
        let desk = app.buttons["doc-On Keeping a Quiet Desk"]
        XCTAssertTrue(desk.waitForExistence(timeout: 5))
        sleep(1)
        capture("search-draft")
        desk.tap()
        XCTAssertTrue(app.buttons["BackButton"].waitForExistence(timeout: 10))
        sleep(2)
        capture("search-draft-opened")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 38, dy: 84)).tap()
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(field.value as? String, "quiet desk")
        close.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    }

    /// What a search finds is on the screen once it is open: one short highlight of many, the comment on one,
    /// a line far into a long one, and words far into a draft. Back is to the results each time.
    @MainActor func testSearchOpensAtTheWords() throws {
        continueAfterFailure = false
        let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
        let documents = data.appending(path: "documents")
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        let marks: [[String: Any]] = (0..<90).map { i in
            var mark: [String: Any] = ["id": "k\(i)", "text": "Passage \(i) on the tide."]
            switch i {
            case 40: mark["text"] = "The moon pulls the estuary twice a day."
            case 52: mark["note"] = "Ask the harbourmaster."
            case 60: mark["text"] = (0..<90).map { "Line \($0) of a highlight that goes on for pages. " }.joined() + "Then a kittiwake calls." + (0..<30).map { " And line \($0) after it." }.joined()
            case 89: mark["text"] = "The last light is on the saltmarsh."
            default: break
            }
            return mark
        }
        let book: [String: Any] = ["id": "kindle", "title": "On Tides", "author": "A. Tidewater", "marks": marks]
        let catalog: [String: Any] = ["connections": [Any](), "destinations": [String: Any](), "channels": [String: Any](), "references": [String: Any](), "defaults": [String: Any](), "notebooks": ["kindle": book]]
        try JSONSerialization.data(withJSONObject: catalog).write(to: data.appending(path: "sources.json"))
        let draft = "On pigments" + (0..<160).map { i in
            switch i {
            case 90: return "\n\nThe pigment they called cinnabar came by sea."
            case 159: return "\n\nIt ends in ochre."
            default: return "\n\nParagraph \(i) is about nothing much, and runs on a little so that it takes a second line of the page."
            }
        }.joined()
        try draft.write(to: documents.appending(path: "pigments.md"), atomically: true, encoding: .utf8)
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": ProcessInfo.processInfo.environment["INKLING_APPEARANCE"] ?? "light", "INKLING_DEMO": "bundled", "INKLING_DATA_DIR": data.path]
        app.launch()
        defer { app.terminate() }
        let field = app.textFields["list-search"]
        XCTAssertTrue(app.buttons["list-search"].waitForExistence(timeout: 15))
        app.buttons["list-search"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        for (word, title, away) in [("estuary", "On Tides", "passage 32 on"), ("harbourmaster", "On Tides", "passage 40 on"), ("kittiwake", "On Tides", "line 0 of"),
                                    ("saltmarsh", "On Tides", "passage 70 on"), ("cinnabar", "On pigments", "paragraph 80 is"), ("ochre", "On pigments", "paragraph 140 is")] {
            field.typeText(word)
            let row = app.buttons["doc-\(title)"]
            XCTAssertTrue(row.waitForExistence(timeout: 30), word)
            XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 5))
            sleep(1)
            row.tap()
            XCTAssertTrue(app.buttons["BackButton"].waitForExistence(timeout: 10))
            sleep(2)
            capture("search-at-\(word)")
            // Between the bar at the top and the dock at the foot.
            let shown = wordsShown(from: 0.13, to: 0.86)
            XCTAssertTrue(shown.contains(word), "\(word) is not in sight: \(shown)")
            XCTAssertFalse(shown.contains(away), "\(word) opened at the start: \(shown)")
            app.buttons["BackButton"].tap()
            XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5), "Back is to the results")
            XCTAssertEqual(field.value as? String, word)
            XCTAssertTrue(row.exists)
            app.buttons["clear-draft-search"].tap()
        }
    }

    /// Back from a result is to the same rows where they were, in whichever list the piece belongs to: an
    /// article from the Inbox it was looked for in, then a book and a draft that are in other lists.
    @MainActor func testSearchKeepsItsRows() throws {
        continueAfterFailure = false
        let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
        let documents = data.appending(path: "documents")
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        for i in 10..<34 {
            try "Lantern \(i)\n\nAt dusk the lantern on the quay was lit, and the boats came in under it one by one.".write(to: documents.appending(path: "lit\(i).md"), atomically: true, encoding: .utf8)
        }
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": ProcessInfo.processInfo.environment["INKLING_APPEARANCE"] ?? "light", "INKLING_DEMO": "bundled",
                                 "INKLING_FIXTURES": ProcessInfo.processInfo.environment["INKLING_FIXTURES"] ?? "", "INKLING_DATA_DIR": data.path]
        app.launch()
        defer { app.terminate() }
        let field = app.textFields["list-search"], rows = app.collectionViews.firstMatch
        XCTAssertTrue(app.buttons["list-search"].waitForExistence(timeout: 15))
        let lanterns = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'doc-Lantern'"))
        for name in ["item-An Apology for Idlers", "item-Walden", "doc-Lantern"] {
            app.buttons["tab-inbox"].tap()
            XCTAssertTrue(app.buttons["list-search"].wait(for: \.isHittable, toEqual: true, timeout: 10))
            app.buttons["list-search"].tap()
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.typeText("the")
            XCTAssertTrue(lanterns.firstMatch.waitForExistence(timeout: 30))
            sleep(1)
            // A slow drag, let go at rest, until the row is clear of the bar and the keyboard. All three are too far down to be there at first.
            let middle = app.frame.height * 0.2 ... app.frame.height * 0.55
            var row = app.buttons[name], turns = 0
            repeat {
                rows.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)).press(forDuration: 0.05, thenDragTo: rows.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)), withVelocity: .slow, thenHoldForDuration: 0.3)
                turns += 1
                if name == "doc-Lantern" { row = lanterns.allElementsBoundByIndex.first { $0.isHittable && middle.contains($0.frame.midY) } ?? row }
            } while turns < 12 && !(row.exists && row.isHittable && middle.contains(row.frame.midY))
            XCTAssertTrue(row.exists && row.isHittable, "\(name) is among the results")
            let id = row.identifier, before = row.frame
            capture("search-rows-\(name)")
            row.tap()
            XCTAssertTrue(app.buttons["BackButton"].waitForExistence(timeout: 10))
            sleep(2)
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 38, dy: 84)).tap()
            XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5))
            sleep(1)
            capture("search-rows-back-\(name)")
            XCTAssertEqual(field.value as? String, "the")
            XCTAssertTrue(app.buttons[id].exists, "\(id) is still in sight")
            XCTAssertEqual(app.buttons[id].frame.minY, before.minY, accuracy: 1, "\(id) is where it was")
            app.buttons["close-search"].tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        }
    }

    /// Finds words far into a book, one after another, with the page following.
    /// What the screen shows between two heights, read from its picture. Asking for elements takes
    /// half a minute with a whole book open, and gives its words whether or not they are in sight.
    @MainActor func wordsShown(from top: CGFloat, to foot: CGFloat) -> String {
        guard let image = XCUIScreen.main.screenshot().image.cgImage else { return "" }
        let high = CGFloat(image.height)
        guard let shown = image.cropping(to: CGRect(x: 0, y: high * top, width: CGFloat(image.width), height: high * (foot - top))) else { return "" }
        let read = VNRecognizeTextRequest()
        try? VNImageRequestHandler(cgImage: shown).perform([read])
        return (read.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ").lowercased()
    }

    @MainActor func testFindInsideABook() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let env = ProcessInfo.processInfo.environment
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": env["INKLING_APPEARANCE"] ?? "light", "INKLING_DEMO": "bundled",
                                 "INKLING_FIXTURES": env["INKLING_FIXTURES"] ?? "", "INKLING_DATA_DIR": NSTemporaryDirectory() + UUID().uuidString]
        app.launch()
        defer { app.terminate() }
        let austen = app.buttons["item-Pride and Prejudice"]
        XCTAssertTrue(app.buttons["tab-library"].waitForExistence(timeout: 15))
        app.buttons["tab-library"].tap()
        XCTAssertTrue(austen.waitForExistence(timeout: 5))
        austen.tap()
        @MainActor func touch(_ x: Double, _ y: Double) { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap() }
        sleep(4)
        XCTAssertTrue(wordsShown(from: 0.07, to: 0.13).contains("30%"))
        touch(0.48, 0.096)
        let find = app.buttons["find-from-reader"]
        XCTAssertTrue(find.waitForExistence(timeout: 60))
        capture("find-details")
        find.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 60))
        app.typeText("saloon")
        sleep(4)
        capture("find-first")
        let first = wordsShown(from: 0.14, to: 0.58)
        XCTAssertTrue(first.contains("saloon"), "the found word is on the page: \(first)")
        XCTAssertFalse(wordsShown(from: 0.07, to: 0.13).contains("30%"), "the bar says where it is")
        app.typeText("\n")
        sleep(2)
        touch(0.908, 0.957)
        sleep(4)
        capture("find-next")
        let next = wordsShown(from: 0.14, to: 0.92)
        XCTAssertTrue(next.contains("saloon"), "so is the next one: \(next)")
        XCTAssertNotEqual(first, next)
        touch(0.1, 0.957)
        sleep(2)
        capture("find-done")
        XCTAssertTrue(app.buttons["tab-library"].isHittable, "the tab bar is back")
    }

    /// Collections made, filled, opened, renamed, merged and deleted by hand, and still there the next time.
    /// A collection fills by its name, says why, and leaves out what he takes out.
    @MainActor func testCollectionsSortThemselves() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let fixtures = ProcessInfo.processInfo.environment["INKLING_FIXTURES"] ?? ""
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": "light", "INKLING_DEMO": "bundled",
                                 "INKLING_FIXTURES": fixtures, "INKLING_DATA_DIR": NSTemporaryDirectory() + UUID().uuidString]
        app.launch()
        defer { app.terminate() }
        let walking = app.buttons["item-Walking"], back = app.buttons["collection-back"], filter = app.buttons["filter"]
        @MainActor func tap(_ button: XCUIElement, line: UInt = #line) {
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 10), "\(button)", line: line)
            button.tap()
        }
        XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 20))
        tap(filter)
        tap(app.buttons["Collections"])
        tap(app.buttons["New Collection…"])
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Walking")
        tap(app.alerts.buttons["Create"])
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertTrue(walking.waitForExistence(timeout: 15))
        sleep(1)
        capture("collection-sorted")
        walking.press(forDuration: 0.9)
        sleep(1)
        capture("collection-sorted-why")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Remove from “Walking”")).firstMatch)
        XCTAssertTrue(walking.waitForNonExistence(timeout: 5))
        sleep(4)
        XCTAssertFalse(walking.exists)
        tap(filter)
        sleep(1)
        capture("collection-sorted-filter")
        tap(app.buttons["Add Automatically"])
        tap(filter)
        tap(app.buttons["Collections"])
        sleep(1)
        capture("collection-sorted-switch")
        tap(app.buttons["Sort Automatically"])
        tap(filter)
        XCTAssertTrue(app.buttons["Rename…"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Add Automatically"].exists)
    }

    @MainActor func testCollections() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let fixtures = ProcessInfo.processInfo.environment["INKLING_FIXTURES"] ?? ""
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": "light", "INKLING_DEMO": "bundled",
                                 "INKLING_FIXTURES": fixtures, "INKLING_DATA_DIR": NSTemporaryDirectory() + UUID().uuidString]
        app.launch()
        defer { app.terminate() }
        let walking = app.buttons["item-Walking"], idlers = app.buttons["item-An Apology for Idlers"], emerson = app.buttons["item-Self-Reliance"]
        let walden = app.buttons["item-Walden"], back = app.buttons["collection-back"], filter = app.buttons["filter"], undo = app.buttons["undo-archive"]
        @MainActor func tap(_ button: XCUIElement, line: UInt = #line) {
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 10), "\(button)", line: line)
            button.tap()
        }
        @MainActor func name(_ words: String, _ action: String) {
            let field = app.alerts.textFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            if let old = field.value as? String, old != "Name" { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count)) }
            field.typeText(words)
            tap(app.alerts.buttons[action])
            XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
        }
        XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 20))

        tap(filter)
        sleep(1)
        capture("collections-filter")
        tap(app.buttons["Collections"])
        tap(app.buttons["New Collection…"])
        name("Design", "Create")
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertTrue(walking.waitForNonExistence(timeout: 5))
        capture("collection-empty")
        tap(app.buttons["collection-add"])
        tap(walking)
        tap(emerson)
        tap(walden)
        XCTAssertEqual(walden.value as? String, "In this collection")
        XCTAssertEqual(idlers.value as? String, "Not in this collection")
        sleep(1)
        capture("collection-pick")
        tap(back)
        XCTAssertTrue(idlers.waitForNonExistence(timeout: 5))
        XCTAssertTrue(walden.exists && walking.exists && emerson.exists)
        sleep(1)
        capture("collection")

        // A book opened from Inbox's collection, and the way back to it.
        tap(walden)
        let page = app.buttons["BackButton"]
        XCTAssertTrue(page.wait(for: \.isHittable, toEqual: true, timeout: 10))
        sleep(1)
        tap(app.buttons["place"])
        let grouped = app.buttons["collections-from-reader"]
        XCTAssertTrue(grouped.waitForExistence(timeout: 5))
        XCTAssertEqual(grouped.label, "Collections: Design")
        sleep(1)
        capture("collection-details")
        tap(grouped)
        tap(app.buttons["New Collection…"])
        name("Woods", "Create")
        XCTAssertTrue(grouped.wait(for: \.label, toEqual: "Collections: Design, Woods", timeout: 5))
        tap(app.buttons["close-reading-details"])
        tap(page)
        XCTAssertTrue(back.wait(for: \.isHittable, toEqual: true, timeout: 5))

        // Out by the row's menu, and back in one step.
        emerson.press(forDuration: 0.9)
        sleep(1)
        capture("collection-row-menu")
        tap(app.buttons["Remove from “Design”"])
        XCTAssertTrue(emerson.waitForNonExistence(timeout: 5))
        capture("collection-undo")
        tap(undo)
        XCTAssertTrue(emerson.waitForExistence(timeout: 5))

        tap(filter)
        sleep(1)
        capture("collection-menu")
        tap(app.buttons["Rename…"])
        name("Essays", "Rename")
        XCTAssertTrue(app.staticTexts["Essays"].waitForExistence(timeout: 5))
        tap(filter)
        tap(app.buttons["Merge Into"])
        tap(app.buttons["Woods"])
        XCTAssertTrue(app.staticTexts["Woods"].waitForExistence(timeout: 5))
        XCTAssertTrue(walking.exists && emerson.exists && walden.exists)
        tap(undo)
        XCTAssertTrue(app.staticTexts["Essays"].waitForExistence(timeout: 5))
        tap(filter)
        tap(app.buttons["Delete Collection"])
        XCTAssertTrue(idlers.waitForExistence(timeout: 5))
        XCTAssertTrue(walking.exists && emerson.exists)
        XCTAssertFalse(back.exists)
        app.terminate()

        // The next time, at the largest text.
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        // What he is reading fills the screen at this size, and the rest is under it.
        XCTAssertTrue(idlers.wait(for: \.isHittable, toEqual: true, timeout: 20))
        tap(filter)
        // The menu itself scrolls at this size.
        app.buttons["Newsletters"].swipeUp()
        tap(app.buttons["Collections"])
        XCTAssertFalse(app.buttons["Essays"].exists)
        tap(app.buttons["Woods"])
        XCTAssertTrue(walden.waitForExistence(timeout: 5))
        XCTAssertFalse(walking.exists)
        tap(filter)
        tap(app.buttons["Add or Remove Items…"])
        XCTAssertTrue(walking.waitForExistence(timeout: 5))
        sleep(1)
        capture("collection-largest-pick")
    }

    /// Each page of Appearance opens over the one before it, from Profile and from a tab, and Back goes one page.
    @MainActor func testAppearancePages() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_SNAPSHOTS": "YES", "INKLING_FAKE_AI": "1", "INKLING_APPEARANCE": "light",
            "INKLING_DEMO": "bundled", "INKLING_DATA_DIR": NSTemporaryDirectory() + UUID().uuidString]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["item-Walking"].waitForExistence(timeout: 45))
        @MainActor func tap(_ button: XCUIElement) {
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 10), "\(button)")
            button.tap()
        }
        let back = app.buttons["BackButton"], face = app.buttons["reader-face"], tabs = app.otherElements["tab-bar"]
        @MainActor func pages() {
            tap(app.buttons["typography"])
            XCTAssertTrue(app.navigationBars["Typography"].waitForExistence(timeout: 5))
            tap(app.buttons["weight"])
            tap(app.buttons["Bold"])
            sleep(1)
            XCTAssertEqual(app.buttons["weight"].value as? String, "Bold")
            tap(app.buttons["weight"])
            tap(app.buttons["Regular"])
            tap(back)
            tap(face)
            XCTAssertTrue(app.navigationBars["Fonts"].waitForExistence(timeout: 5))
            tap(app.buttons["Literata"])
            XCTAssertTrue(app.buttons["Literata"].wait(for: \.isSelected, toEqual: true, timeout: 5), "the faces stay up to be compared")
            tap(back)
            XCTAssertTrue(face.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertEqual(face.value as? String, "Literata")
            tap(face)
            tap(app.buttons["Source Serif 4"])
            app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
            XCTAssertTrue(face.wait(for: \.isHittable, toEqual: true, timeout: 5), "a swipe goes back one page")
            XCTAssertEqual(face.value as? String, "Source Serif 4")
        }
        tap(tabs.buttons["Appearance"])
        pages()
        XCTAssertTrue(app.buttons["open-profile"].isHittable, "the tab is under its last page")
        tap(app.buttons["open-profile"])
        tap(app.buttons["profile-appearance"])
        pages()
        tap(back)
        tap(app.buttons["profile-provider"])
        let provider = app.buttons["provider"]
        tap(provider)
        tap(app.buttons["Gemini"])
        sleep(1)
        XCTAssertEqual(provider.value as? String, "Gemini")
        tap(provider)
        tap(app.buttons["Claude"])
    }

    /// One theme colors every part of the app. Each part is looked at where only the ground shows, in papers carried
    /// over from an earlier build, in themes he made, and as the system turns dark and light with the app open.
    @MainActor func testOneTheme() throws {
        let turn = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["INKLING_SNAP_DATA"])).appending(path: "turn")
        // app/snap.sh turns the system. Setting it from inside a journey does nothing.
        @MainActor func ask(_ what: String) throws {
            try what.write(to: turn, atomically: true, encoding: .utf8)
            for _ in 0..<50 where FileManager.default.fileExists(atPath: turn.path) { usleep(100_000) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: turn.path), "app/snap.sh didn't hear \(what)")
            sleep(1)
        }
        @MainActor func system(dark: Bool) throws { try ask(dark ? "dark" : "light") }
        defer { try? system(dark: false) }
        let own = #"{"light":6,"dark":6,"day":[{"name":"Peach","background":16770256,"text":3810328,"accent":10502160}],"night":[{"name":"Pine","background":1057820,"text":14543842,"accent":8376488}]}"#
        // An argument is read as a property list, so the braces need quotes around them.
        let starts: [(name: String, paper: String, tone: String, saved: [String], light: Int, dark: Int, names: (String, String))] = [
            ("sepia", "sepia", "system", [], 0xF4ECD8, 0x1A1A1D, ("Sepia", "Ink")),
            ("dusk", "dusk", "dark", [], 0xFDFDFC, 0x2B2D33, ("Cloud", "Dusk")),
            ("own", "sepia", "system", ["-inkling.themes", "\"\(own.replacingOccurrences(of: "\"", with: "\\\""))\"", "-inkling.themePair", "1"], 0xFFE4D0, 0x10241C, ("Peach", "Pine")),
        ]
        for start in starts {
            try system(dark: false)
            try ask("new")
            let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
            try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
            try #"{"provider":"Claude","reading":{"synced":false,"look":{"mode":"\#(start.paper)"}}}"#
                .write(to: data.appending(path: "settings.json"), atomically: true, encoding: .utf8)
            let app = XCUIApplication()
            app.launchArguments = start.saved
            app.launchEnvironment = ["INKLING_SNAPSHOTS": "YES", "INKLING_FAKE_AI": "1", "INKLING_APPEARANCE": start.tone,
                "INKLING_DEMO": "bundled", "INKLING_DATA_DIR": data.path]
            app.launch()
            defer { app.terminate() }
            let tabs = app.otherElements["tab-bar"], walking = app.buttons["item-Walking"]
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 45))
            @MainActor func look(_ part: String, _ dark: Bool, _ places: [(String, CGFloat, CGFloat)]) {
                sleep(1)
                let name = "\(start.name)-\(dark ? "dark" : "light")-\(part)"
                capture(name)
                let want = dark ? start.dark : start.light
                for (place, x, y) in places {
                    let seen = color(x, y)
                    for shift in [16, 8, 0] where abs((seen >> shift) & 255 - (want >> shift) & 255) > 3 {
                        XCTFail("\(name): \(place) is \(String(seen, radix: 16)), not \(String(want, radix: 16))")
                        break
                    }
                }
            }
            for dark in start.tone == "dark" ? [true] : [false, true] {
                tabs.buttons["Inbox"].tap()
                look("list", dark, [("the bar", 0.5, 0.075), ("the edge of the list", 0.01, 0.3), ("below the list", 0.5, 0.7), ("the foot", 0.01, 0.99)])
                tabs.buttons["Library"].tap()
                look("library", dark, [("the bar", 0.5, 0.075), ("below the list", 0.5, 0.7)])
                tabs.buttons["Inbox"].tap()
                (dark ? app.buttons["item-Self-Reliance"] : walking).tap()
                XCTAssertTrue(app.textViews["reader"].waitForExistence(timeout: 10))
                // With the page still open, the system turns and turns back.
                look("reading", dark, [("the page", 0.01, 0.5), ("the head of the page", 0.01, 0.08), ("the foot of the page", 0.01, 0.99)])
                if start.tone == "system" {
                    try system(dark: !dark)
                    look("turned", !dark, [("the page", 0.01, 0.5), ("the head of the page", 0.01, 0.08)])
                    try system(dark: dark)
                }
                app.buttons["appearance"].tap()
                XCTAssertTrue(app.buttons["light-theme"].waitForExistence(timeout: 5))
                XCTAssertEqual(app.buttons[dark ? "dark-theme" : "light-theme"].value as? String, dark ? start.names.1 : start.names.0)
                look("sheet", dark, [("the page behind the sheet", 0.01, 0.3)])
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
                app.buttons["BackButton"].tap()
                tabs.buttons["Writing"].tap()
                look("notes", dark, [("the bar", 0.5, 0.075), ("below the list", 0.5, 0.75)])
                app.buttons["new-document"].tap()
                XCTAssertTrue(app.textViews["editor"].waitForExistence(timeout: 5))
                look("writing", dark, [("the page", 0.01, 0.3), ("the head of the page", 0.01, 0.08), ("the empty page", 0.5, 0.35)])
                app.buttons["BackButton"].tap()
                tabs.buttons["Appearance"].tap()
                look("appearance", dark, [("the edge of the page", 0.01, 0.5), ("the head of the page", 0.01, 0.08)])
                if start.tone == "system", !dark { try system(dark: true) }
            }
        }
    }

    /// The color on the screen at a part of its width and height, as sRGB.
    @MainActor private func color(_ x: CGFloat, _ y: CGFloat) -> Int {
        guard let cg = XCUIScreen.main.screenshot().image.cgImage,
              let one = cg.cropping(to: CGRect(x: Int(CGFloat(cg.width) * x), y: Int(CGFloat(cg.height) * y), width: 1, height: 1)) else { return -1 }
        var rgba = [UInt8](repeating: 0, count: 4)
        CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
            .draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Int(rgba[0]) << 16 | Int(rgba[1]) << 8 | Int(rgba[2])
    }

    @MainActor func testBrowseAndDiscover() throws {
        let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        let links = """
        {"kind":"links","schemaVersion":1,"nextCursor":null,"items":[
        {"category":"clean_article","url":"https://quietgardens.org/walls","title":"Why old gardens have walls","snippet":"A wall holds the warmth of the day.","words":1450},
        {"category":"clean_article","url":"https://tidenotes.net/atlas","title":"The last tide atlas","snippet":"One office drew every current by hand.","words":2300}]}
        """
        try links.write(to: data.appending(path: "links.json"), atomically: true, encoding: .utf8)
        let words = String(repeating: "<p>The brick matters less than the direction it faces, and gardeners used to speak of the two sides as different counties.</p>", count: 8)
        try "<html><head><title>Why old gardens have walls</title></head><body><article><h1>Why old gardens have walls</h1>\(words)</article></body></html>"
            .write(to: data.appending(path: "publisher.html"), atomically: true, encoding: .utf8)
        let app = XCUIApplication()
        app.launchArguments = ["-inkling.browse.discover", "0", "-inkling.browse.later", "()", "-inkling.browse.less", "()", "-inkling.browse.place", ""]
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": "light", "INKLING_DEMO": "bundled", "INKLING_DATA_DIR": data.path]
        app.launch()
        defer { app.terminate() }
        let walking = app.buttons["item-Walking"], read = app.buttons["browse-read"], first = app.buttons["suggestion-0"]
        XCTAssertTrue(walking.waitForExistence(timeout: 15))
        func point(_ x: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.6)) }
        func back() { point(0.1).press(forDuration: 0.05, thenDragTo: point(0.9), withVelocity: 500, thenHoldForDuration: 0.2) }
        func choose(_ name: String) {
            app.buttons["browse-more"].tap()
            let choice = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 5), name)
            choice.tap()
        }
        app.buttons["filter"].tap()
        app.buttons["Browse openings"].tap()
        XCTAssertTrue(read.waitForExistence(timeout: 5))
        XCTAssertEqual(read.label, "Read", "an unread article comes first")
        sleep(1)
        capture("browse")

        // It opens and comes back to where it was. A swipe let go early leaves Browse up.
        read.tap()
        XCTAssertTrue(app.buttons["BackButton"].waitForExistence(timeout: 5))
        sleep(1)
        capture("browse-opened")
        app.buttons["BackButton"].tap()
        XCTAssertTrue(read.wait(for: \.isHittable, toEqual: true, timeout: 5))
        point(0.2).press(forDuration: 0.05, thenDragTo: point(0.4), withVelocity: 300, thenHoldForDuration: 0.4)
        sleep(1)
        XCTAssertTrue(read.isHittable, "Browse came back")

        // Discover asks first, and Cancel leaves it off.
        choose("Discover")
        XCTAssertTrue(app.alerts.buttons["Cancel"].waitForExistence(timeout: 5))
        app.alerts.buttons["Cancel"].tap()
        sleep(1)
        XCTAssertTrue(read.isHittable && !first.exists, "nothing was fetched")
        choose("Discover")
        XCTAssertTrue(app.alerts.buttons["Turn On"].waitForExistence(timeout: 5))
        app.alerts.buttons["Turn On"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        sleep(1)
        capture("discover")

        // Both can be saved, one from the list and one from its page.
        app.buttons["suggestion-save-1"].tap()
        XCTAssertTrue(app.buttons["suggestion-save-1"].wait(for: \.label, toEqual: "Saved to Inbox", timeout: 5))
        first.tap()
        let save = app.buttons["discover-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue((app.textViews["discover-page"].value as? String ?? "").contains("Why old gardens have walls"))
        sleep(1)
        capture("discover-article")
        save.tap()
        XCTAssertTrue(save.wait(for: \.label, toEqual: "Saved to Inbox", timeout: 10))

        // Three swipes go back to the Inbox, where the saved article now is.
        back()
        XCTAssertTrue(first.wait(for: \.isHittable, toEqual: true, timeout: 5))
        back()
        XCTAssertTrue(read.wait(for: \.isHittable, toEqual: true, timeout: 5))
        back()
        XCTAssertTrue(app.buttons.matching(identifier: "item-Why old gardens have walls").firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["browse-more"].exists)
    }

    @MainActor func testFoldersVersionsAndTheWritingBar() throws {
        let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
        let writing = data.appending(path: "Writing")
        try FileManager.default.createDirectory(at: writing.appending(path: "Essays"), withIntermediateDirectories: true)
        try "The pace decides what you see.".write(to: writing.appending(path: "Essays/On Walking Slowly.md"), atomically: true, encoding: .utf8)
        try "Four by the tide table.".write(to: writing.appending(path: "Tides.md"), atomically: true, encoding: .utf8)
        try "Two by the tide table.".write(to: writing.appending(path: "Tides, edited on Mac.md"), atomically: true, encoding: .utf8)
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": "light", "INKLING_DEMO": "bundled", "INKLING_DATA_DIR": data.path]
        app.launch()
        defer { app.terminate() }
        app.buttons["tab-writing"].tap()
        let essays = app.buttons["doc-Essays"], inside = app.buttons["doc-On Walking Slowly"]
        XCTAssertTrue(essays.waitForExistence(timeout: 10))
        XCTAssertEqual(essays.label, "Essays, Folder, 1 item")
        capture("writing-folders")

        // In by a tap, back by a swipe. One let go early leaves the folder open.
        essays.tap()
        XCTAssertTrue(inside.waitForExistence(timeout: 5))
        sleep(1)
        func point(_ x: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.6)) }
        point(0.2).press(forDuration: 0.05, thenDragTo: point(0.4), withVelocity: 300, thenHoldForDuration: 0.4)
        sleep(1)
        XCTAssertTrue(inside.isHittable && !essays.exists, "the folder came back")
        point(0.1).press(forDuration: 0.05, thenDragTo: point(0.9), withVelocity: 500, thenHoldForDuration: 0.2)
        XCTAssertTrue(essays.wait(for: \.isHittable, toEqual: true, timeout: 5), "a swipe goes up a folder")
        XCTAssertFalse(app.buttons["folder-back"].exists)

        // The second line of a note that changed in two places opens the other version.
        app.buttons["other-version"].tap()
        let editor = app.textViews["editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertEqual(editor.value as? String, "Two by the tide table.")
        app.buttons["BackButton"].tap()
        XCTAssertTrue(essays.wait(for: \.isHittable, toEqual: true, timeout: 5))
        app.buttons["doc-Tides"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertEqual(editor.value as? String, "Four by the tide table.", "the rest of the row opens the note itself")
        app.buttons["BackButton"].tap()
        XCTAssertTrue(essays.wait(for: \.isHittable, toEqual: true, timeout: 5))

        // The title comes into the bar once it has gone under it.
        app.buttons["doc-On Keeping a Quiet Desk"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        sleep(1)
        capture("writing-top")
        editor.swipeUp(velocity: .slow)
        sleep(1)
        capture("writing-titled")
    }

    /// Folding by the arrows beside headings, jumping by the outline's menu, deleting under a fold with
    /// the keyboard, and restoring a version and what it replaced.
    @MainActor func testOutlineFoldsAndVersions() throws {
        continueAfterFailure = false
        let body = "# A quiet desk\n\nIt holds almost nothing.\n\n## Morning light\n\nThe lamp stays off until dusk.\n\n### The kettle\n\nIt boils while I read. ☕️\n\n## What stays\n\nA cup and a pencil."
        for tone in ["light", "dark"] {
            let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
            let writing = data.appending(path: "Writing")
            try FileManager.default.createDirectory(at: writing, withIntermediateDirectories: true)
            let file = writing.appending(path: "A quiet desk.md")
            try body.write(to: file, atomically: true, encoding: .utf8)
            let app = XCUIApplication()
            app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": tone, "INKLING_DEMO": "bundled", "INKLING_DATA_DIR": data.path]
            app.launch()
            app.buttons["tab-writing"].tap()
            let row = app.buttons["doc-A quiet desk"]
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            row.tap()
            let editor = app.textViews["editor"], outline = app.buttons["outline"]
            XCTAssertTrue(editor.waitForExistence(timeout: 10))
            sleep(1)
            func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)) }
            XCTAssertEqual(marginArrows(app).count, 3, "an arrow beside each heading but the title")
            capture("folds-open-\(tone)")

            // A tap on an arrow folds, and doesn't bring the keyboard.
            at(8, marginArrows(app)[0]).tap()
            sleep(1)
            XCTAssertEqual(marginArrows(app).count, 2, "the heading inside is folded away too")
            XCTAssertEqual(app.keyboards.count, 0)
            XCTAssertEqual(editor.value as? String, body)
            capture("folds-one-\(tone)")
            at(8, marginArrows(app)[0]).tap()
            sleep(1)
            XCTAssertEqual(marginArrows(app).count, 3, "a second tap opens it")
            at(8, marginArrows(app)[0]).tap()
            sleep(1)

            // The menu knows what is folded, and a heading chosen in it comes out of its fold.
            outline.tap()
            let kettle = app.buttons.matching(NSPredicate(format: "label CONTAINS 'The kettle'")).firstMatch
            XCTAssertTrue(kettle.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Open All Sections"].exists)
            capture("folds-menu-\(tone)")
            kettle.tap()
            sleep(1)
            // The heading comes to the top, which puts the one over it out of sight.
            capture("folds-jump-\(tone)")
            editor.swipeDown()
            sleep(1)
            XCTAssertEqual(marginArrows(app).count, 3)

            // Find reaches words that are folded away, and opens the section they are in.
            at(8, marginArrows(app)[0]).tap()
            sleep(1)
            XCTAssertEqual(marginArrows(app).count, 2)
            at(200, marginArrows(app)[1]).tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            let find = app.searchFields.firstMatch
            app.typeKey("f", modifierFlags: .command)
            // Once the app has been opened a second time, the simulator spends the first hardware key on
            // putting the on-screen keyboard away. It does so with or without folds, and the next key arrives.
            if !find.waitForExistence(timeout: 5) { app.typeKey("f", modifierFlags: .command) }
            XCTAssertTrue(find.waitForExistence(timeout: 5))
            find.typeText("boils while\n")
            sleep(1)
            capture("folds-find-\(tone)")
            app.buttons["find.doneButton"].tap()
            XCTAssertTrue(find.waitForNonExistence(timeout: 5))
            if app.buttons["done-typing"].exists { app.buttons["done-typing"].tap() }
            sleep(1)
            // It scrolled to the words, which can put the first heading out of sight.
            editor.swipeDown()
            sleep(1)
            XCTAssertEqual(marginArrows(app).count, 3, "the section found in is open")
            XCTAssertEqual(editor.value as? String, body)

            // Delete at the start of the heading under a fold opens it. Only the next one deletes.
            at(8, marginArrows(app)[0]).tap()
            sleep(1)
            at(24, marginArrows(app)[1]).tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            sleep(1)
            editor.typeText(XCUIKeyboardKey.delete.rawValue)
            sleep(1)
            XCTAssertEqual(editor.value as? String, body, "nothing unseen is deleted")
            capture("folds-delete-\(tone)")
            editor.typeText(XCUIKeyboardKey.delete.rawValue)
            let edited = body.replacingOccurrences(of: "☕️\n\n##", with: "☕️\n##")
            XCTAssertEqual(editor.value as? String, edited)
            app.buttons["done-typing"].tap()
            sleep(1)

            // Restore the text from before, then what that replaced.
            for want in [body, edited] {
                outline.tap()
                let versions = app.buttons["Versions…"]
                XCTAssertTrue(versions.waitForExistence(timeout: 5))
                versions.tap()
                let restore = app.buttons["restore-version"]
                XCTAssertTrue(restore.waitForExistence(timeout: 5))
                sleep(1)
                capture("versions-\(want == body ? "older" : "back")-\(tone)")
                restore.tap()
                XCTAssertTrue(restore.waitForNonExistence(timeout: 5))
                XCTAssertEqual(editor.value as? String, want)
                XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), want)
            }
            app.terminate()
        }
    }

    /// The style check: off at first, turned on beside the page's other choices, quiet in the sentence being
    /// typed, folded away with its section, and still on after a relaunch.
    @MainActor func testStyleCheck() throws {
        continueAfterFailure = false
        let body = "# A quiet desk\n\nThe window was opened at six, and the room was very cold. At the end of the day, the the kettle wins.\n\n## Morning light\n\nIt was really dark. Read [the very long note](https://a.test/very) for more.\n\n> It was very late when she wrote this.\n\n## What stays\n\nA cup and a pencil."
        for tone in ["light", "dark"] {
            let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
            let writing = data.appending(path: "Writing")
            try FileManager.default.createDirectory(at: writing, withIntermediateDirectories: true)
            let file = writing.appending(path: "A quiet desk.md")
            try body.write(to: file, atomically: true, encoding: .utf8)
            let app = XCUIApplication()
            app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": tone, "INKLING_DEMO": "bundled", "INKLING_DATA_DIR": data.path]
            let editor = app.textViews["editor"], check = app.switches["writing-check"]
            func open() {
                app.launch()
                app.buttons["tab-writing"].tap()
                let row = app.buttons["doc-A quiet desk"]
                XCTAssertTrue(row.waitForExistence(timeout: 10))
                row.tap()
                XCTAssertTrue(editor.waitForExistence(timeout: 10))
                sleep(1)
            }
            /// The switch as it was, pressed or left alone.
            func choose(press: Bool, _ name: String) -> String? {
                app.buttons["writing-appearance"].tap()
                XCTAssertTrue(app.buttons["typography"].waitForExistence(timeout: 5))
                for _ in 0..<5 where !check.exists || !check.isHittable { app.swipeUp() }
                XCTAssertTrue(check.isHittable)
                let was = check.value as? String
                if press { check.tap(); sleep(1); XCTAssertNotEqual(check.value as? String, was) }
                capture("check-\(name)-\(tone)")
                for _ in 0..<5 where check.exists { app.swipeDown(velocity: .fast); sleep(1) }
                XCTAssertFalse(check.exists)
                sleep(1)
                return was
            }
            open()
            let plain = pixels(app)
            capture("check-off-\(tone)")
            XCTAssertEqual(choose(press: true, "switch"), "0", "off until he turns it on")
            XCTAssertTrue(pixels(app) != plain)
            capture("check-on-\(tone)")

            // The sentence he is typing is left alone until he is in the next one.
            let end = editor.coordinate(withNormalizedOffset: .zero)
            let arrows = marginArrows(app)
            XCTAssertEqual(arrows.count, 2)
            end.withOffset(CGVector(dx: 300, dy: arrows[1] + 46 - editor.frame.minY)).tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            editor.typeText(" The letter was written in haste.")
            sleep(1)
            capture("check-typing-\(tone)")
            editor.typeText(" Then")
            sleep(1)
            capture("check-left-\(tone)")
            let written = body + " The letter was written in haste. Then"
            XCTAssertEqual(editor.value as? String, written)
            app.buttons["done-typing"].tap()
            sleep(2)
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), written)

            app.swipeDown()
            // Until the scroll bar has faded.
            sleep(3)
            let arrow = marginArrows(app)
            let marked = pixels(app)
            func fold(_ y: CGFloat) { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 8, dy: y)).tap(); sleep(1) }
            fold(arrow[0])
            capture("check-folded-\(tone)")
            XCTAssertLessThan(marginArrows(app)[1], arrow[1], "the section is folded")
            fold(marginArrows(app)[0])
            capture("check-opened-\(tone)")
            XCTAssertEqual(marginArrows(app), arrow, "a second tap opens it")
            XCTAssertTrue(pixels(app) == marked, "its marks come back with the section")

            XCTAssertEqual(choose(press: true, "switch-off"), "1")
            XCTAssertTrue(pixels(app) != marked)
            XCTAssertEqual(choose(press: true, "switch-again"), "0")
            app.terminate()
            open()
            XCTAssertEqual(editor.value as? String, written)
            capture("check-relaunched-\(tone)")
            XCTAssertEqual(choose(press: true, "switch-kept"), "1", "the choice is kept")
            app.terminate()
        }
    }

    /// The page between the bars, in grays, to tell whether anything on it has changed.
    @MainActor private func pixels(_ app: XCUIApplication) -> [UInt8] {
        let image = app.screenshot().image, scale = image.scale
        guard let cg = image.cgImage, let part = cg.cropping(to: CGRect(x: 0, y: 120 * scale, width: CGFloat(cg.width), height: CGFloat(cg.height) - 240 * scale)) else { return [] }
        var gray = [UInt8](repeating: 0, count: part.width * part.height)
        gray.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: part.width, height: part.height, bitsPerComponent: 8, bytesPerRow: part.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                .draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        }
        return gray
    }

    /// What leads to a note stays right under the last line that shows as its sections fold, and leaves an older version alone.
    @MainActor func testNoteLeadsUnderFolds() throws {
        continueAfterFailure = false
        let light = String(repeating: "The lamp stays off until dusk, and the window does the rest.\n\n", count: 12)
        let body = "# A quiet desk\n\nIt holds almost nothing.\n\n## Morning light\n\n\(light)## What stays\n\n\(light)A cup and a pencil."
        for tone in ["light", "dark"] {
            let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
            let writing = data.appending(path: "Writing")
            try FileManager.default.createDirectory(at: writing, withIntermediateDirectories: true)
            try body.write(to: writing.appending(path: "A quiet desk.md"), atomically: true, encoding: .utf8)
            try "# Letters\n\n## To Maya\n\n\(light)I am at [[A quiet desk]] again.\n\n\(light)".write(to: writing.appending(path: "Letters.md"), atomically: true, encoding: .utf8)
            let app = XCUIApplication()
            app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": tone, "INKLING_DEMO": "bundled", "INKLING_DATA_DIR": data.path]
            app.launch()
            app.buttons["tab-writing"].tap()
            let row = app.buttons["doc-A quiet desk"]
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            row.tap()
            let editor = app.textViews["editor"], outline = app.buttons["outline"], head = app.staticTexts["Linked from"], linked = app.buttons["linked-Letters"]
            func choose(_ name: String) {
                outline.tap()
                let item = app.buttons[name]
                XCTAssertTrue(item.waitForExistence(timeout: 5), name)
                item.tap()
                sleep(1)
            }
            XCTAssertTrue(head.waitForExistence(timeout: 10))
            sleep(1)
            let open = head.frame.minY
            XCTAssertGreaterThan(open, app.frame.height)
            XCTAssertFalse(app.buttons["retry-draft"].exists, "VoiceOver finds only what shows")
            choose("Fold All Sections")
            let arrows = marginArrows(app)
            XCTAssertEqual(arrows.count, 2)
            let folded = head.frame.minY
            XCTAssertTrue((60...110).contains(folded - arrows[1]), "right under the last heading: \(folded) \(arrows)")
            XCTAssertTrue(linked.isHittable)
            capture("leads-folded-\(tone)")

            // One section opens and moves it down, and folds and brings it back.
            let last = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 8, dy: arrows[1]))
            last.tap()
            sleep(1)
            XCTAssertGreaterThan(head.frame.minY, folded + 300)
            last.tap()
            sleep(1)
            XCTAssertEqual(head.frame.minY, folded, accuracy: 2)

            // A row opens its note at the place, and Back has this one folded as it was.
            linked.tap()
            XCTAssertTrue(app.staticTexts["Linked from"].waitForNonExistence(timeout: 5))
            sleep(1)
            XCTAssertTrue((editor.value as? String ?? "").contains("I am at"))
            capture("leads-folded-row-\(tone)")
            app.buttons["BackButton"].tap()
            XCTAssertTrue(linked.waitForExistence(timeout: 5))
            sleep(1)
            XCTAssertEqual(head.frame.minY, folded, accuracy: 2, "folded as it was left")
            choose("Open All Sections")
            XCTAssertEqual(head.frame.minY, open, accuracy: 2)

            // An older version covers the page and what leads to it.
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: marginArrows(app)[0])).tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            editor.typeText(" again")
            app.buttons["done-typing"].tap()
            sleep(1)
            choose("Fold All Sections")
            let before = head.frame.minY
            choose("Versions…")
            XCTAssertTrue(app.buttons["restore-version"].waitForExistence(timeout: 5))
            XCTAssertFalse(head.exists)
            XCTAssertFalse(linked.exists)
            capture("leads-version-\(tone)")
            app.buttons["close-versions"].tap()
            XCTAssertTrue(head.waitForExistence(timeout: 5))
            sleep(1)
            XCTAssertEqual(head.frame.minY, before, accuracy: 2)
            XCTAssertFalse(app.buttons["restore-version"].exists, "VoiceOver finds only what shows")
            app.terminate()
        }
    }

    /// Fills Up Next from the menus, listens with every page closed, and answers where to listen from.
    @MainActor func testListening() {
        for tone in ["light", "dark"] {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": tone, "INKLING_DEMO": "bundled",
                                     "INKLING_FIXTURES": ProcessInfo.processInfo.environment["INKLING_FIXTURES"] ?? "", "INKLING_DATA_DIR": NSTemporaryDirectory() + UUID().uuidString]
            app.launch()
            @MainActor func tap(_ button: XCUIElement, line: UInt = #line) {
                XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 10), "\(button)", line: line)
                button.tap()
            }
            @MainActor func shoot(_ name: String) { sleep(1); capture("listen-\(tone)-\(name)") }
            let walking = app.buttons["item-Walking"], emerson = app.buttons["item-Self-Reliance"], walden = app.buttons["item-Walden"]
            let strip = app.buttons["strip-open"], list = app.buttons["strip-queue"], back = app.buttons["BackButton"], close = app.buttons["close-voice-settings"]
            for row in [walking, emerson] {
                XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 20))
                row.press(forDuration: 0.9)
                if row == walking { shoot("menu") }
                tap(app.buttons["Add to Up Next"])
                sleep(1)
            }
            // A chapter, from the book's contents.
            tap(app.buttons["tab-library"])
            tap(walden)
            XCTAssertTrue(back.wait(for: \.isHittable, toEqual: true, timeout: 10))
            sleep(1)
            tap(app.buttons["contents"])
            let chapter = app.buttons["Economy"]
            XCTAssertTrue(chapter.wait(for: \.isHittable, toEqual: true, timeout: 5))
            sleep(1)
            chapter.press(forDuration: 0.9)
            shoot("chapter")
            tap(app.buttons["Add to Up Next"])
            sleep(1)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
            sleep(1)
            tap(back)
            tap(app.buttons["tab-inbox"])
            tap(app.buttons["filter"])
            tap(app.buttons["Up Next"])
            XCTAssertTrue(app.buttons["up-next-1"].waitForExistence(timeout: 5))
            shoot("queue")
            tap(app.buttons["up-next-more-1"])
            shoot("queue-menu")
            tap(app.buttons["Move to Top"])
            XCTAssertTrue(app.buttons["up-next-0"].wait(for: \.label, toEqual: "Self-Reliance", timeout: 5))
            // The strip shows what plays, and stays through the tabs and over another page.
            tap(app.buttons["up-next-0"])
            XCTAssertTrue(strip.wait(for: \.isHittable, toEqual: true, timeout: 10))
            shoot("strip")
            tap(app.buttons["tab-library"])
            tap(walden)
            XCTAssertTrue(back.wait(for: \.isHittable, toEqual: true, timeout: 10))
            shoot("other-page")
            XCTAssertTrue(strip.isHittable)
            tap(list)
            tap(app.buttons["sleep-timer"])
            shoot("sleep")
            tap(app.buttons["30 minutes"])
            shoot("playing")
            XCTAssertEqual(app.buttons["sleep-timer"].value as? String, "30 min left")
            tap(close)
            // Its own page has the page's controls instead.
            tap(strip)
            XCTAssertTrue(app.buttons["stop-listening"].wait(for: \.isHittable, toEqual: true, timeout: 10))
            shoot("page")
            XCTAssertFalse(strip.exists && strip.isHittable)
            // He stops here, reads on, and is asked when he listens again.
            tap(app.buttons["stop-listening"])
            for _ in 0..<8 { app.swipeUp(velocity: .fast) }
            sleep(1)
            let listen = app.buttons["listen"].firstMatch
            if !listen.isHittable { app.swipeDown() }
            tap(listen)
            XCTAssertTrue(app.buttons["listen-there"].waitForExistence(timeout: 5))
            shoot("where")
            tap(app.buttons["listen-there"])
            XCTAssertTrue(app.buttons["stop-listening"].wait(for: \.isHittable, toEqual: true, timeout: 10))
            shoot("there")
            app.terminate()
        }
    }

    /// The middle of each arrow in the page's left margin, from the top. Nothing else is drawn there.
    @MainActor private func marginArrows(_ app: XCUIApplication) -> [CGFloat] {
        let image = app.screenshot().image, scale = image.scale
        guard let cg = image.cgImage else { return [] }
        let strip = CGRect(x: 2 * scale, y: 110 * scale, width: 12 * scale, height: CGFloat(cg.height) - 210 * scale)
        guard let part = cg.cropping(to: strip) else { return [] }
        let (w, h) = (part.width, part.height)
        var gray = [UInt8](repeating: 0, count: w * h)
        gray.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                .draw(part, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        let paper = Int(gray[0])
        var found: [CGFloat] = [], first = -1, last = -1
        for y in 0..<h {
            if (0..<w).contains(where: { abs(Int(gray[y * w + $0]) - paper) > 24 }) { if first < 0 { first = y }; last = y }
            else if first >= 0, y - last > Int(4 * scale) { found.append(CGFloat(first + last) / 2 / scale + 110); first = -1 }
        }
        return found
    }

    /// Settings for listening, then a book played in full at no volume. A simulator never draws the
    /// player on its Lock Screen, for any app; its log shows what the system was told.
    @MainActor func testListeningOutside() {
        for tone in ["light", "dark"] {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_SILENT_SPEECH": "muted", "INKLING_APPEARANCE": tone, "INKLING_DEMO": "bundled",
                                     "INKLING_FIXTURES": ProcessInfo.processInfo.environment["INKLING_FIXTURES"] ?? "", "INKLING_DATA_DIR": NSTemporaryDirectory() + UUID().uuidString]
            app.launch()
            @MainActor func tap(_ button: XCUIElement, line: UInt = #line) {
                XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 10), "\(button)", line: line)
                button.tap()
            }
            @MainActor func shoot(_ name: String) { sleep(1); capture("outside-\(tone)-\(name)") }
            tap(app.buttons["open-profile"].firstMatch)
            let row = app.buttons["profile-listening"]
            XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 10))
            shoot("settings")
            row.tap()
            XCTAssertTrue(app.buttons["voice-skips"].wait(for: \.isHittable, toEqual: true, timeout: 5))
            shoot("voice")
            tap(app.buttons["voice-skips"])
            shoot("skips")
            tap(app.buttons["skip-back"])
            shoot("lengths")
            tap(app.buttons["10 seconds"])
            tap(app.buttons["voice-pauses"])
            tap(app.buttons["Shorter"])
            sleep(1)
            XCTAssertEqual(app.buttons["voice-pauses"].value as? String, "Shorter")
            XCTAssertEqual(app.buttons["skip-back"].value as? String, "10 seconds")
            shoot("chosen")
            tap(app.buttons["skip-back"])
            tap(app.buttons["15 seconds"])
            tap(app.buttons["voice-pauses"])
            tap(app.buttons["Natural"])
            tap(app.buttons["voice-back"])
            tap(app.buttons["close-voice-settings"])
            tap(app.buttons["BackButton"].firstMatch)
            tap(app.buttons["tab-library"])
            tap(app.buttons["item-Walden"])
            tap(app.buttons["listen"].firstMatch)
            XCTAssertTrue(app.buttons["stop-listening"].wait(for: \.isHittable, toEqual: true, timeout: 10))
            shoot("playing")
            app.terminate()
        }
    }

    /// A draft is read back, a tap into it pauses, and Play beside Done goes on from the words he typed.
    @MainActor func testListeningDraft() {
        for tone in ["light", "dark"] {
            let app = demo(tone)
            @MainActor func tap(_ button: XCUIElement, line: UInt = #line) {
                XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 10), "\(button)", line: line)
                button.tap()
            }
            @MainActor func shoot(_ name: String) { sleep(1); capture("draft-\(tone)-\(name)") }
            tap(app.buttons["tab-writing"])
            tap(app.buttons["doc-On Keeping a Quiet Desk"])
            let listen = app.buttons["listen"].firstMatch
            XCTAssertTrue(listen.wait(for: \.isHittable, toEqual: true, timeout: 10))
            shoot("page")
            listen.tap()
            tap(app.buttons["next-sentence"])
            tap(app.buttons["next-sentence"])
            shoot("playing")
            tap(app.buttons["voice-settings"].firstMatch)
            XCTAssertTrue(app.buttons["voice-skips"].wait(for: \.isHittable, toEqual: true, timeout: 5))
            shoot("voice")
            tap(app.buttons["close-voice-settings"])
            let editor = app.textViews["editor"]
            editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
            XCTAssertTrue(app.buttons["done-typing"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["pause-listening"].exists)
            XCTAssertTrue(app.buttons["resume-listening"].firstMatch.isHittable)
            editor.typeText("zz")
            shoot("typed")
            tap(app.buttons["resume-listening"].firstMatch)
            XCTAssertTrue(app.buttons["pause-listening"].wait(for: \.isHittable, toEqual: true, timeout: 5))
            shoot("again")
            tap(app.buttons["pause-listening"])
            shoot("paused")
            tap(app.buttons["stop-listening"])
            XCTAssertTrue(app.buttons["listen"].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 5))
            tap(app.buttons["listen"].firstMatch)
            tap(app.buttons["BackButton"].firstMatch)
            sleep(1)
            XCTAssertFalse(app.buttons["strip-pause"].exists)
            shoot("left")
            app.terminate()
        }
    }

    @MainActor func testPassageOpensAndReturns() {
        let app = demo()
        defer { app.terminate() }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'item-'")).allElementsBoundByIndex
        let first = rows.min { $0.frame.minY < $1.frame.minY }!
        XCTAssertNotEqual(first.identifier, "item-Walking")
        let passage = app.buttons[first.identifier]
        let place = passage.frame
        XCTAssertGreaterThan(place.height, 120)
        capture("passage-inbox")
        for turn in 1...2 {
            passage.tap()
            let back = app.buttons["BackButton"]
            XCTAssertTrue(back.wait(for: \.isHittable, toEqual: true, timeout: 5))
            sleep(1)
            XCTAssertTrue(app.buttons["listen"].isEnabled, "the page can be read aloud as soon as it is up")
            capture("passage-page-\(turn)")
            back.tap()
            XCTAssertTrue(back.waitForNonExistence(timeout: 5))
            XCTAssertTrue(passage.wait(for: \.isHittable, toEqual: true, timeout: 5))
            sleep(1)
            XCTAssertEqual(passage.frame.minY, place.minY, accuracy: 1)
            capture("passage-back-\(turn)")
        }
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

    /// Asks the whole library, reads what was sent, and lets Ask into his drafts.
    @MainActor func testAskTheLibrary() {
        continueAfterFailure = false
        let app = demo(ProcessInfo.processInfo.environment["INKLING_APPEARANCE"] ?? "light")
        defer { app.terminate() }
        let field = app.descendants(matching: .any).matching(identifier: "ask-field").firstMatch
        let inbox = app.buttons["tab-inbox"]
        @MainActor func ask(_ question: String) {
            XCTAssertTrue(inbox.wait(for: \.isHittable, toEqual: true, timeout: 10))
            inbox.press(forDuration: 1.5)
            app.buttons["Ask"].tap()
            XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5))
            field.tap()
            field.typeText(question)
            app.buttons["ask-send"].tap()
        }
        // The index is made in the seconds after the library is here.
        sleep(8)
        ask("What do my books say about solitude in the woods?")
        let sent = app.buttons["ask-sent-0"]
        XCTAssertTrue(sent.waitForExistence(timeout: 20))
        sleep(2)
        capture("ask-library")
        XCTAssertTrue(app.buttons["citation-1"].exists)
        XCTAssertFalse(app.buttons["citation-3"].exists)
        sent.tap()
        XCTAssertTrue(app.buttons["citation-3"].waitForExistence(timeout: 5))
        sleep(1)
        capture("ask-sent")
        // It opens at its start, under the line that was tapped.
        XCTAssertTrue(sent.isHittable && app.buttons["citation-3"].isHittable && app.buttons["citation-4"].isHittable)
        app.buttons["ask-close"].tap()
        XCTAssertTrue(inbox.wait(for: \.isHittable, toEqual: true, timeout: 5))
        app.navigationBars.buttons["open-profile"].tap()
        let provider = app.buttons["profile-provider"]
        XCTAssertTrue(provider.wait(for: \.isHittable, toEqual: true, timeout: 5))
        provider.tap()
        let writing = app.switches["ask-writing"]
        XCTAssertTrue(writing.waitForExistence(timeout: 5))
        XCTAssertEqual(writing.value as? String, "0")
        writing.tap()
        sleep(1)
        XCTAssertEqual(writing.value as? String, "1")
        sleep(1)
        capture("ask-writing")
    }

    /// Every word that was sent can be read, and what an answer cites opens at the very highlight or line.
    @MainActor func testWhatAnAnswerCites() throws {
        continueAfterFailure = false
        let moon = "The moon pulls the estuary twice a day."
        // The same words were highlighted twice, far apart. His own comment stays behind.
        var marks: [[String: Any]] = (0..<40).map { ["id": "s\($0)", "text": "Highlight \($0) is about sandbanks, channels and the buoys that mark them, and it goes on for a line or two."] }
        marks.insert(["id": "again", "text": moon], at: 3)
        marks.append(["id": "last", "text": moon, "note": "Private thought"])
        let none: [String: Any] = [:]
        let catalog: [String: Any] = ["connections": [], "destinations": none, "channels": none, "references": none, "defaults": none,
                                      "notebooks": ["ask-kindle": ["id": "ask-kindle", "title": "On Tides", "marks": marks]]]
        let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
        try FileManager.default.createDirectory(at: data.appending(path: "documents"), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: catalog).write(to: data.appending(path: "sources.json"))
        let rows = String(repeating: String(repeating: "Rows of beans and a line for each bed, turned twice before the frost. ", count: 6) + "\n\n", count: 30)
        try "Beds\n\n\(rows)The vermilion trellis wants rope and patience.\n".write(to: data.appending(path: "documents/beds.md"), atomically: true, encoding: .utf8)
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": ProcessInfo.processInfo.environment["INKLING_APPEARANCE"] ?? "light",
                                 "INKLING_DEMO": "bundled", "INKLING_DATA_DIR": data.path]
        app.launch()
        defer { app.terminate() }
        let field = app.descendants(matching: .any).matching(identifier: "ask-field").firstMatch
        let inbox = app.buttons["tab-inbox"]
        @MainActor func open() {
            XCTAssertTrue(inbox.wait(for: \.isHittable, toEqual: true, timeout: 20))
            inbox.press(forDuration: 1.5)
            app.buttons["Ask"].tap()
            XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }
        @MainActor func ask(_ question: String) {
            open()
            field.tap()
            field.typeText(question)
            app.buttons["ask-send"].tap()
        }
        XCTAssertTrue(app.buttons["item-Walking"].waitForExistence(timeout: 20))
        sleep(8)
        ask("What pulls the estuary?")
        XCTAssertTrue(app.buttons["citation-2"].waitForExistence(timeout: 20))
        sleep(2)
        var cards: [String: Int] = [:]
        for n in 1...2 {
            let card = app.buttons["citation-\(n)"], more = app.buttons["citation-whole-\(n)"]
            XCTAssertTrue(card.label.hasSuffix("…"), card.label)
            more.tap()
            XCTAssertTrue(more.wait(for: \.label, toEqual: "Show less", timeout: 5))
            XCTAssertTrue(card.label.contains(moon) && !card.label.contains("Private") && !card.label.hasSuffix("…"), card.label)
            cards[card.label.contains("Highlight 39 is") ? "last" : "again"] = n
            sleep(1)
            if n == 1 { capture("ask-whole") }
            more.tap()
            XCTAssertTrue(more.wait(for: \.label, toEqual: "Show the whole passage", timeout: 5))
        }
        // Each opens at its own of the two, not at the first that reads the same.
        for (which, name) in ["last", "again"].enumerated() {
            if which > 0 { open() }
            let card = app.buttons["citation-\(try XCTUnwrap(cards[name]))"]
            XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 5))
            sleep(1)
            card.tap()
            let said = app.textViews.matching(NSPredicate(format: "label == %@", moon))
            XCTAssertTrue(said.element(boundBy: 1).waitForExistence(timeout: 10))
            sleep(2)
            capture("ask-highlight-\(name)")
            let window = app.windows.firstMatch.frame
            let seen = (0..<2).map { window.contains(said.element(boundBy: $0).frame) && said.element(boundBy: $0).isHittable }
            XCTAssertEqual(seen, name == "last" ? [false, true] : [true, false])
            app.buttons["BackButton"].firstMatch.tap()
            sleep(1)
        }
        app.navigationBars.buttons["open-profile"].tap()
        let provider = app.buttons["profile-provider"]
        XCTAssertTrue(provider.wait(for: \.isHittable, toEqual: true, timeout: 5))
        provider.tap()
        let writing = app.switches["ask-writing"]
        XCTAssertTrue(writing.waitForExistence(timeout: 5))
        writing.tap()
        sleep(1)
        XCTAssertEqual(writing.value as? String, "1")
        for _ in 0..<2 { app.buttons["BackButton"].firstMatch.tap(); sleep(1) }
        ask("What does the vermilion trellis want?")
        let draft = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'citation-' AND label CONTAINS 'Beds · Your note'")).firstMatch
        XCTAssertTrue(draft.wait(for: \.isHittable, toEqual: true, timeout: 20))
        sleep(2)
        draft.tap()
        sleep(3)
        capture("ask-draft")
        // The passage is taller than the screen. The line he asked about is the one that shows.
        XCTAssertTrue(try onScreen().contains("trellis"))
        // The notebook comes back the other way round, without one of the two. The other opens where it is now,
        // and the one that is gone doesn't pass for it.
        app.terminate()
        let fewer = Array(marks.reversed().filter { $0["id"] as? String != "again" })
        var next = catalog
        next["notebooks"] = ["ask-kindle": ["id": "ask-kindle", "title": "On Tides", "marks": fewer] as [String: Any]]
        try JSONSerialization.data(withJSONObject: next).write(to: data.appending(path: "sources.json"))
        app.launch()
        XCTAssertTrue(app.buttons["item-Walking"].waitForExistence(timeout: 20))
        let turns = app.descendants(matching: .any).matching(identifier: "ask-turn")
        for name in ["again", "last"] {
            if name == "again" { open() }
            let card = turns.element(boundBy: 0).buttons["citation-\(try XCTUnwrap(cards[name]))"]
            XCTAssertTrue(card.waitForExistence(timeout: 5))
            for _ in 0..<4 where !card.isHittable { turns.firstMatch.swipeDown() }
            card.tap()
            sleep(2)
            capture("ask-changed-\(name)")
            if name == "again" {
                XCTAssertTrue(field.exists, "Ask stays open")
                XCTAssertTrue(try onScreen().contains("no longer in the library"))
            } else {
                XCTAssertTrue(try onScreen().contains("The moon pulls the estuary"))
            }
        }
    }

    /// The words that can be read on the page, above the tab bar.
    @MainActor func onScreen() throws -> String {
        let request = VNRecognizeTextRequest()
        try VNImageRequestHandler(cgImage: XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)).perform([request])
        return (request.results ?? []).filter { $0.boundingBox.minY > 0.12 }.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// Two questions bring the same passage of a note, for words at its two ends. Each card opens at its own, also after a relaunch.
    @MainActor func testTheSamePassageForTwoQuestions() throws {
        continueAfterFailure = false
        let data = URL(fileURLWithPath: NSTemporaryDirectory() + UUID().uuidString)
        try FileManager.default.createDirectory(at: data.appending(path: "documents"), withIntermediateDirectories: true)
        let rows = String(repeating: String(repeating: "Rows of beans and a line for each bed, turned twice before the frost. ", count: 12) + "\n\n", count: 12)
        let ends = "Cinnabar pots stand by the door. " + String(repeating: "They are filled in spring and emptied when the leaves have gone. ", count: 12) + "Heliotrope closes the row."
        try "Pots\n\n\(rows)\(ends)\n\n\(rows)".write(to: data.appending(path: "documents/pots.md"), atomically: true, encoding: .utf8)
        try #"{"provider":"Claude","ask_writing":true}"#.write(to: data.appending(path: "settings.json"), atomically: true, encoding: .utf8)
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_FAKE_AI": "1", "INKLING_SNAPSHOTS": "YES", "INKLING_APPEARANCE": ProcessInfo.processInfo.environment["INKLING_APPEARANCE"] ?? "light",
                                 "INKLING_DEMO": "bundled", "INKLING_DATA_DIR": data.path]
        app.launch()
        defer { app.terminate() }
        let field = app.descendants(matching: .any).matching(identifier: "ask-field").firstMatch
        let inbox = app.buttons["tab-inbox"]
        let turns = app.descendants(matching: .any).matching(identifier: "ask-turn")
        @MainActor func open() {
            XCTAssertTrue(inbox.wait(for: \.isHittable, toEqual: true, timeout: 20))
            inbox.press(forDuration: 1.5)
            app.buttons["Ask"].tap()
            XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }
        @MainActor func check(_ turn: Int, _ word: String, not other: String, _ shot: String) throws {
            open()
            let card = turns.element(boundBy: turn).buttons["citation-1"]
            XCTAssertTrue(card.waitForExistence(timeout: 5))
            for _ in 0..<4 where !card.isHittable { turns.firstMatch.swipeDown() }
            card.tap()
            sleep(3)
            capture(shot)
            let seen = try onScreen()
            XCTAssertTrue(seen.contains(word), seen)
            XCTAssertFalse(seen.contains(other), seen)
            app.buttons["BackButton"].firstMatch.tap()
            sleep(1)
            inbox.tap()
            sleep(1)
        }
        XCTAssertTrue(app.buttons["item-Walking"].waitForExistence(timeout: 20))
        sleep(8)
        for (n, word) in ["cinnabar", "heliotrope"].enumerated() {
            open()
            field.tap()
            field.typeText("Where is the \(word)?")
            app.buttons["ask-send"].tap()
            XCTAssertTrue(turns.element(boundBy: n).buttons["citation-1"].waitForExistence(timeout: 20))
            sleep(2)
            app.buttons["ask-close"].tap()
        }
        try check(0, "Cinnabar", not: "Heliotrope", "ask-first-card")
        try check(1, "Heliotrope", not: "Cinnabar", "ask-second-card")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["item-Walking"].waitForExistence(timeout: 20))
        sleep(2)
        try check(0, "Cinnabar", not: "Heliotrope", "ask-first-card-again")
        try check(1, "Heliotrope", not: "Cinnabar", "ask-second-card-again")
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
            let density = app.buttons["list-density"]
            tap(density)
            tap(app.buttons["Comfortable"])
            sleep(1)
            XCTAssertEqual(density.value as? String, "Comfortable")
            shoot("reading-settings")
            tap(back)
            tap(dock.buttons["Inbox"])
            shoot("inbox-comfortable")
            tap(openProfile)
            tap(app.buttons["profile-appearance"])
            tap(density)
            tap(app.buttons["Compact"])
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
