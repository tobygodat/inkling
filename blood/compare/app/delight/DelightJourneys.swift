import InklingCore
import XCTest

/// Films the fixed 18-clip delight suite on one prepared dataset for Blood or Swift.
extension PhoneSnapshots {
    private static let fixedClips = [
        "tab-taps",
        "dock-scrub",
        "filter-jump-drag",
        "list-scroll",
        "row-swipe",
        "open-and-back",
        "reverse-back-swipe",
        "reader-scroll-bars",
        "contents-chapter",
        "appearance-tone-size",
        "reading-details",
        "ask-flow",
        "tab-away-reader",
        "profile-and-back",
        "activity-chart-scrub",
        "write-review",
        "listen",
        "voice-sheet",
    ]

    @MainActor func testFilmDelight() throws {
        let env = ProcessInfo.processInfo.environment
        guard let base = env["INKLING_SNAP_DATA"], let ctrl = env["INKLING_DELIGHT_CTRL"] else {
            throw XCTSkip("blood/compare/app/delight/film.sh sets INKLING_SNAP_DATA and INKLING_DELIGHT_CTRL")
        }
        let wanted: Set<String> = {
            guard let raw = env["INKLING_DELIGHT_CLIPS"], !raw.isEmpty else { return Set(Self.fixedClips) }
            return Set(raw.split(separator: ",").map(String.init))
        }()

        let dataDir = "\(base)/data"
        try prepareDatasetOnce(at: dataDir)
        try seedDrafts(at: dataDir, wanted: wanted)
        let touring = wanted.contains { $0.hasPrefix("tour") }
        if touring { try seedTour(at: dataDir) }

        let app = launchJudge(data: dataDir)
        defer { app.terminate() }

        let walking = row(app, "Walking")
        XCTAssertTrue(walking.waitForExistence(timeout: 25), "Inbox loaded with demo items")
        let tabs = app.otherElements["tab-bar"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 5), "tab bar visible")
        usleep(400_000)

        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func pt(_ p: CGPoint) -> XCUICoordinate {
            sb.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y))
        }
        func norm(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            sb.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        func spot(_ el: XCUIElement) -> XCUICoordinate {
            let f = el.frame
            return pt(CGPoint(x: f.midX, y: f.midY))
        }

        let tabInbox = spot(tabs.buttons["Inbox"])
        let tabLibrary = spot(tabs.buttons["Library"])
        let tabWriting = spot(tabs.buttons["Writing"])

        var seq = 0
        func send(_ verb: String, _ name: String) throws {
            seq += 1
            let reqTmp = URL(filePath: "\(ctrl)/req.tmp")
            let req = URL(filePath: "\(ctrl)/req")
            let ack = URL(filePath: "\(ctrl)/ack")
            try? FileManager.default.removeItem(at: ack)
            try Data("\(seq) \(verb) \(name)\n".utf8).write(to: reqTmp)
            try FileManager.default.moveItem(at: reqTmp, to: req)
            let deadline = Date().addingTimeInterval(25)
            while Date() < deadline {
                if let text = try? String(contentsOf: ack, encoding: .utf8), text.hasPrefix("\(seq) ") {
                    try? FileManager.default.removeItem(at: ack)
                    return
                }
                usleep(15_000)
            }
            XCTFail("Recorder timed out on \(verb) \(name)")
        }

        func film(_ name: String, _ move: () throws -> Void) throws {
            guard wanted.contains(name) else { return }
            usleep(300_000)
            try send("START", name)
            usleep(250_000)
            try move()
            usleep(550_000)
            try send("STOP", name)
        }

        func ensureInboxTop() {
            if !app.navigationBars["Inbox"].exists {
                tabInbox.tap()
                XCTAssertTrue(app.navigationBars["Inbox"].waitForExistence(timeout: 5))
                usleep(350_000)
            }
            if !walking.isHittable {
                for _ in 0..<4 {
                    norm(0.5, 0.30).press(forDuration: 0.01, thenDragTo: norm(0.5, 0.85), withVelocity: .fast, thenHoldForDuration: 0)
                    usleep(350_000)
                    if walking.isHittable { break }
                }
            }
        }

        // Only when named: a still of every screen.
        if wanted.contains("keys"), let out = env["INKLING_DELIGHT_TOUR"] {
            try keys(app, into: URL(filePath: out))
        }
        if touring, let out = env["INKLING_DELIGHT_TOUR"] {
            try tour(app, wanted: wanted, into: URL(filePath: out))
            return
        }

        // 1. Tab taps with a second tap midway.
        try film("tab-taps") {
            tabLibrary.tap()
            usleep(115_000)
            tabWriting.tap()
            usleep(115_000)
            tabInbox.tap()
            usleep(115_000)
            tabLibrary.tap()
            usleep(450_000)
        }
        if wanted.contains("tab-taps") {
            tabInbox.tap()
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }

        // 2. Dock scrub across tabs and back.
        try film("dock-scrub") {
            tabInbox.press(forDuration: 0.05, thenDragTo: tabWriting, withVelocity: 180, thenHoldForDuration: 0.15)
            usleep(450_000)
            tabWriting.press(forDuration: 0.05, thenDragTo: tabInbox, withVelocity: 180, thenHoldForDuration: 0.15)
            usleep(350_000)
        }
        ensureInboxTop()

        let filterMenu = !app.buttons["inbox-filter-all"].exists
        func pick(_ name: String) {
            app.buttons["filter"].tap()
            app.buttons[name].firstMatch.tap()
        }
        if wanted.contains("filter-jump-drag") && filterMenu {
            try film("filter-jump-drag") {
                pick("Newsletters")
                pick("Saved")
                app.buttons["clear-list-filter"].tap()
            }
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        } else if wanted.contains("filter-jump-drag") {
            let fAll = spot(app.buttons["inbox-filter-all"])
            let fSaved = spot(app.buttons["inbox-filter-saved"])
            let fNews = spot(app.buttons["inbox-filter-newsletters"])
            try film("filter-jump-drag") {
                fNews.tap()
                usleep(550_000)
                fNews.press(forDuration: 0.05, thenDragTo: fSaved, withVelocity: 200, thenHoldForDuration: 0.12)
                usleep(550_000)
                fAll.tap()
                usleep(350_000)
            }
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }

        // 4. List scroll.
        if wanted.contains("list-scroll") {
            try film("list-scroll") {
                norm(0.5, 0.72).press(forDuration: 0.01, thenDragTo: norm(0.5, 0.25), withVelocity: .fast, thenHoldForDuration: 0)
                usleep(650_000)
                norm(0.5, 0.72).press(forDuration: 0.01, thenDragTo: norm(0.5, 0.25), withVelocity: .fast, thenHoldForDuration: 0)
                usleep(650_000)
                norm(0.5, 0.30).press(forDuration: 0.01, thenDragTo: norm(0.5, 0.80), withVelocity: .fast, thenHoldForDuration: 0)
                usleep(450_000)
            }
            ensureInboxTop()
        }

        // 5. Row swipe.
        if wanted.contains("row-swipe") {
            let f = walking.frame
            let right = pt(CGPoint(x: f.minX + f.width * 0.88, y: f.midY))
            let left = pt(CGPoint(x: f.minX + f.width * 0.45, y: f.midY))
            try film("row-swipe") {
                right.press(forDuration: 0.05, thenDragTo: left, withVelocity: 260, thenHoldForDuration: 0.05)
                usleep(550_000)
                left.press(forDuration: 0.05, thenDragTo: right, withVelocity: 260, thenHoldForDuration: 0.05)
                usleep(350_000)
            }
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }

        // Extra clips, filmed only when named: the ways a hand changes its mind.
        if wanted.contains("row-swipe-ways") {
            let f = walking.frame
            func at(_ x: CGFloat) -> XCUICoordinate { pt(CGPoint(x: f.minX + f.width * x, y: f.midY)) }
            try film("row-swipe-ways") {
                at(0.88).press(forDuration: 0.05, thenDragTo: at(0.74), withVelocity: 260, thenHoldForDuration: 0.05)
                usleep(450_000)
                at(0.88).press(forDuration: 0.05, thenDragTo: at(0.60), withVelocity: .fast, thenHoldForDuration: 0)
                usleep(450_000)
                norm(0.5, 0.60).press(forDuration: 0.01, thenDragTo: norm(0.5, 0.50), withVelocity: 260, thenHoldForDuration: 0.05)
                usleep(500_000)
            }
            ensureInboxTop()
        }
        if wanted.contains("row-archive") {
            let f = row(app, "Self-Reliance").frame
            func at(_ x: CGFloat) -> XCUICoordinate { pt(CGPoint(x: f.minX + f.width * x, y: f.midY)) }
            try film("row-archive") {
                at(0.92).press(forDuration: 0.05, thenDragTo: at(0.08), withVelocity: 500, thenHoldForDuration: 0.05)
                usleep(1_000_000)
                if app.buttons["undo-archive"].exists { spot(app.buttons["undo-archive"]).tap() }
                usleep(700_000)
            }
        }
        if wanted.contains("row-press") {
            let at = spot(walking)
            try film("row-press") {
                at.press(forDuration: 0.35, thenDragTo: at.withOffset(CGVector(dx: 0, dy: 160)), withVelocity: 300, thenHoldForDuration: 0.05)
                usleep(500_000)
            }
            ensureInboxTop()
        }
        if wanted.contains("filter-double-tap") && filterMenu {
            try film("filter-double-tap") {
                pick("In progress")
                app.buttons["clear-list-filter"].doubleTap()
            }
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        } else if wanted.contains("filter-double-tap") {
            let all = spot(app.buttons["inbox-filter-all"])
            let progress = spot(app.buttons["inbox-filter-progress"])
            let saved = spot(app.buttons["inbox-filter-saved"])
            try film("filter-double-tap") {
                progress.tap()
                saved.tap()
                usleep(700_000)
                progress.tap()
                saved.tap()
                all.tap()
                usleep(600_000)
            }
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }
        // Taps and swipes sent faster than XCTest waits, each while the last is still moving.
        if wanted.contains("filter-rapid") && filterMenu {
            try film("filter-rapid") {
                for name in ["In progress", "Saved", "Feeds", "All"] { pick(name) }
            }
        } else if wanted.contains("filter-rapid") {
            func at(_ name: String) -> CGPoint { let f = app.buttons["inbox-filter-\(name)"].frame; return CGPoint(x: f.midX, y: f.midY) }
            let all = at("all"), progress = at("progress"), saved = at("saved"), feeds = at("feeds")
            try film("filter-rapid") {
                Finger.taps([progress, saved, feeds, all], apart: 0.09, in: self)
                usleep(700_000)
                Finger.send([.drag([(all, 0), (all, 0.06), (feeds, 0.40), (progress, 0.70), (progress, 0.75)])], in: self)
                usleep(700_000)
                Finger.send([.tap(all, at: 0)], in: self)
                usleep(500_000)
            }
        }
        if wanted.contains("library-filter") {
            tabLibrary.tap()
            usleep(600_000)
            let words = filterMenu ? [] : ["reading", "finished", "archived", "all"].map { spot(app.buttons["library-filter-\($0)"]) }
            try film("library-filter") {
                if filterMenu { for name in ["Reading", "Finished", "Archived", "All"] { pick(name) } }
                for word in words { word.tap(); usleep(350_000) }
            }
            tabInbox.tap()
            usleep(500_000)
        }
        // A second row pulled while the first is still going, then Undo.
        if wanted.contains("row-archive-two") {
            let a = row(app, "Self-Reliance").frame, b = walking.frame
            func swipe(_ f: CGRect, y: CGFloat) -> Finger {
                func at(_ x: CGFloat) -> CGPoint { CGPoint(x: f.minX + f.width * x, y: y) }
                return .drag([(at(0.94), 0), (at(0.94), 0.05), (at(0.06), 0.25), (at(0.06), 0.35)])
            }
            try film("row-archive-two") {
                Finger.send([swipe(a, y: a.midY)], in: self)
                usleep(120_000)
                Finger.send([swipe(b, y: b.midY)], in: self)
                usleep(1_100_000)
                if app.buttons["undo-archive"].exists { spot(app.buttons["undo-archive"]).tap() }
                usleep(700_000)
            }
            ensureInboxTop()
        }
        // Down the list, where the rows above must stay where they are.
        if wanted.contains("row-archive-below") {
            for _ in 0..<2 { norm(0.5, 0.75).press(forDuration: 0.01, thenDragTo: norm(0.5, 0.35), withVelocity: 600, thenHoldForDuration: 0.1); usleep(300_000) }
            func at(_ x: CGFloat) -> CGPoint { CGPoint(x: app.frame.width * x, y: app.frame.height * 0.5) }
            try film("row-archive-below") {
                Finger.send([.drag([(at(0.94), 0), (at(0.94), 0.05), (at(0.06), 0.3), (at(0.06), 0.33)])], in: self)
                usleep(1_100_000)
                if app.buttons["undo-archive"].exists { spot(app.buttons["undo-archive"]).tap() }
                usleep(700_000)
            }
            ensureInboxTop()
        }
        if wanted.contains("row-menu") {
            let at = spot(walking)
            try film("row-menu") {
                at.press(forDuration: 0.8)
                usleep(700_000)
                norm(0.5, 0.93).tap()
                usleep(700_000)
                at.press(forDuration: 0.8)
                usleep(500_000)
                app.buttons["Archive"].firstMatch.tap()
                usleep(1_100_000)
                if app.buttons["undo-archive"].exists { spot(app.buttons["undo-archive"]).tap() }
                usleep(700_000)
            }
            ensureInboxTop()
        }
        if wanted.contains("row-restore") {
            let at = spot(walking)
            try film("row-restore") {
                at.press(forDuration: 0.8)
                usleep(500_000)
                app.buttons["Restore images and notes"].firstMatch.tap()
                usleep(2_500_000)
            }
            if app.alerts.buttons["OK"].exists { app.alerts.buttons["OK"].tap() }
            ensureInboxTop()
        }
        if wanted.contains("search-type") {
            let find = spot(app.buttons["list-search"].firstMatch)
            try film("search-type") {
                find.tap()
                usleep(700_000)
                for letter in ["w", "a", "l", "z"] { app.typeText(letter); usleep(200_000) }
                usleep(400_000)
                app.typeText(XCUIKeyboardKey.delete.rawValue)
                usleep(400_000)
                spot(app.buttons["close-search"]).tap()
                usleep(800_000)
            }
        }
        if wanted.contains("search-rapid") {
            let find = app.buttons["list-search"].firstMatch.frame
            try film("search-rapid") {
                let at = CGPoint(x: find.midX, y: find.midY)
                Finger.send([.tap(at, at: 0)], in: self)
                usleep(150_000)
                let close = app.buttons["close-search"].frame
                Finger.send([.tap(CGPoint(x: close.midX, y: close.midY), at: 0)], in: self)
                usleep(900_000)
            }
        }
        if wanted.contains("list-pull") {
            try film("list-pull") {
                norm(0.5, 0.30).press(forDuration: 0.05, thenDragTo: norm(0.5, 0.62), withVelocity: 700, thenHoldForDuration: 0.1)
                usleep(1_500_000)
            }
        }
        if wanted.contains("search-options") {
            let find = spot(app.buttons["list-search"].firstMatch)
            let narrow = spot(app.buttons["filter"].firstMatch)
            try film("search-options") {
                find.tap()
                usleep(900_000)
                spot(app.buttons["close-search"]).tap()
                usleep(800_000)
                narrow.tap()
                if filterMenu { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'More Filters'")).firstMatch.tap() }
                usleep(600_000)
                norm(0.5, 0.3).tap()
                usleep(600_000)
            }
        }
        if wanted.contains("open-interrupted") {
            let at = spot(walking)
            try film("open-interrupted") {
                at.tap()
                norm(0.10, 0.55).press(forDuration: 0, thenDragTo: norm(0.55, 0.55), withVelocity: 700, thenHoldForDuration: 0.05)
                usleep(700_000)
            }
            if !walking.isHittable { app.navigationBars.buttons.element(boundBy: 0).tap() }
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }
        // Titles that wrap in the row and on the page. film.sh lengthens them for this clip.
        if wanted.contains("open-long") {
            func starting(_ title: String) -> XCUICoordinate {
                spot(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "item-\(title)")).firstMatch)
            }
            let two = starting("An Apology for Idlers and"), four = starting("Self-Reliance, and")
            try film("open-long") {
                for at in [two, four] {
                    at.tap()
                    XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 10))
                    usleep(600_000)
                    spot(app.navigationBars.buttons.element(boundBy: 0)).tap()
                    usleep(700_000)
                }
            }
        }
        // A page caught while it is still coming, and Back pressed twice.
        if wanted.contains("open-caught") {
            let at = CGPoint(x: walking.frame.midX, y: walking.frame.midY), size = app.frame.size
            func on(_ x: CGFloat) -> CGPoint { CGPoint(x: size.width * x, y: size.height * 0.55) }
            try film("open-caught") {
                for wait in [0.02, 0.12] {
                    Finger.taps([at], apart: wait, in: self)
                    Finger.send([.drag([(on(0.1), 0), (on(0.1), 0.05), (on(0.6), 0.35), (on(0.62), 0.6)])], in: self)
                    usleep(900_000)
                    if app.buttons["appearance"].isHittable { app.navigationBars.buttons.element(boundBy: 0).tap(); usleep(700_000) }
                }
            }
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }
        if wanted.contains("back-twice") {
            walking.tap()
            XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 10))
            usleep(500_000)
            let f = app.navigationBars.buttons.element(boundBy: 0).frame
            let back = CGPoint(x: f.midX, y: f.midY)
            try film("back-twice") {
                Finger.taps([back, back], apart: 0.05, in: self)
                usleep(900_000)
            }
            if app.navigationBars["Profile"].exists { app.navigationBars.buttons.element(boundBy: 0).tap() }
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }
        // The other rows that swipe: Library both ways, Archive, and a draft.
        func across(_ el: XCUIElement) -> (CGFloat) -> XCUICoordinate {
            let f = el.frame
            return { pt(CGPoint(x: f.minX + f.width * $0, y: f.midY)) }
        }
        if wanted.contains("library-swipe") {
            tabLibrary.tap()
            usleep(600_000)
            let at = across(row(app, "Walden"))
            try film("library-swipe") {
                at(0.12).press(forDuration: 0.05, thenDragTo: at(0.24), withVelocity: 260, thenHoldForDuration: 0.05)
                usleep(450_000)
                at(0.12).press(forDuration: 0.05, thenDragTo: at(0.95), withVelocity: 500, thenHoldForDuration: 0.15)
                usleep(600_000)
                spot(app.buttons["Mark as Finished"]).tap()
                usleep(900_000)
            }
            tabInbox.tap()
            usleep(500_000)
        }
        if wanted.contains("archive-swipe") {
            app.navigationBars.buttons["open-profile"].tap()
            XCTAssertTrue(app.buttons["profile-archive"].wait(for: \.isHittable, toEqual: true, timeout: 5))
            app.buttons["profile-archive"].tap()
            let resistance = row(app, "Resistance to Civil Government")
            XCTAssertTrue(resistance.wait(for: \.isHittable, toEqual: true, timeout: 5))
            usleep(600_000)
            let at = across(resistance)
            try film("archive-swipe") {
                at(0.92).press(forDuration: 0.05, thenDragTo: at(0.55), withVelocity: 400, thenHoldForDuration: 0.05)
                usleep(600_000)
                at(0.4).press(forDuration: 0.05, thenDragTo: at(0.8), withVelocity: 400, thenHoldForDuration: 0.05)
                usleep(600_000)
                at(0.92).press(forDuration: 0.05, thenDragTo: at(0.08), withVelocity: 500, thenHoldForDuration: 0.05)
                usleep(1_200_000)
            }
            for _ in 0..<2 { app.navigationBars.buttons.element(boundBy: 0).tap(); usleep(700_000) }
        }
        if wanted.contains("draft-swipe") {
            tabWriting.tap()
            usleep(700_000)
            let at = across(app.buttons["doc-Field Notes from the Coast"].firstMatch)
            try film("draft-swipe") {
                at(0.92).press(forDuration: 0.05, thenDragTo: at(0.82), withVelocity: 260, thenHoldForDuration: 0.05)
                usleep(500_000)
                at(0.92).press(forDuration: 0.05, thenDragTo: at(0.08), withVelocity: 500, thenHoldForDuration: 0.05)
                usleep(1_200_000)
                if app.buttons["undo-delete-doc"].exists { spot(app.buttons["undo-delete-doc"]).tap() }
                usleep(900_000)
            }
            tabInbox.tap()
            usleep(500_000)
        }
        if wanted.contains("book-and-back") {
            tabLibrary.tap()
            usleep(600_000)
            let book = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'item-'")).firstMatch
            let at = spot(book)
            try film("book-and-back") {
                at.tap()
                XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 10))
                usleep(600_000)
                spot(app.navigationBars.buttons.element(boundBy: 0)).tap()
                usleep(700_000)
            }
            tabInbox.tap()
            usleep(500_000)
        }

        // A title lands on a headline of another size, and on one that wraps.
        if wanted.contains("open-larger") {
            func size(_ name: String) {
                walking.tap()
                XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 10))
                app.buttons["appearance"].tap()
                XCTAssertTrue(app.buttons[name].wait(for: \.isHittable, toEqual: true, timeout: 5))
                for _ in 0..<5 { app.buttons[name].tap() }
                norm(0.5, 0.14).tap()
                XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 5))
                app.navigationBars.buttons.element(boundBy: 0).tap()
                XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
            }
            size("Increase Size")
            let one = spot(walking), two = spot(row(app, "An Apology for Idlers"))
            try film("open-larger") {
                for at in [one, two] {
                    at.tap()
                    XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 10))
                    usleep(600_000)
                    spot(app.navigationBars.buttons.element(boundBy: 0)).tap()
                    usleep(700_000)
                }
            }
            size("Decrease Size")
        }

        // 6. Open an article and go back.
        if wanted.contains("open-and-back") {
            let walkPt = spot(walking)
            try film("open-and-back") {
                walkPt.tap()
                XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 10))
                usleep(550_000)
                let backPt = spot(app.navigationBars.buttons.element(boundBy: 0))
                usleep(150_000)
                backPt.tap()
                usleep(450_000)
            }
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }

        // 7. Reverse a back swipe midway (then finish going back).
        if wanted.contains("reverse-back-swipe") {
            walking.tap()
            XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 10))
            usleep(400_000)
            norm(0.5, 0.72).press(forDuration: 0.05, thenDragTo: norm(0.5, 0.40), withVelocity: .slow, thenHoldForDuration: 0.15)
            usleep(500_000)
            try film("reverse-back-swipe") {
                norm(0.03, 0.55).press(forDuration: 0.05, thenDragTo: norm(0.36, 0.55), withVelocity: 360, thenHoldForDuration: 0.12)
                usleep(750_000)
                norm(0.03, 0.55).press(forDuration: 0.05, thenDragTo: norm(0.88, 0.55), withVelocity: 480, thenHoldForDuration: 0.05)
                usleep(450_000)
            }
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }

        // Only when named: the same swipe with the bars up, from the headline and from further down.
        if wanted.contains("back-swipe-bars") {
            walking.tap()
            XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 10))
            usleep(400_000)
            try film("back-swipe-bars") {
                norm(0.03, 0.55).press(forDuration: 0.05, thenDragTo: norm(0.36, 0.55), withVelocity: 360, thenHoldForDuration: 0.12)
                usleep(700_000)
                norm(0.5, 0.72).press(forDuration: 0.05, thenDragTo: norm(0.5, 0.40), withVelocity: .slow, thenHoldForDuration: 0.15)
                norm(0.5, 0.40).press(forDuration: 0.05, thenDragTo: norm(0.5, 0.52), withVelocity: .slow, thenHoldForDuration: 0.15)
                usleep(600_000)
                norm(0.03, 0.55).press(forDuration: 0.05, thenDragTo: norm(0.36, 0.55), withVelocity: 360, thenHoldForDuration: 0.12)
                usleep(700_000)
                XCTAssertTrue(app.buttons["appearance"].isHittable, "a cancelled swipe leaves the page's bar")
                norm(0.03, 0.55).press(forDuration: 0.02, thenDragTo: norm(0.4, 0.55), withVelocity: 1600, thenHoldForDuration: 0)
                usleep(600_000)
            }
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }

        // Only when named: every way a sliding page can end, with nothing left to settle in between.
        if wanted.contains("slide-ends") || wanted.contains("slide-taps") {
            let from = norm(0.03, 0.55)
            let row1 = spot(walking), row2 = spot(row(app, "An Apology for Idlers"))
            func open(_ at: XCUICoordinate) {
                at.tap()
                XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 10))
                usleep(600_000)
            }
            func cancel() { from.press(forDuration: 0.02, thenDragTo: norm(0.34, 0.55), withVelocity: 500, thenHoldForDuration: 0.12) }
            func flick() { from.press(forDuration: 0, thenDragTo: norm(0.42, 0.55), withVelocity: 1600, thenHoldForDuration: 0) }
            open(row1)
            norm(0.5, 0.72).press(forDuration: 0.05, thenDragTo: norm(0.5, 0.40), withVelocity: .slow, thenHoldForDuration: 0.15)
            usleep(500_000)
            // Bars folded, then up: two cancels running, a cancel into a flick.
            try film("slide-ends") {
                cancel(); cancel()
                usleep(600_000)
                cancel(); flick()
                usleep(700_000)
                open(row2)
                cancel(); cancel()
                usleep(600_000)
                cancel(); flick()
                usleep(700_000)
            }
            if !walking.isHittable { from.press(forDuration: 0.02, thenDragTo: norm(0.9, 0.55), withVelocity: 600, thenHoldForDuration: 0) }
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
            // Taps before the page has gone, or come home.
            try film("slide-taps") {
                open(row1)
                flick(); row2.tap()
                usleep(900_000)
                flick(); tabLibrary.tap()
                usleep(700_000)
                tabInbox.tap()
                usleep(500_000)
                open(row1)
                cancel(); tabLibrary.tap()
                usleep(700_000)
                // The article is still open there.
                tabInbox.tap()
                usleep(900_000)
                cancel(); norm(0.09, 0.105).tap()
                usleep(700_000)
            }
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }

        // Only when named: a draft opened, swiped and let go, swiped away, and opened with Back tapped at once.
        if wanted.contains("writing-swipe") {
            tabWriting.tap()
            usleep(700_000)
            let draft = norm(0.4, 0.26), from = norm(0.03, 0.55)
            try film("writing-swipe") {
                draft.tap()
                usleep(900_000)
                from.press(forDuration: 0.02, thenDragTo: norm(0.34, 0.55), withVelocity: 500, thenHoldForDuration: 0.12)
                usleep(700_000)
                from.press(forDuration: 0.02, thenDragTo: norm(0.6, 0.55), withVelocity: 900, thenHoldForDuration: 0)
                usleep(900_000)
                draft.tap()
                usleep(900_000)
                norm(0.09, 0.105).tap()
                usleep(900_000)
                draft.tap()
                usleep(900_000)
                // The same with the keyboard up.
                norm(0.5, 0.4).tap()
                usleep(1_200_000)
                from.press(forDuration: 0.02, thenDragTo: norm(0.6, 0.55), withVelocity: 900, thenHoldForDuration: 0)
                usleep(1_200_000)
            }
            tabInbox.tap()
            usleep(500_000)
        }
        // Only when named: a second finger does something while the first still holds a page, the filters or a sheet.
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        if wanted.contains("hold-page") {
            walking.tap()
            XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 10))
            usleep(600_000)
            try film("hold-page") {
                // Off the edge and back in one drag, then let go at home.
                Finger.send([.drag([(at(12, 480), 0), (at(12, 480), 0.05), (at(401, 480), 0.4), (at(401, 480), 0.6), (at(60, 480), 1.0), (at(60, 480), 1.2)])], in: self)
                usleep(700_000)
                // Library tapped while the page is held halfway.
                Finger.send([.drag([(at(12, 480), 0), (at(12, 480), 0.05), (at(200, 480), 0.35), (at(200, 480), 0.9), (at(120, 480), 1.2), (at(120, 480), 1.4)]),
                             .tap(tabLibrary.screenPoint, at: 0.7)], in: self)
                usleep(900_000)
                // UIKit may keep that tap from the bar. A second finger along the bar has a gesture of its own.
                let inbox = tabInbox.screenPoint, library = tabLibrary.screenPoint
                Finger.send([.drag([(at(12, 480), 0), (at(12, 480), 0.05), (at(200, 480), 0.35), (at(200, 480), 1.3), (at(120, 480), 1.6), (at(120, 480), 1.8)]),
                             .drag([(inbox, 0.5), (inbox, 0.55), (library, 0.9), (library, 1.0)])], in: self)
                usleep(900_000)
            }
            if app.navigationBars["Library"].exists {
                XCTAssertTrue(row(app, "Walden").wait(for: \.isHittable, toEqual: true, timeout: 5), "Library's own list, with no page over it")
                tabInbox.tap()
                usleep(500_000)
            }
            if !walking.isHittable { norm(0.09, 0.105).tap() }
        }
        if wanted.contains("hold-filter") {
            tabLibrary.tap()
            usleep(700_000)
            try film("hold-filter") {
                if filterMenu {
                    app.buttons["filter"].press(forDuration: 0.8)
                    XCTAssertTrue(app.buttons["Reading"].firstMatch.waitForExistence(timeout: 5))
                    tabInbox.tap()
                    if app.navigationBars["Library"].exists { tabInbox.tap() }
                    return
                }
                let y = app.buttons["Reading"].firstMatch.frame.midY
                Finger.send([.drag([(at(80, y), 0), (at(80, y), 0.05), (at(125, y), 0.35), (at(125, y), 0.9), (at(150, y), 1.2), (at(150, y), 1.4)]),
                             .tap(tabInbox.screenPoint, at: 0.7)], in: self)
                usleep(900_000)
            }
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5), "Inbox's rows take a tap")
        }
        if wanted.contains("hold-sheet") {
            app.navigationBars.buttons["add"].tap()
            XCTAssertTrue(app.buttons["cancel"].wait(for: \.isHittable, toEqual: true, timeout: 5))
            usleep(700_000)
            let title = spot(app.staticTexts["Save Link"]).screenPoint
            try film("hold-sheet") {
                Finger.send([.drag([(title, 0), (title, 0.05), (at(title.x, title.y + 50), 0.35), (at(title.x, title.y + 50), 0.9), (at(title.x, title.y + 20), 1.3), (at(title.x, title.y + 20), 1.5)]),
                             .tap(at(200, 90), at: 0.7)], in: self)
                usleep(900_000)
            }
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }
        // Only when named: rows and Back tapped before a page has landed.
        if wanted.contains("open-fast") {
            let row1 = spot(walking), row2 = spot(row(app, "An Apology for Idlers")), back = norm(0.09, 0.105)
            try film("open-fast") {
                row1.tap(); back.tap()
                usleep(800_000)
                row2.tap(); norm(0.03, 0.55).press(forDuration: 0, thenDragTo: norm(0.6, 0.55), withVelocity: 1200, thenHoldForDuration: 0)
                usleep(800_000)
                row1.doubleTap()
                usleep(800_000)
                back.tap(); row2.tap()
                usleep(900_000)
                back.tap()
                usleep(700_000)
            }
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }

        // 8. Reader scroll folding and unfolding the bars.
        if wanted.contains("reader-scroll-bars") {
            let apology = row(app, "An Apology for Idlers")
            XCTAssertTrue(apology.waitForExistence(timeout: 5))
            apology.tap()
            XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 10))
            usleep(500_000)
            try film("reader-scroll-bars") {
                norm(0.5, 0.72).press(forDuration: 0.05, thenDragTo: norm(0.5, 0.28), withVelocity: 220, thenHoldForDuration: 0.08)
                usleep(750_000)
                norm(0.5, 0.34).press(forDuration: 0.05, thenDragTo: norm(0.5, 0.72), withVelocity: 220, thenHoldForDuration: 0.08)
                usleep(550_000)
            }
            if !app.buttons["appearance"].isHittable {
                norm(0.5, 0.5).tap()
                XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 3))
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(walking.wait(for: \.isHittable, toEqual: true, timeout: 5))
        }

        // Open Walden in Library once for clips 9, 10, 11, 12, 13.
        let needsWalden = !wanted.isDisjoint(with: [
            "contents-chapter", "appearance-tone-size", "reading-details", "ask-flow", "ask-caught", "ask-long", "ask-back", "ask-away", "ask-select", "ask-resume", "tab-away-reader", "listen", "listen-middle", "voice-sheet", "voice-turns", "voice-files", "ask-stop", "book-exits",
        ])
        if needsWalden {
            tabLibrary.tap()
            let walden = row(app, "Walden")
            XCTAssertTrue(walden.waitForExistence(timeout: 8))
            walden.tap()
            XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 15))
            usleep(600_000)
        }

        // 9. Contents to another chapter.
        if wanted.contains("contents-chapter") {
            let contentsPt = spot(app.buttons["contents"])
            try film("contents-chapter") {
                contentsPt.tap()
                let economy = app.buttons["Economy"]
                XCTAssertTrue(economy.wait(for: \.isHittable, toEqual: true, timeout: 5))
                usleep(450_000)
                spot(economy).tap()
                usleep(650_000)
            }
            XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        }

        // 10. Appearance sheet, tone change and type size.
        if wanted.contains("appearance-tone-size") {
            let appearancePt = spot(app.buttons["appearance"])
            let aboveSheet = norm(0.5, 0.14)
            try film("appearance-tone-size") {
                appearancePt.tap()
                XCTAssertTrue(app.buttons["light-theme"].wait(for: \.isHittable, toEqual: true, timeout: 5))
                usleep(400_000)
                let incPt = spot(app.buttons["Increase Size"])
                let decPt = spot(app.buttons["Decrease Size"])
                spot(app.buttons["light-theme"]).tap()
                let sepia = app.buttons["theme-2"]
                XCTAssertTrue(sepia.wait(for: \.isHittable, toEqual: true, timeout: 5))
                let cloudPt = spot(app.buttons["theme-0"])
                spot(sepia).tap()
                usleep(550_000)
                cloudPt.tap()
                usleep(550_000)
                app.buttons["appearance-back"].firstMatch.tap()
                usleep(550_000)
                incPt.tap()
                usleep(350_000)
                incPt.tap()
                usleep(450_000)
                decPt.tap()
                usleep(350_000)
                decPt.tap()
                usleep(450_000)
                aboveSheet.tap()
                usleep(350_000)
            }
            XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        }

        // 11. Reading details.
        if wanted.contains("reading-details") {
            let placePt = spot(app.buttons["place"])
            try film("reading-details") {
                placePt.tap()
                let close = app.buttons["close-reading-details"]
                XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
                usleep(550_000)
                spot(close).tap()
                usleep(350_000)
            }
            XCTAssertTrue(app.buttons["place"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        }

        // 12. Ask rise, type, answer and close.
        if wanted.contains("ask-flow") {
            try film("ask-flow") {
                openAsk(app)
                let field = app.descendants(matching: .any).matching(identifier: "ask-field").firstMatch
                XCTAssertTrue(field.waitForExistence(timeout: 5))
                usleep(450_000)
                field.tap()
                usleep(400_000)
                field.typeText("What does Walden say about simplicity?")
                usleep(250_000)
                let sendBtn = app.buttons["ask-send"]
                XCTAssertTrue(sendBtn.wait(for: \.isEnabled, toEqual: true, timeout: 3), "ask-send enabled")
                spot(sendBtn).tap()
                let citation = app.buttons["citation-1"]
                XCTAssertTrue(citation.waitForExistence(timeout: 15), "citation-1 appeared")
                usleep(600_000)
                let close = app.buttons["ask-close"]
                XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 3))
                spot(close).tap()
                usleep(350_000)
            }
            XCTAssertTrue(app.otherElements["ask-panel"].waitForNonExistence(timeout: 5))
        }

        // Only when named: Ask closed, asked for again before it has gone, and closed.
        if wanted.contains("ask-caught") {
            openAsk(app)
            let close = app.buttons["ask-close"]
            XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
            usleep(600_000)
            let closeAt = CGPoint(x: close.frame.midX, y: close.frame.midY)
            try film("ask-caught") {
                Finger.taps([closeAt], apart: 0, in: self)
                openAsk(app)
                usleep(900_000)
                spot(close).tap()
                usleep(500_000)
            }
            XCTAssertTrue(app.otherElements["ask-panel"].waitForNonExistence(timeout: 5))
        }

        // Only when named, with INKLING_FAKE_ANSWER: an answer that scrolls, followed, then read back while it comes.
        if wanted.contains("ask-long") {
            openAsk(app)
            let field = app.descendants(matching: .any).matching(identifier: "ask-field").firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            usleep(700_000)
            field.tap()
            field.typeText("What does Walden say about simplicity?")
            let send = spot(app.buttons["ask-send"])
            let (from, to) = (CGPoint(x: 200, y: 520), CGPoint(x: 200, y: 690))
            try film("ask-long") {
                send.tap()
                usleep(12_000_000)
                Finger.send([.drag([(from, 0), (from, 0.05), (to, 0.3), (to, 0.4)])], in: self)
                XCTAssertTrue(app.buttons["citation-1"].waitForExistence(timeout: 20))
                usleep(900_000)
                // Finished and still read back, it stays through the keyboard's refresh and a drag that puts it away.
                Finger.send([.tap(CGPoint(x: 200, y: app.frame.height - 115), at: 0)], in: self)
                usleep(1_200_000)
                Finger.send([.drag([(CGPoint(x: 200, y: 330), 0), (CGPoint(x: 200, y: 330), 0.05), (CGPoint(x: 200, y: 370), 0.4), (CGPoint(x: 200, y: 370), 0.9)])], in: self)
                usleep(900_000)
            }
            app.buttons["ask-close"].tap()
            usleep(700_000)
        }
        // Only when named: back into the question as soon as it is sent.
        if wanted.contains("ask-back") {
            openAsk(app)
            let field = app.descendants(matching: .any).matching(identifier: "ask-field").firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            usleep(700_000)
            field.tap()
            field.typeText("What is a pond?")
            let send = app.buttons["ask-send"].frame
            // Where the empty field is once the keyboard has gone.
            let back = CGPoint(x: 200, y: app.frame.height - 115)
            try film("ask-back") {
                Finger.taps([CGPoint(x: send.midX, y: send.midY), back], apart: 0.35, in: self)
                usleep(1_500_000)
            }
            app.buttons["ask-close"].tap()
            usleep(700_000)
        }

        // Only when named, with INKLING_FAKE_DELAY_MS=600: Ask closed on an answer that is still coming.
        if wanted.contains("ask-away") {
            openAsk(app)
            let field = app.descendants(matching: .any).matching(identifier: "ask-field").firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            usleep(700_000)
            field.tap()
            field.typeText("What is a pond?")
            let send = spot(app.buttons["ask-send"])
            try film("ask-away") {
                send.tap()
                usleep(1_500_000)
                spot(app.buttons["ask-close"]).tap()
                usleep(2_500_000)
                openAsk(app)
                XCTAssertTrue(app.otherElements["ask-turn"].waitForExistence(timeout: 40))
                usleep(500_000)
                spot(app.buttons["ask-close"]).tap()
                usleep(700_000)
            }
        }
        // Only when named, with a slow INKLING_FAKE_ANSWER: words chosen while the answer comes stay chosen, and copy.
        if wanted.contains("ask-select") {
            openAsk(app)
            let field = app.descendants(matching: .any).matching(identifier: "ask-field").firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            usleep(700_000)
            field.tap()
            field.typeText("What does Walden say about simplicity?")
            let send = spot(app.buttons["ask-send"])
            try film("ask-select") {
                send.tap()
                usleep(3_000_000)
                let answer = app.otherElements["ask-pending"].textViews.firstMatch
                XCTAssertTrue(answer.exists)
                answer.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: 12)).press(forDuration: 0.8)
                let copy = app.menuItems["Copy"].firstMatch
                XCTAssertTrue(copy.waitForExistence(timeout: 4), "A held word offers Copy")
                XCTAssertTrue(app.otherElements["ask-pending"].waitForNonExistence(timeout: 40))
                usleep(700_000)
                XCTAssertTrue(copy.isHittable, "The selection outlives the rest of the answer")
                copy.tap()
                usleep(700_000)
                app.buttons["ask-close"].tap()
                usleep(900_000)
            }
        }

        // Only when named, with a slow answer: letting go of a selection while it is still coming.
        if wanted.contains("ask-resume") {
            openAsk(app)
            let field = app.descendants(matching: .any).matching(identifier: "ask-field").firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            usleep(700_000)
            field.tap()
            field.typeText("What does Walden say about simplicity?")
            let send = spot(app.buttons["ask-send"])
            try film("ask-resume") {
                send.tap()
                usleep(3_000_000)
                let answer = app.otherElements["ask-pending"].textViews.firstMatch
                let top = answer.coordinate(withNormalizedOffset: .zero)
                top.withOffset(CGVector(dx: 60, dy: 12)).press(forDuration: 0.8)
                XCTAssertTrue(app.menuItems["Copy"].firstMatch.waitForExistence(timeout: 4), "A held word offers Copy")
                usleep(1_500_000)
                top.withOffset(CGVector(dx: 200, dy: 36)).tap()
                usleep(2_500_000)
                app.buttons["ask-close"].tap()
                usleep(900_000)
            }
        }

        // 13. Tab away from the reader and back.
        if wanted.contains("tab-away-reader") {
            try film("tab-away-reader") {
                tabInbox.tap()
                usleep(550_000)
                tabLibrary.tap()
                usleep(550_000)
                tabWriting.tap()
                usleep(550_000)
                tabLibrary.tap()
                usleep(450_000)
            }
            XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        }

        // Only when named: the header after each way out of an open book.
        if wanted.contains("book-exits") {
            let backPt = app.coordinate(withNormalizedOffset: CGVector(dx: 0.09, dy: 0.098))
            let contents = app.buttons["contents"]
            func reopen() {
                row(app, "Walden").tap()
                XCTAssertTrue(contents.wait(for: \.isHittable, toEqual: true, timeout: 8))
                usleep(500_000)
            }
            try film("book-exits") {
                openAsk(app)
                let close = app.buttons["ask-close"]
                XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
                usleep(500_000)
                spot(close).tap()
                usleep(700_000)
                XCTAssertTrue(contents.exists, "contents stays with the book after Ask")
                backPt.tap()
                usleep(800_000)
                XCTAssertFalse(contents.isHittable, "Library has no contents button")
                app.navigationBars.buttons["open-profile"].tap()
                XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
                usleep(500_000)
                spot(app.navigationBars.buttons.element(boundBy: 0)).tap()
                usleep(700_000)
                XCTAssertFalse(contents.isHittable, "nor after Profile")
                reopen()
                tabWriting.tap()
                usleep(700_000)
                XCTAssertFalse(contents.isHittable, "Writing has no contents button")
                tabLibrary.tap()
                usleep(700_000)
                XCTAssertTrue(contents.isHittable, "the book has it again")
                tabInbox.tap()
                usleep(700_000)
                XCTAssertFalse(contents.isHittable, "Inbox has no contents button")
            }
            tabLibrary.tap()
            usleep(600_000)
        }

        // Only when named, with INKLING_FAKE_DELAY_MS=600: Stop returns a typed question, never a suggestion's prompt.
        if wanted.contains("ask-stop") {
            openAsk(app)
            let field = app.descendants(matching: .any).matching(identifier: "ask-field").firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            usleep(700_000)
            let empty = field.value as? String
            let send = app.buttons["ask-send"]
            let question = "What is a pond?"
            try film("ask-stop") {
                spot(app.buttons["suggest-summarize"]).tap()
                usleep(1_200_000)
                spot(send).tap()
                usleep(900_000)
                XCTAssertEqual(field.value as? String, empty, "Stop leaves a suggestion's prompt out of the field")
                field.tap()
                field.typeText(question)
                spot(send).tap()
                usleep(1_200_000)
                spot(send).tap()
                usleep(900_000)
                XCTAssertEqual(field.value as? String, question, "Stop returns a typed question")
            }
            app.buttons["ask-close"].tap()
            usleep(700_000)
        }

        // 17. Listen, skip, pause and stop. 18. The voice sheet over it: speed, a page and back, pulled half closed.
        if wanted.contains("listen") || wanted.contains("listen-middle") || wanted.contains("voice-sheet") || wanted.contains("voice-turns") {
            let listenPt = spot(app.buttons["listen"])
            try film("listen") {
                listenPt.tap()
                let pause = app.buttons["pause-listening"]
                XCTAssertTrue(pause.wait(for: \.isHittable, toEqual: true, timeout: 5))
                let playPt = spot(pause), nextPt = spot(app.buttons["next-sentence"])
                usleep(450_000)
                nextPt.tap()
                usleep(120_000)
                nextPt.tap()
                usleep(450_000)
                playPt.tap()
                usleep(450_000)
                playPt.tap()
                usleep(450_000)
                norm(0.5, 0.6).press(forDuration: 0.05, thenDragTo: norm(0.5, 0.45), withVelocity: 220, thenHoldForDuration: 0.08)
                usleep(500_000)
                app.buttons["follow-listening"].tap()
                usleep(500_000)
                spot(app.buttons["stop-listening"]).tap()
                usleep(450_000)
            }
            // Only when named: the bar coming and going in the middle of a chapter, by its own button and by the page closing.
            if wanted.contains("listen-middle") {
                if !app.buttons["listen"].exists { norm(0.5, 0.45).tap() }
                norm(0.5, 0.3).press(forDuration: 0.05, thenDragTo: norm(0.5, 0.75), withVelocity: 900, thenHoldForDuration: 0.1)
                usleep(600_000)
                if !app.buttons["listen"].exists { norm(0.5, 0.45).tap() }
                XCTAssertTrue(app.buttons["listen"].wait(for: \.isHittable, toEqual: true, timeout: 5))
                try film("listen-middle") {
                    for _ in 0..<2 {
                        app.buttons["listen"].tap()
                        let stop = app.buttons["stop-listening"]
                        XCTAssertTrue(stop.wait(for: \.isHittable, toEqual: true, timeout: 5))
                        usleep(500_000)
                        spot(stop).tap()
                        usleep(500_000)
                    }
                }
            }
            // Only when named: the open sheet as the voices are removed, and as they arrive.
            if wanted.contains("voice-files") {
                if !app.buttons["listen"].exists { norm(0.5, 0.45).tap() }
                XCTAssertTrue(app.buttons["listen"].wait(for: \.isHittable, toEqual: true, timeout: 5))
                spot(app.buttons["listen"]).tap()
                let speed = app.buttons["listening-speed"]
                XCTAssertTrue(speed.wait(for: \.isHittable, toEqual: true, timeout: 5))
                spot(speed).tap()
                let remove = app.buttons["remove-voices"].firstMatch
                XCTAssertTrue(remove.wait(for: \.isHittable, toEqual: true, timeout: 5))
                spot(remove).tap()
                let sure = app.buttons["voice-confirm-yes"].firstMatch
                XCTAssertTrue(sure.wait(for: \.isHittable, toEqual: true, timeout: 5))
                let surePt = spot(sure)
                usleep(400_000)
                try film("voice-files") {
                    surePt.tap()
                    let get = app.buttons["download-voices"].firstMatch
                    XCTAssertTrue(get.wait(for: \.isHittable, toEqual: true, timeout: 5))
                    usleep(700_000)
                    spot(get).tap()
                    usleep(1_200_000)
                }
                spot(app.buttons["close-voice-settings"]).tap()
                XCTAssertTrue(app.buttons["stop-listening"].wait(for: \.isHittable, toEqual: true, timeout: 5))
                spot(app.buttons["stop-listening"]).tap()
            }
            if wanted.contains("voice-sheet") || wanted.contains("voice-turns") {
                // The scroll above folded the bars away.
                if !app.buttons["listen"].exists { norm(0.5, 0.45).tap() }
                XCTAssertTrue(app.buttons["listen"].wait(for: \.isHittable, toEqual: true, timeout: 5))
                spot(app.buttons["listen"]).tap()
                let speed = app.buttons["listening-speed"]
                XCTAssertTrue(speed.wait(for: \.isHittable, toEqual: true, timeout: 5))
                let speedPt = spot(speed)
                // Only when named: every inner page, then Back before a page has finished coming in.
                if wanted.contains("voice-turns") {
                    try film("voice-turns") {
                        speedPt.tap()
                        XCTAssertTrue(app.buttons["voice-words"].wait(for: \.isHittable, toEqual: true, timeout: 5))
                        usleep(500_000)
                        let rows = ["voice-design", "voice-cast", "voice-words", "voice-book"].map { spot(app.buttons[$0]) }
                        rows[0].tap()
                        let backPt = spot(app.buttons["voice-back"])
                        usleep(400_000)
                        backPt.tap()
                        usleep(400_000)
                        for row in rows.dropFirst() {
                            row.tap()
                            usleep(400_000)
                            backPt.tap()
                            usleep(400_000)
                        }
                        Finger.taps([rows[2], backPt, rows[2], backPt].map(\.screenPoint), apart: 0.1, in: self)
                        usleep(700_000)
                    }
                    spot(app.buttons["close-voice-settings"]).tap()
                    XCTAssertTrue(speed.wait(for: \.isHittable, toEqual: true, timeout: 5))
                }
                try film("voice-sheet") {
                    speedPt.tap()
                    let faster = app.buttons.matching(NSPredicate(format: "identifier == 'increase-speed' OR label ==[c] 'Increase Speed'")).firstMatch
                    XCTAssertTrue(faster.wait(for: \.isHittable, toEqual: true, timeout: 5))
                    usleep(500_000)
                    let more = spot(faster)
                    more.tap()
                    usleep(250_000)
                    more.tap()
                    usleep(350_000)
                    spot(app.buttons["voice-words"]).tap()
                    usleep(500_000)
                    spot(app.buttons["voice-back"]).tap()
                    usleep(500_000)
                    let top = spot(app.buttons["close-voice-settings"]).withOffset(CGVector(dx: -170, dy: -14))
                    top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 110)), withVelocity: 260, thenHoldForDuration: 0.3)
                    usleep(550_000)
                    spot(app.buttons["close-voice-settings"]).tap()
                    usleep(450_000)
                }
                spot(app.buttons["stop-listening"]).tap()
            }
            // The scroll in `listen` folded the bars away, and they stay folded once it stops.
            if !app.buttons["appearance"].isHittable { norm(0.5, 0.45).tap() }
            XCTAssertTrue(app.buttons["appearance"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        }

        if needsWalden {
            tabInbox.tap()
            XCTAssertTrue(app.navigationBars["Inbox"].waitForExistence(timeout: 5))
            usleep(350_000)
        }

        try filmReader(app, wanted: wanted, spot: spot, norm: norm, film: film)
        try filmProfile(app, wanted: wanted, data: dataDir, film: film)
        try filmWriting(app, data: dataDir, wanted: wanted, spot: spot, norm: norm, film: film)
        try filmAsk(app, data: dataDir, wanted: wanted, film: film)
        // Only when named: Ask over a list with the keyboard, turned round halfway each way.
        if wanted.contains("ask-list") {
            try film("ask-list") {
                openAsk(app)
                usleep(900_000)
                spot(app.buttons["ask-close"]).tap()
                usleep(700_000)
            }
        }
        if wanted.contains("ask-reverse") {
            openAsk(app)
            let close = app.buttons["ask-close"]
            XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
            usleep(700_000)
            let closePt = spot(close)
            closePt.tap()
            usleep(700_000)
            let above = norm(0.5, 0.2)
            try film("ask-reverse") {
                openAsk(app)
                above.tap()
                usleep(900_000)
                openAsk(app)
                usleep(900_000)
                closePt.tap()
                openAsk(app)
                usleep(900_000)
                above.tap()
                usleep(500_000)
            }
        }
        // Only when named: the + sheet over Ask, its library, and back.
        if wanted.contains("ask-add") {
            openAsk(app)
            let add = app.buttons["ask-composer-add"]
            XCTAssertTrue(add.wait(for: \.isHittable, toEqual: true, timeout: 5))
            usleep(700_000)
            try film("ask-add") {
                spot(add).tap()
                let attach = app.buttons["attach-item"]
                XCTAssertTrue(attach.wait(for: \.isHittable, toEqual: true, timeout: 5))
                usleep(500_000)
                spot(attach).tap()
                usleep(900_000)
                spot(app.buttons["ask-add-close"]).tap()
                usleep(700_000)
            }
            if app.buttons["ask-add-close"].isHittable { app.buttons["ask-add-close"].tap() }
            if app.buttons["ask-close"].isHittable { app.buttons["ask-close"].tap() }
            usleep(500_000)
        }
        if wanted.contains("save-link") {
            let addPt = spot(app.navigationBars.buttons["add"].exists ? app.navigationBars.buttons["add"] : app.buttons["add"])
            try film("save-link") {
                addPt.tap()
                usleep(900_000)
                spot(app.buttons["cancel"]).tap()
                usleep(700_000)
            }
        }

        // Only when named: Ask reopened over an earlier answer.
        if wanted.contains("ask-again") {
            openAsk(app)
            let field = app.descendants(matching: .any).matching(identifier: "ask-field").firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            usleep(700_000)
            field.typeText("What does Walden say about simplicity?")
            let sendBtn = app.buttons["ask-send"]
            XCTAssertTrue(sendBtn.wait(for: \.isEnabled, toEqual: true, timeout: 3))
            spot(sendBtn).tap()
            XCTAssertTrue(app.buttons["citation-1"].waitForExistence(timeout: 15))
            usleep(1_200_000)
            let closePt = spot(app.buttons["ask-close"])
            closePt.tap()
            usleep(700_000)
            try film("ask-again") {
                openAsk(app)
                usleep(1_000_000)
                spot(app.buttons["ask-close"]).tap()
                usleep(700_000)
            }
        }
        // Only when named: Ask's provider, and back.
        if wanted.contains("ask-provider") {
            openAsk(app)
            let provider = app.buttons["ask-provider"]
            XCTAssertTrue(provider.wait(for: \.isHittable, toEqual: true, timeout: 5))
            usleep(700_000)
            try film("ask-provider") {
                spot(provider).tap()
                usleep(1_200_000)
                spot(app.navigationBars.buttons.element(boundBy: 0)).tap()
                usleep(800_000)
            }
        }
        // Only when named: the tab bar sheet, a shortcut pinned and unpinned, names off and on.
        if wanted.contains("customize-tabs") {
            app.navigationBars.buttons["open-profile"].tap()
            let row = app.buttons["hub-edit-tabs"]
            XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 5))
            usleep(600_000)
            try film("customize-tabs") {
                spot(row).tap()
                let pin = app.buttons["edit-highlights"]
                XCTAssertTrue(pin.wait(for: \.isHittable, toEqual: true, timeout: 5))
                usleep(600_000)
                let pinPt = spot(pin)
                pinPt.tap()
                usleep(700_000)
                let names = spot(app.switches["tab-labels"])
                names.tap()
                usleep(700_000)
                names.tap()
                usleep(700_000)
                pinPt.tap()
                usleep(700_000)
                spot(app.buttons["Done"]).tap()
                usleep(700_000)
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            usleep(700_000)
        }
        // Only when named: tabs changed faster than they land.
        if wanted.contains("tab-fast") {
            try film("tab-fast") {
                tabLibrary.tap(); tabWriting.tap(); tabInbox.tap(); tabWriting.tap(); tabLibrary.tap()
                usleep(600_000)
                tabInbox.tap()
                usleep(600_000)
            }
        }
        // Only when named: a sheet pulled down and let go, then pulled away.
        if wanted.contains("sheet-drag") {
            let addPt = spot(app.navigationBars.buttons["add"].exists ? app.navigationBars.buttons["add"] : app.buttons["add"])
            addPt.tap()
            XCTAssertTrue(app.buttons["cancel"].wait(for: \.isHittable, toEqual: true, timeout: 5))
            usleep(700_000)
            let title = spot(app.staticTexts["Save Link"])
            try film("sheet-drag") {
                title.press(forDuration: 0.05, thenDragTo: title.withOffset(CGVector(dx: 0, dy: 60)), withVelocity: 150, thenHoldForDuration: 0.3)
                usleep(700_000)
                title.press(forDuration: 0.05, thenDragTo: title.withOffset(CGVector(dx: 0, dy: 160)), withVelocity: 900, thenHoldForDuration: 0)
                usleep(700_000)
            }
        }

        // 14. Profile and back.
        if wanted.contains("profile-and-back") {
            let profilePt = spot(app.navigationBars.buttons["open-profile"])
            try film("profile-and-back") {
                profilePt.tap()
                XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
                usleep(550_000)
                spot(app.navigationBars.buttons.element(boundBy: 0)).tap()
                usleep(450_000)
            }
            XCTAssertTrue(app.navigationBars["Inbox"].waitForExistence(timeout: 5))
        }

        // Only when named: a page inside Profile and back, then a swipe back to the list.
        if wanted.contains("profile-swipe") {
            try film("profile-swipe") {
                app.navigationBars.buttons["open-profile"].tap()
                XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
                XCTAssertFalse(app.navigationBars.buttons["BackButton"].label.isEmpty, "Back has a name for VoiceOver")
                app.buttons["profile-activity"].tap()
                XCTAssertTrue(app.buttons["activity-day-6"].wait(for: \.isHittable, toEqual: true, timeout: 5))
                usleep(400_000)
                spot(app.navigationBars.buttons.element(boundBy: 0)).tap()
                XCTAssertTrue(app.buttons["profile-activity"].wait(for: \.isHittable, toEqual: true, timeout: 5))
                usleep(400_000)
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)), withVelocity: 600, thenHoldForDuration: 0.05)
                usleep(600_000)
            }
            XCTAssertTrue(app.navigationBars["Inbox"].waitForExistence(timeout: 5), "the swipe leaves Profile")
        }

        // 15. Activity chart scrub.
        if wanted.contains("activity-chart-scrub") {
            app.navigationBars.buttons["open-profile"].tap()
            XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
            let activityBtn = app.buttons["profile-activity"]
            XCTAssertTrue(activityBtn.wait(for: \.isHittable, toEqual: true, timeout: 5))
            activityBtn.tap()
            let day6 = app.buttons["activity-day-6"]
            let day0 = app.buttons["activity-day-0"]
            XCTAssertTrue(day6.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertTrue(day0.waitForExistence(timeout: 5))
            usleep(450_000)
            let p6 = spot(day6), p0 = spot(day0)
            try film("activity-chart-scrub") {
                p6.press(forDuration: 0.05, thenDragTo: p0, withVelocity: 160, thenHoldForDuration: 0.15)
                usleep(450_000)
                p0.press(forDuration: 0.05, thenDragTo: p6, withVelocity: 160, thenHoldForDuration: 0.15)
                usleep(350_000)
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["Inbox"].waitForExistence(timeout: 5))
        }

        // 16. Write, review, accept and reject.
        // Only when named: stepping through a review, leaving it, and coming back.
        if wanted.contains("review-walk") {
            tabWriting.tap()
            let doc = app.buttons["doc-On Keeping a Quiet Desk"].firstMatch
            XCTAssertTrue(doc.wait(for: \.isHittable, toEqual: true, timeout: 5))
            doc.tap()
            XCTAssertTrue(app.textViews["editor"].waitForExistence(timeout: 10))
            usleep(500_000)
            openAsk(app)
            let fix = app.buttons["suggest-fixGrammar"]
            XCTAssertTrue(fix.wait(for: \.isHittable, toEqual: true, timeout: 5))
            usleep(500_000)
            spot(fix).tap()
            let next = app.buttons["next-change"]
            XCTAssertTrue(next.wait(for: \.isHittable, toEqual: true, timeout: 15))
            usleep(700_000)
            let nextPt = spot(next), backPt = spot(app.buttons["back-to-draft"])
            try film("review-walk") {
                for _ in 0..<4 { nextPt.tap(); usleep(600_000) }
                nextPt.tap(); nextPt.tap(); nextPt.tap()
                usleep(700_000)
                backPt.tap()
                usleep(900_000)
            }
        }
        // Only when named, with INKLING_FAKE_DELAY_MS=600: a review that lands behind another tab.
        if wanted.contains("review-away") {
            tabWriting.tap()
            let doc = app.buttons["doc-On Keeping a Quiet Desk"].firstMatch
            XCTAssertTrue(doc.wait(for: \.isHittable, toEqual: true, timeout: 5))
            doc.tap()
            usleep(700_000)
            openAsk(app)
            let fix = app.buttons["suggest-fixGrammar"]
            XCTAssertTrue(fix.wait(for: \.isHittable, toEqual: true, timeout: 5))
            usleep(500_000)
            try film("review-away") {
                spot(fix).tap()
                usleep(900_000)
                tabInbox.tap()
                usleep(9_000_000)
                XCTAssertFalse(app.buttons["next-change"].isHittable, "the review waits for its own tab")
                tabWriting.tap()
                XCTAssertTrue(app.buttons["next-change"].wait(for: \.isHittable, toEqual: true, timeout: 15))
                usleep(900_000)
            }
        }
        if wanted.contains("write-review") {
            tabWriting.tap()
            let doc = app.buttons["doc-On Keeping a Quiet Desk"].firstMatch
            XCTAssertTrue(doc.wait(for: \.isHittable, toEqual: true, timeout: 5))
            doc.tap()
            let editor = app.textViews["editor"]
            XCTAssertTrue(editor.waitForExistence(timeout: 10))
            usleep(500_000)
            let editorTap = norm(0.45, 0.35)
            try film("write-review") {
                editorTap.tap()
                let done = app.buttons["Done"]
                XCTAssertTrue(done.wait(for: \.isHittable, toEqual: true, timeout: 5))
                usleep(300_000)
                editor.typeText(" Quiet desk.")
                usleep(300_000)
                spot(done).tap()
                usleep(450_000)
                openAsk(app)
                let fix = app.buttons["suggest-fixGrammar"]
                XCTAssertTrue(fix.wait(for: \.isHittable, toEqual: true, timeout: 5))
                usleep(300_000)
                spot(fix).tap()
                let useBtn = app.buttons["review-use"]
                XCTAssertTrue(useBtn.wait(for: \.isHittable, toEqual: true, timeout: 15))
                usleep(550_000)
                spot(useBtn).tap()
                usleep(550_000)
                let keepBtn = app.buttons["review-keep"]
                XCTAssertTrue(keepBtn.wait(for: \.isHittable, toEqual: true, timeout: 5))
                spot(keepBtn).tap()
                usleep(550_000)
                let acceptRest = app.buttons["accept-rest"]
                XCTAssertTrue(acceptRest.wait(for: \.isHittable, toEqual: true, timeout: 5))
                spot(acceptRest).tap()
                XCTAssertTrue(editor.waitForExistence(timeout: 5))
                usleep(450_000)
            }
        }
    }

    @MainActor private func launchJudge(data: String) -> XCUIApplication {
        let env = ProcessInfo.processInfo.environment
        let app = XCUIApplication()
        if let size = env["INKLING_DELIGHT_TEXT"], !size.isEmpty {
            app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)"]
        }
        app.launchEnvironment = [
            "INKLING_DATA_DIR": data,
            "INKLING_SNAPSHOTS": "YES",
            "INKLING_FAKE_AI": "1",
            "INKLING_SILENT_SPEECH": "1",
            "INKLING_FAKE_DELAY_MS": env["INKLING_FAKE_DELAY_MS"] ?? "5",
            "INKLING_APPEARANCE": env["INKLING_APPEARANCE"] ?? "light",
            "INKLING_DEMO": env["INKLING_DEMO"] ?? "",
            "INKLING_FIXTURES": env["INKLING_FIXTURES"] ?? "",
        ]
        if let answer = env["INKLING_FAKE_ANSWER"], !answer.isEmpty { app.launchEnvironment["INKLING_FAKE_ANSWER"] = answer }
        if let probe = env["INKLING_PROBE_OUT"] { app.launchEnvironment["INKLING_PROBE_OUT"] = probe }
        if let probe = env["INKLING_DELIGHT_ACCESS"], !probe.isEmpty {
            app.launchEnvironment["DYLD_INSERT_LIBRARIES"] = probe
            app.launchEnvironment["INKLING_ACCESS_DIR"] = env["INKLING_DELIGHT_TOUR"]
        }
        app.launch()
        return app
    }

    /// Installs the demo library once, adds enough Inbox rows to scroll, and writes 7 days of activity.
    @MainActor private func prepareDatasetOnce(at dir: String) throws {
        let libFile = URL(filePath: "\(dir)/library/library.json")
        if !FileManager.default.fileExists(atPath: libFile.path) {
            let prep = launchJudge(data: dir)
            XCTAssertTrue(row(prep, "Walking").waitForExistence(timeout: 30))
            prep.terminate()
        }
        if let paper = ProcessInfo.processInfo.environment["INKLING_DELIGHT_PAPER"], !paper.isEmpty {
            let file = URL(filePath: "\(dir)/settings.json")
            var settings = (try? JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]) ?? ["provider": "Claude"]
            settings["appearance"] = (settings["appearance"] as? [String: Any] ?? [:]).merging(["mode": paper]) { $1 }
            try JSONSerialization.data(withJSONObject: settings).write(to: file)
        }
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: libFile)) as? [String: Any])
        let items = try XCTUnwrap(json["books"] as? [[String: Any]])
        if items.count < 20 {
            let articles = items.filter { $0["format"] as? String == "Article" }
            json["books"] = items + (1..<6).flatMap { copy in
                articles.map { item in
                    item.merging(["id": "\(item["id"] as? String ?? "")-copy\(copy)"]) { $1 }
                }
            }
            try JSONSerialization.data(withJSONObject: json).write(to: libFile)
        }
        let targetId = (items.first { ($0["title"] as? String) == "An Apology for Idlers" }?["id"] as? String)
            ?? (items.first?["id"] as? String) ?? "demo"
        let folder = URL(filePath: dir)
        var history = (try? ReadingHistory.load(from: folder)) ?? ReadingHistory()
        let calendar = Calendar.current
        let baseHour = calendar.startOfDay(for: .now).addingTimeInterval(3600)
        for (index, minutes) in [9, 22, 14, 6, 26, 17, 12].enumerated() {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: index - 6, to: baseHour))
            let start = ContinuousClock.now
            var session = ReadingSession(item: targetId, now: start)
            for minute in 1...minutes {
                session.record(in: &history, now: start + .seconds(minute * 60),
                               date: day.addingTimeInterval(Double(minute * 60)), interacted: true)
            }
        }
        try history.save(to: folder)
    }
}
