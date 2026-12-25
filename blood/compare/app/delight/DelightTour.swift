import InklingCore
import XCTest

/// A still of every screen, and each control under 44 pt, for the settings the clips don't cover:
/// `film.sh tour` with INKLING_DELIGHT_DARK, _PAPER, _TEXT, _CONTRAST or _PHONE. It walks on past
/// anything it can't reach and writes that down, so one lost button doesn't hide the other screens.
extension PhoneSnapshots {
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
                app.buttons[id].firstMatch.tap()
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
            sheet("appearance", app.buttons["tone-sepia"])
            app.buttons["listen"].tap()
            if app.buttons["listening-speed"].waitForExistence(timeout: 5) { sheet("listening-speed", app.buttons["voice-design"]) }
        }
        sheet("ask", app.buttons["ask-close"])
        try notes.write(to: out.appending(path: "keys.txt"), atomically: true, encoding: .utf8)
    }

    @MainActor func tour(_ app: XCUIApplication, into out: URL) throws {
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
            let named = app.buttons[id].firstMatch
            return tap(named.exists ? named : app.buttons[words[id] ?? id].firstMatch, id)
        }
        func tab(_ name: String) {
            guard tabs.waitForExistence(timeout: 4) else { notes += "tab \(name): not there\n"; return }
            tabs.buttons[name].tap()
            usleep(700_000)
        }
        func back() { app.navigationBars.buttons.element(boundBy: 0).tap(); usleep(800_000) }
        func lower(_ name: String) {
            at(0.5, 0.75).press(forDuration: 0.05, thenDragTo: at(0.5, 0.2), withVelocity: 900, thenHoldForDuration: 0.1)
            still(name)
        }
        func bars() { if !app.buttons["appearance"].isHittable { at(0.98, 0.5).tap(); usleep(700_000) } }

        still("inbox")
        lower("inbox-lower")
        at(0.5, 0.3).press(forDuration: 0.01, thenDragTo: at(0.5, 0.9), withVelocity: .fast, thenHoldForDuration: 0)
        usleep(900_000)
        if press("list-search") { still("inbox-search"); _ = press("close-search") }
        if press("filter") { still("inbox-narrow"); at(0.5, 0.2).tap(); usleep(700_000) }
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
        if tap(row(app, "Walking"), "Walking") {
            still("article")
            lower("article-folded")
            bars()
            back()
        }

        tab("Library")
        still("library")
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

        tab("Writing")
        still("writing")
        if tap(app.buttons["doc-On Keeping a Quiet Desk"].firstMatch, "draft") {
            still("draft")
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

        tab("Inbox")
        if press("open-profile") {
            still("profile")
            lower("profile-lower")
            at(0.5, 0.25).press(forDuration: 0.05, thenDragTo: at(0.5, 0.9), withVelocity: .fast, thenHoldForDuration: 0)
            usleep(900_000)
            for page in ["profile-activity", "profile-appearance", "profile-highlights", "profile-archive", "profile-newsletters", "profile-provider", "profile-sources", "profile-account"]
            where app.buttons[page].exists && press(page) {
                still(page)
                if page != "profile-sources" { lower("\(page)-lower") }
                else if press("source-add-readwise") {
                    still("source-setup")
                    lower("source-setup-lower")
                    _ = press("Cancel")
                    lower("\(page)-lower")
                }
                back()
            }
            if press("hub-edit-tabs") { still("tabs"); lower("tabs-lower"); _ = press("Done") }
            notes += "profile rows: " + app.buttons.allElementsBoundByIndex.map(\.identifier).joined(separator: ", ") + "\n"
        }
        try notes.write(to: out.appending(path: "notes.txt"), atomically: true, encoding: .utf8)
    }
}
