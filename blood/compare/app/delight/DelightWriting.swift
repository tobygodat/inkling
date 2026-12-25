import XCTest

/// Writing and reviewing moves beyond the fixed suite. Film them by name with film.sh.
extension PhoneSnapshots {
    /// 20,000 words, and a page of headings and lists, in the drafts before the app opens.
    func seedDrafts(at dir: String, wanted: Set<String>) throws {
        let docs = URL(filePath: "\(dir)/documents")
        if !wanted.isDisjoint(with: ["write-long", "write-long-probe"]) {
            var body = "# Twenty Thousand\n\n"
            for paragraph in 0..<400 {
                if paragraph % 40 == 39 { body += "## Part \(paragraph / 40 + 1)\n\n" }
                body += (0..<50).map { $0 % 9 == 4 ? "**river**" : "light" }.joined(separator: " ") + "\n\n"
            }
            try Data(body.utf8).write(to: docs.appending(path: "long.md"))
        }
    }

    @MainActor func filmWriting(
        _ app: XCUIApplication, data: String, wanted: Set<String>,
        spot: @escaping (XCUIElement) -> XCUICoordinate, norm: @escaping (CGFloat, CGFloat) -> XCUICoordinate,
        film: (String, () throws -> Void) throws -> Void
    ) throws {
        func wants(_ clips: String...) -> Bool { !wanted.isDisjoint(with: clips) }
        guard wants("write-type", "write-keyboard", "write-lines", "write-format", "write-undo", "write-select", "write-long", "write-long-probe",
                    "write-new", "write-delete", "write-blocked", "review-fast", "review-steps", "review-all") else { return }
        // One clip going wrong leaves the others to be filmed.
        continueAfterFailure = true
        let screen = app.frame.size
        func on(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: screen.width * x, y: screen.height * y) }
        func at(_ element: XCUIElement) -> CGPoint { CGPoint(x: element.frame.midX, y: element.frame.midY) }
        func shown(_ element: XCUIElement, line: Int = #line) {
            XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 12), "line \(line): \(element)")
        }
        let editor = app.textViews["editor"], done = app.buttons["Done"]
        let back = on(0.09, 0.105), right = on(0.915, 0.105)
        func pause(_ seconds: Double) { usleep(useconds_t(seconds * 1_000_000)) }
        func tap(_ point: CGPoint) { Finger.taps([point], apart: 0, in: self) }
        func open(_ title: String) {
            let doc = app.buttons["doc-\(title)"].firstMatch
            shown(doc)
            doc.tap()
            shown(app.buttons["writing-appearance"])
            pause(0.6)
        }
        func leave() { tap(back); pause(0.9) }
        app.otherElements["tab-bar"].buttons["Writing"].tap()
        pause(0.7)

        // The keyboard over the line that was touched, and gone again.
        if wants("write-type") {
            open("On Keeping a Quiet Desk")
            try film("write-type") {
                tap(on(0.5, 0.80))
                pause(1.0)
                editor.typeText(" and the oak holds it still")
                pause(1.2)
                tap(right)
                pause(1.0)
            }
            leave()
        }
        // The keyboard sent away as it comes, asked back as it goes, and pulled down with the page.
        if wants("write-keyboard") {
            open("On Keeping a Quiet Desk")
            try film("write-keyboard") {
                tap(on(0.5, 0.35))
                pause(0.25)
                tap(right)
                pause(0.15)
                tap(on(0.5, 0.35))
                pause(1.0)
                Finger.send([.drag([(on(0.5, 0.45), 0), (on(0.5, 0.45), 0.05), (on(0.5, 0.80), 0.5), (on(0.5, 0.95), 0.7)])], in: self)
                pause(1.2)
                if done.exists { tap(right) }
                pause(0.8)
            }
            leave()
        }
        // New lines at the foot of a draft, past the edge of the keyboard.
        if wants("write-lines") {
            open("Field Notes from the Coast")
            try film("write-lines") {
                tap(on(0.5, 0.62))
                pause(0.9)
                editor.typeText("\nA third line\nA fourth line\n\nThe wind came round to the west before dark and the glass fell.\nA sixth\nA seventh\nAn eighth\nA ninth")
                pause(1.2)
                tap(right)
                pause(0.9)
            }
            leave()
        }
        if wants("write-format") {
            open("Reading List for Winter")
            try film("write-format") {
                tap(on(0.5, 0.62))
                pause(0.8)
                editor.typeText("\n\n## Later\n\nRead **slowly** and *twice*.\n\n- one\n- two\n\n> quoted")
                pause(0.7)
                for _ in 0..<3 { editor.typeKey("z", modifierFlags: .command); pause(0.3) }
                editor.typeKey("z", modifierFlags: [.command, .shift])
                pause(0.7)
                tap(right)
                pause(0.8)
            }
            leave()
        }
        // Undo takes back what was typed, not a letter of it.
        // XCUITest's keyboard is undone a letter at a time, in a plain text view too.
        if wants("write-undo") {
            open("Reading List for Winter")
            try film("write-undo") {
                tap(on(0.5, 0.29))
                pause(0.9)
                app.typeText(" Leave the lamp on")
                pause(1.0)
                app.typeText(" and the door shut")
                pause(1.0)
                for _ in 0..<2 {
                    // Three fingers across, as a hand asks for it.
                    Finger.send([0.35, 0.45, 0.55].map { y in .drag([(on(0.75, y), 0), (on(0.75, y), 0.03), (on(0.25, y), 0.2)]) }, in: self)
                    pause(1.0)
                }
                tap(right)
                pause(0.8)
            }
            leave()
        }
        if wants("write-select") {
            open("On Keeping a Quiet Desk")
            try film("write-select") {
                tap(on(0.35, 0.30))
                pause(0.9)
                Finger.taps([on(0.35, 0.30), on(0.35, 0.30)], apart: 0.06, in: self)
                pause(0.9)
                let copy = app.menuItems["Copy"]
                if copy.waitForExistence(timeout: 2) { copy.tap() }
                pause(0.5)
                editor.typeText("table")
                pause(0.7)
                tap(right)
                pause(0.8)
            }
            leave()
        }
        if wants("write-long", "write-long-probe") {
            open("Twenty Thousand")
            let probe = ProcessInfo.processInfo.environment["INKLING_PROBE_OUT"]
            func typing(_ words: String) {
                tap(on(0.4, 0.35))
                pause(1.2)
                app.typeText(words)
                pause(1.5)
            }
            try film("write-long") {
                typing("the light held over the river ")
                tap(right)
                pause(1.0)
                for _ in 0..<3 { norm(0.5, 0.8).press(forDuration: 0.01, thenDragTo: norm(0.5, 0.2), withVelocity: .fast, thenHoldForDuration: 0); pause(0.4) }
                pause(3)
                typing("and the water held it back ")
                tap(right)
                pause(1.0)
            }
            if wants("write-long-probe"), let probe {
                tap(on(0.4, 0.35))
                pause(1.5)
                try? FileManager.default.removeItem(atPath: probe)
                for ch in "the light held over the river and the light held the light held over the river and the light held  " { app.typeText(String(ch)) }
                pause(1.5)
                tap(right)
                pause(1.0)
            }
            leave()
        }
        // A draft begun, left, and thrown away with its row.
        if wants("write-new") {
            let new = app.buttons["new-document"].firstMatch
            shown(new)
            let newAt = at(new)
            try film("write-new") {
                tap(newAt)
                pause(1.1)
                tap(on(0.4, 0.30))
                pause(0.9)
                app.typeText("# Rain at last\n\nIt began before six.")
                pause(1.2)
                tap(back)
                pause(1.2)
            }
            XCTAssertTrue(app.buttons["doc-Rain at last"].firstMatch.exists, "the new draft is in the list")
        }
        if wants("write-delete") {
            let row = app.buttons["doc-Field Notes from the Coast"].firstMatch
            shown(row)
            let f = row.frame
            func along(_ x: CGFloat) -> CGPoint { CGPoint(x: f.minX + f.width * x, y: f.midY) }
            try film("write-delete") {
                Finger.send([.drag([(along(0.92), 0), (along(0.92), 0.05), (along(0.06), 0.4)])], in: self)
                pause(1.2)
                let undo = app.buttons["undo-delete-doc"]
                if undo.exists { tap(at(undo)) }
                pause(1.2)
            }
            if app.buttons["writing-appearance"].isHittable { leave() }
        }
        // The disk refuses the draft. Nothing may take the words away until it is saved.
        if wants("write-blocked") {
            open("On Keeping a Quiet Desk")
            let docs = "\(data)/documents", files = FileManager.default
            defer { try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: docs) }
            try film("write-blocked") {
                tap(on(0.5, 0.35))
                pause(0.9)
                try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: docs)
                app.typeText(" kept safe")
                pause(1.6)
                tap(back)
                pause(1.2)
                tap(right)
                pause(1.2)
                tap(back)
                pause(1.2)
                Finger.send([.drag([(on(0.02, 0.55), 0), (on(0.02, 0.55), 0.03), (on(0.7, 0.55), 0.3)])], in: self)
                pause(1.2)
                XCTAssertTrue((editor.value as? String)?.contains("kept safe") == true, "the words are still there")
                try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: docs)
                let retry = app.buttons["retry-draft"]
                shown(retry)
                tap(at(retry))
                pause(1.2)
                tap(back)
                pause(1.2)
            }
            let saved = try String(contentsOfFile: "\(docs)/quiet-desk.md", encoding: .utf8)
            XCTAssertTrue(saved.contains("kept safe"), "saved after Retry")
        }

        func review() -> (use: CGPoint, keep: CGPoint, next: CGPoint, last: CGPoint, rest: CGPoint, back: CGPoint) {
            open("On Keeping a Quiet Desk")
            tap(at(app.buttons["ask"]))
            let fix = app.buttons["suggest-fixGrammar"]
            shown(fix)
            pause(0.5)
            tap(at(fix))
            shown(app.buttons["next-change"])
            pause(0.9)
            return (at(app.buttons["review-use"]), at(app.buttons["review-keep"]), at(app.buttons["next-change"]),
                    at(app.buttons["previous-change"]), at(app.buttons["accept-rest"]), at(app.buttons["back-to-draft"]))
        }
        // Next, Use and Keep faster than anything settles, then out.
        if wants("review-fast") {
            let b = review()
            try film("review-fast") {
                Finger.taps([b.next, b.next, b.next, b.last, b.last], apart: 0.09, in: self)
                pause(0.7)
                Finger.taps([b.use, b.keep, b.use, b.use, b.use, b.use], apart: 0.09, in: self)
                pause(1.2)
            }
            leave()
        }
        // One at a time: used, gone back to and undone, kept, then back to the draft.
        if wants("review-steps") {
            let b = review()
            try film("review-steps") {
                tap(b.use); pause(0.7)
                tap(b.last); pause(0.7)
                let undo = app.buttons["review-undo"]
                if undo.exists && undo.isHittable { tap(at(undo)) }
                pause(0.7)
                tap(b.keep); pause(0.7)
                tap(b.next); pause(0.7)
                tap(b.back); pause(1.2)
            }
            leave()
        }
        // Read further down, accept what is left, and the page is where it was.
        if wants("review-all") {
            let b = review()
            try film("review-all") {
                norm(0.5, 0.5).press(forDuration: 0.03, thenDragTo: norm(0.5, 0.25), withVelocity: 500, thenHoldForDuration: 0.1)
                pause(0.7)
                tap(b.rest)
                pause(1.4)
                tap(on(0.5, 0.35))
                pause(1.0)
                app.typeKey("z", modifierFlags: .command)
                pause(0.9)
                tap(right)
                pause(0.8)
            }
            leave()
        }
    }
}
