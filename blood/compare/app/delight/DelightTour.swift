import InklingCore
import XCTest

/// A still of every screen, and each control under 44 pt, for the settings the clips don't cover:
/// `film.sh tour` with INKLING_DELIGHT_DARK, _PAPER, _TEXT, _CONTRAST or _PHONE. It walks on past
/// anything it can't reach and writes that down, so one lost button doesn't hide the other screens.
/// `tour-lists`, `tour-reader`, `tour-writing`, `tour-profile` and `tour-account` each walk one part.
extension PhoneSnapshots {
    @MainActor private func openExtraFilters(_ app: XCUIApplication) {
        let more = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'More Filters'")).firstMatch
        if more.exists { more.tap() }
    }

    /// An account to sign in to, highlights, and sources with their imports, all made up.
    func seedTour(at dir: String) throws {
        let folder = URL(filePath: dir)
        func write(_ json: [String: Any], _ name: String) throws {
            try JSONSerialization.data(withJSONObject: json).write(to: folder.appending(path: name))
        }
        let words = String(repeating: "Software that keeps your data on your own device stays fast offline and leaves the reader alone. ", count: 8)
        func page(_ title: String, _ site: String) -> String {
            "<!doctype html><html><head><title>\(title)</title><meta property=\"og:site_name\" content=\"\(site)\"><meta name=\"description\" content=\"Three essays from the week worth reading without hurry.\"></head><body><article><h1>\(title)</h1><p>\(words)</p></article></body></html>"
        }
        func letter(_ address: String, _ name: String, _ subject: String, verified: Bool = true) -> [String: Any] {
            ["address": address, "verified": verified, "name": name, "subject": subject, "html": page(subject, name)]
        }
        func incoming(_ id: String, _ source: String, _ title: String) -> [String: Any] {
            ["id": id, "source": source, "destination": "inbox", "url": "https://letters.example/\(id)", "title": title, "state": "waiting"]
        }
        func feed(_ title: String, _ error: Any = NSNull()) -> [String: Any] {
            ["id": title, "url": "https://\(title)/feed", "title": title, "site_url": NSNull(), "added_at": 1, "checked_at": 1, "last_error": error]
        }
        func sender(_ address: String, _ name: String, _ state: String) -> [String: Any] {
            ["address": address, "verified": true, "name": name, "state": state, "letters": 0, "subject": NSNull()]
        }
        try write([
            "files": ["incoming/feed-local": Data(page("Notes on Local-First Software", "Ink & Switch").utf8).base64EncodedString(),
                      "incoming/letter-sunday": Data(page("Sunday Reading Dispatch", "Weekly Letters").utf8).base64EncodedString()],
            "incoming": [incoming("feed-local", "feed", "Notes on Local-First Software"), incoming("letter-sunday", "newsletter", "Sunday Reading Dispatch")],
            "feeds": [feed("Daring Fireball"), feed("The Marginalian, on Books, Art and the Search for Meaning"), feed("quiet.example", "The feed couldn’t be read. It answered with a web page.")],
            "senders": [sender("mara@field.example", "Field Notes Weekly", "approved"), sender("offers@shop.example", "Shop Offers", "blocked")],
            "held": [letter("ana@shore.example", "Letters from the Shore", "On walking home by the harbour in the first week of winter"),
                     letter("editor@paper.example", "The Evening Paper", "Your account needs attention", verified: false)],
        ], "fake-server.json")

        let library = folder.appending(path: "library")
        let shelf = try JSONSerialization.jsonObject(with: Data(contentsOf: library.appending(path: "library.json"))) as? [String: Any]
        let books = shelf?["books"] as? [[String: Any]] ?? []
        func id(_ title: String) -> String { books.first { ($0["title"] as? String ?? "").hasPrefix(title) }?["id"] as? String ?? "" }
        try FileManager.default.createDirectory(at: library.appending(path: "highlights"), withIntermediateDirectories: true)
        for (title, passages) in [
            ("Walden", ["Simplicity, simplicity, simplicity!", "I went to the woods because I wished to live deliberately, to front only the essential facts of life, and see if I could not learn what it had to teach, and not, when I came to die, discover that I had not lived."]),
            ("Walking", ["In my walks I would fain return to my senses.", "I think that I cannot preserve my health and spirits, unless I spend four hours a day at least sauntering through the woods and over the hills and fields."]),
            ("Self-Reliance", ["Trust thyself: every heart vibrates to that iron string."]),
        ] {
            let marks = passages.enumerated().map { ["chapter": 0, "start": $0 * 400, "end": $0 * 400 + $1.utf8.count, "words": $1, "made": 1_700_000_000_000 + $0] as [String: Any] }
            try write(["highlights": marks], "library/highlights/\(id(title)).json")
        }
        let now = Date.now.timeIntervalSinceReferenceDate
        func source(_ kind: String, _ name: String, _ problem: String? = nil) -> [String: Any] {
            ["id": kind, "name": name, "kind": kind, "destination": "automatic", "automatic": false, "sendProgress": false, "lastAdded": 2, "lastCheck": now]
                .merging(problem.map { ["problem": $0] } ?? [:]) { $1 }
        }
        func notebook(_ id: String, _ title: String, _ author: String, _ marks: [[String: Any]]) -> [String: Any] {
            ["id": id, "title": title, "author": author, "marks": marks]
        }
        var catalog: [String: Any] = ["connections": [source("readwise", "Readwise"), source("raindrop", "Raindrop", "Raindrop didn’t answer. Try again later.")]]
        catalog["references"] = Dictionary(uniqueKeysWithValues: ["Walking", "Self-Reliance", "Walden"].map {
            ($0, ["connection": "readwise", "itemID": id($0), "progress": 0.2, "tags": ["Essays", "Walking and nature"]] as [String: Any])
        }.filter { !($0.1["itemID"] as? String ?? "").isEmpty })
        catalog["notebooks"] = [
            "sea": notebook("sea", "The Edge of the Sea", "Rachel Carson", [["id": "1", "text": "The shore is an ancient world, for as long as there has been an earth and sea there has been this place of the meeting of land and water.", "note": "Return to this at low tide."], ["id": "2", "text": "The shore has a dual nature."]]),
            "walk": notebook("walk", "A Philosophy of Walking and Other Ways of Paying Attention", "Frédéric Gros", [["id": "3", "text": "Walking is not a sport."]]),
        ]
        catalog["destinations"] = [String: String]()
        catalog["channels"] = [String: String]()
        catalog["defaults"] = [String: String]()
        try write(catalog, "sources.json")
    }

    /// `film.sh keys`: what a hardware keyboard types and closes, in keys.txt. Needs INKLING_DELIGHT_ACCESS=1.
    @MainActor func keys(_ app: XCUIApplication, into out: URL) throws {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var notes = ""
        func escape(_ name: String, shuts part: XCUIElement) {
            // access.m presses it: XCUITest's own never arrives.
            try? "escape".write(to: out.appending(path: "ask"), atomically: true, encoding: .utf8)
            notes += "Escape, \(name): \(part.waitForNonExistence(timeout: 3) ? "closed" : "still open")\n"
            try? notes.write(to: out.appending(path: "keys.txt"), atomically: true, encoding: .utf8)
        }
        /// Twice, so a sheet closed by its key also opens again.
        func sheet(_ id: String, _ part: XCUIElement) {
            for _ in 0..<2 {
                if id == "ask" { openAsk(app) } else { app.buttons[id].firstMatch.tap() }
                if id == "filter" { openExtraFilters(app) }
                guard part.waitForExistence(timeout: 5) else { notes += "\(id): did not open\n"; return }
                usleep(700_000)
                escape(id, shuts: part)
            }
        }
        let link = app.textFields["link"]
        app.buttons["add"].firstMatch.tap()
        guard link.waitForExistence(timeout: 5) else { return XCTFail("no Save Link") }
        app.typeKey("a", modifierFlags: [])
        notes += "typed: \(link.value ?? "")\n"
        escape("save link", shuts: link)
        if link.exists { app.buttons["Cancel"].firstMatch.tap() }
        sheet("filter", app.buttons["filter-unread"])
        app.buttons["open-profile"].firstMatch.tap()
        if app.buttons["hub-edit-tabs"].waitForExistence(timeout: 5) {
            sheet("hub-edit-tabs", app.buttons["edit-archive"])
            app.buttons["profile-sources"].tap()
            if app.buttons["source-add-readwise"].waitForExistence(timeout: 5) { sheet("source-add-readwise", app.buttons["source-help"]) }
            app.buttons["BackButton"].firstMatch.tap()
            usleep(900_000)
        }
        if app.buttons["edit-archive"].exists { app.buttons["Done"].firstMatch.tap() }
        app.buttons["BackButton"].firstMatch.tap()
        app.buttons["tab-library"].tap()
        guard row(app, "Walden").waitForExistence(timeout: 5) else { return XCTFail("no Library") }
        row(app, "Walden").tap()
        if app.buttons["appearance"].waitForExistence(timeout: 8) {
            sheet("contents", app.descendants(matching: .any)["PopoverDismissRegion"].firstMatch)
            sheet("appearance", app.buttons["appearance-mode"])
            app.buttons["listen"].tap()
            if app.buttons["listening-speed"].waitForExistence(timeout: 5) { sheet("listening-speed", app.buttons["voice-design"]) }
        }
        sheet("ask", app.buttons["ask-close"])
        try notes.write(to: out.appending(path: "keys.txt"), atomically: true, encoding: .utf8)
    }

    @MainActor func tour(_ app: XCUIApplication, wanted: Set<String>, into out: URL) throws {
        func part(_ name: String) -> Bool { wanted.contains("tour") || wanted.contains("tour-\(name)") }
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var notes = "", count = 0
        let tabs = app.otherElements["tab-bar"]
        let screen = app.frame
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }

        func still(_ name: String) {
            usleep(900_000)
            count += 1
            let file = String(format: "%02d-%@", count, name)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: out.appending(path: "\(file).png"))
            if ProcessInfo.processInfo.environment["INKLING_DELIGHT_ACCESS"]?.isEmpty == false {
                // access.m answers from inside the app.
                try? file.write(to: out.appending(path: "ask"), atomically: true, encoding: .utf8)
                for _ in 0..<50 where !FileManager.default.fileExists(atPath: out.appending(path: "\(file).tree").path) { usleep(100_000) }
                try? app.debugDescription.write(to: out.appending(path: "\(file).xcui"), atomically: true, encoding: .utf8)
            }
            guard let root = try? app.snapshot() else { return }
            func walk(_ node: XCUIElementSnapshot, inside: CGRect) {
                let seen = node.frame.intersection(inside)
                let controls: Set<XCUIElement.ElementType> = [.button, .switch, .textField, .menuItem, .slider]
                if node.identifier == "tab-bar" { return }
                if controls.contains(node.elementType), !seen.isNull, seen.width > 1, seen.height > 1,
                   node.frame.width < 43.9 || node.frame.height < 43.9 {
                    notes += "\(file): \(node.identifier) “\(node.label)” \(Int(node.frame.minX)),\(Int(node.frame.minY)) \(Int(node.frame.width))x\(Int(node.frame.height))\n"
                }
                for child in node.children { walk(child, inside: node.elementType == .collectionView || node.elementType == .scrollView ? seen : inside) }
            }
            walk(root, inside: screen)
        }
        /// Taps `element`, scrolling down to it first when large text has pushed it off the screen.
        @discardableResult func tap(_ element: XCUIElement, _ name: String) -> Bool {
            guard element.waitForExistence(timeout: 4) else { notes += "\(name): not there\n"; return false }
            for _ in 0..<8 where !element.isHittable || tabs.exists && element.frame.maxY > tabs.frame.minY && !tabs.frame.contains(element.frame) {
                at(0.5, 0.65).press(forDuration: 0.05, thenDragTo: at(0.5, 0.4), withVelocity: 500, thenHoldForDuration: 0.1)
                usleep(300_000)
            }
            guard element.isHittable else { notes += "\(name): can't be reached\n"; return false }
            element.tap()
            usleep(600_000)
            return true
        }
        // Swift's Search and Cancel have a name and no identifier.
        let words = ["list-search": "Search", "cancel": "Cancel"]
        func press(_ id: String) -> Bool {
            if id == "ask" { openAsk(app); return app.buttons["ask-close"].waitForExistence(timeout: 5) }
            let named = app.buttons[id].firstMatch
            return tap(named.exists ? named : app.buttons[words[id] ?? id].firstMatch, id)
        }
        func tab(_ name: String) {
            guard tabs.waitForExistence(timeout: 4) else { notes += "tab \(name): not there\n"; return }
            tabs.buttons[name].tap()
            usleep(700_000)
        }
        func back() {
            let button = app.buttons.matching(identifier: "BackButton").allElementsBoundByIndex.first { $0.isHittable } ?? app.navigationBars.buttons.element(boundBy: 0)
            button.tap()
            usleep(800_000)
        }
        /// Taps 21 pt from the middle of `button` each way, where a finger may still land, and says which
        /// don't count. `open` brings its page up and `gone` is true once it has worked.
        func reach(_ name: String, _ button: () -> XCUIElement, open: () -> Void, gone: () -> Bool) {
            var missed: [String] = []
            for (side, dx, dy) in [("left", -21.0, 0.0), ("right", 21, 0), ("top", 0, -21), ("bottom", 0, 21)] {
                let f = button().frame
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX + dx, dy: f.midY + dy)).tap()
                usleep(900_000)
                if gone() { open() } else { missed.append(side) }
            }
            notes += "\(name) \(button().frame): a tap 21 pt out misses at \(missed.isEmpty ? "no side" : missed.joined(separator: ", "))\n"
        }
        func lower(_ name: String) {
            at(0.5, 0.75).press(forDuration: 0.05, thenDragTo: at(0.5, 0.2), withVelocity: 900, thenHoldForDuration: 0.1)
            still(name)
        }
        func bars() { if !app.buttons["appearance"].isHittable { at(0.98, 0.5).tap(); usleep(700_000) } }

        if part("lists") {
        still("inbox")
        lower("inbox-lower")
        at(0.5, 0.3).press(forDuration: 0.01, thenDragTo: at(0.5, 0.9), withVelocity: .fast, thenHoldForDuration: 0)
        usleep(900_000)
        if press("list-search") { still("inbox-search"); _ = press("close-search") }
        if press("filter") {
            openExtraFilters(app)
            still("inbox-narrow")
            at(0.5, 0.2).tap()
            usleep(700_000)
        }
        if press("add") {
            still("save-link")
            _ = press("cancel")
        }
        let walking = row(app, "Walking")
        if walking.isHittable {
            let f = walking.frame
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.maxX - 40, dy: f.midY))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.maxX - 200, dy: f.midY)), withVelocity: 300, thenHoldForDuration: 0.05)
            still("row-swipe")
            at(0.5, 0.5).press(forDuration: 0.05, thenDragTo: at(0.5, 0.45), withVelocity: 260, thenHoldForDuration: 0.05)
            usleep(700_000)
            walking.press(forDuration: 1)
            still("row-menu")
            at(0.5, 0.95).tap()
            usleep(900_000)
        }
        if press("ask") { still("ask-list"); _ = press("ask-close") }
        tab("Library")
        still("library")
        if press("list-search") { still("library-search"); _ = press("close-search") }
        tab("Writing")
        still("writing")
        tab("Inbox")
        }

        if part("reader") {
        if tap(row(app, "Walking"), "Walking") {
            still("article")
            lower("article-folded")
            bars()
            back()
        }

        tab("Library")
        if tap(row(app, "Walden"), "Walden") {
            still("book")
            if press("contents") { still("contents"); at(0.5, 0.09).tap(); usleep(700_000) }
            bars()
            if press("appearance") {
                still("appearance")
                at(0.5, 0.75).press(forDuration: 0.05, thenDragTo: at(0.5, 0.35), withVelocity: 500, thenHoldForDuration: 0.1)
                still("appearance-lower")
                at(0.5, 0.09).tap()
                usleep(800_000)
            }
            bars()
            if press("place") { still("details"); lower("details-lower")
                at(0.5, 0.3).press(forDuration: 0.05, thenDragTo: at(0.5, 0.85), withVelocity: 900, thenHoldForDuration: 0.1)
                usleep(900_000)
                if app.buttons["close-reading-details"].exists { _ = press("close-reading-details") }
            }
            bars()
            if press("ask") {
                still("ask-book")
                let field = app.descendants(matching: .any).matching(identifier: "ask-field").firstMatch
                if field.waitForExistence(timeout: 3) {
                    field.tap()
                    field.typeText("What does Walden say about simplicity?")
                    still("ask-typing")
                    _ = press("ask-send")
                    _ = app.buttons["citation-1"].waitForExistence(timeout: 15)
                    still("ask-answer")
                }
                _ = press("ask-close")
            }
            bars()
            if press("listen") {
                still("listen")
                if press("listening-speed") {
                    still("voice")
                    for page in ["voice-design", "voice-cast", "voice-words", "voice-book"] where press(page) {
                        still(page)
                        _ = press("voice-back")
                    }
                    _ = press("close-voice-settings")
                }
                _ = press("stop-listening")
            }
            bars()
            back()
        }

        }

        if part("writing") {
        tab("Writing")
        if tap(app.buttons["doc-On Keeping a Quiet Desk"].firstMatch, "draft") {
            still("draft")
            if press("writing-appearance") { still("draft-appearance"); at(0.5, 0.09).tap(); usleep(800_000) }
            at(0.45, 0.35).tap()
            still("draft-typing")
            if app.buttons["Done"].firstMatch.exists { app.buttons["Done"].firstMatch.tap(); usleep(700_000) }
            if press("ask") {
                still("draft-ask")
                if press("suggest-fixGrammar"), app.buttons["review-use"].waitForExistence(timeout: 15) {
                    still("review")
                    _ = press("accept-rest")
                }
            }
            back()
        }

        }

        func top() {
            at(0.5, 0.25).press(forDuration: 0.05, thenDragTo: at(0.5, 0.9), withVelocity: .fast, thenHoldForDuration: 0)
            usleep(900_000)
        }
        func search(_ name: String) {
            guard press("profile-search-toggle") else { return }
            still(name)
            _ = press("profile-search-toggle")
        }
        if part("profile") {
            tab("Inbox")
            if press("open-profile") {
                still("profile")
                lower("profile-lower")
                top()
                if app.buttons["profile-archive"].exists {
                    reach("Back", { app.buttons.matching(identifier: "BackButton").allElementsBoundByIndex.first { $0.isHittable } ?? app.navigationBars.buttons.element(boundBy: 0) },
                          open: { _ = press("profile-archive") }, gone: { app.buttons["profile-archive"].isHittable })
                }
                if app.buttons["profile-archive"].isHittable == false { back() }
                for page in ["profile-activity", "profile-appearance", "profile-highlights", "profile-archive", "profile-provider", "profile-sources"] {
                    top()
                    guard press(page) else { continue }
                    still(page)
                    if page == "profile-highlights" {
                        search("highlights-search")
                        if press("imported-highlights") {
                            still("notebooks")
                            if press("notebook") { still("notebook"); back() }
                            back()
                        }
                    }
                    if page == "profile-archive" { search("archive-search") }
                    if page == "profile-sources" {
                        if press("source-open-readwise") {
                            still("source-items")
                            if press("source-tags") { still("source-tags"); _ = press("Cancel") }
                            let item = row(app, "Self-Reliance")
                            if item.isHittable {
                                item.swipeLeft()
                                if app.buttons["Archive"].firstMatch.waitForExistence(timeout: 1) { app.buttons["Archive"].firstMatch.tap() }
                                still("source-items-undo")
                                if !app.buttons["undo-archive"].isHittable { notes += "undo-archive: can't be reached over a source\n" }
                                lower("source-items-archived")
                                top()
                            }
                            if press("source-search") { still("source-items-search"); _ = press("close-search") }
                            if press("source-settings") { still("source-settings"); lower("source-settings-lower"); _ = press("Done") }
                            back()
                        }
                        if press("source-add-notion") { still("source-setup"); lower("source-setup-lower"); _ = press("Cancel") }
                        if press("sources-routing") { still("routing"); lower("routing-lower"); _ = press("Done") }
                    }
                    lower("\(page)-lower")
                    back()
                }
                if press("hub-edit-tabs") { still("tabs"); lower("tabs-lower"); _ = press("Done") }
                back()
            }
        }
        if part("account") {
            tab("Inbox")
            if press("open-profile"), press("sign-in-google") {
                _ = app.buttons["profile-newsletters"].waitForExistence(timeout: 15)
                sleep(1)
                still("profile-signed-in")
                lower("profile-signed-in-lower")
                top()
                if press("settings") {
                    still("account")
                    lower("account-lower")
                    lower("account-end")
                    top(); top()
                    if press("readwise-connect") { still("account-token") }
                    if press("sign-out") { still("sign-out"); _ = press("Cancel") }
                    back()
                }
                if press("profile-newsletters") {
                    still("newsletters")
                    lower("newsletters-lower")
                    lower("newsletters-end")
                    back()
                }
                back()
                still("inbox-waiting")
                if press("open-profile"), press("settings"), press("sign-out") {
                    app.alerts.buttons["Sign out"].firstMatch.tap()
                    sleep(1)
                    still("account-signed-out")
                }
            }
        }
        try notes.write(to: out.appending(path: "notes.txt"), atomically: true, encoding: .utf8)
    }
}
