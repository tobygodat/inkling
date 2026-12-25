import XCTest

/// Reader moves beyond the fixed suite: quick second taps, turns, notes, highlights and pictures.
/// Film them by name with film.sh.
extension PhoneSnapshots {
    @MainActor func filmReader(
        _ app: XCUIApplication, wanted: Set<String>,
        spot: @escaping (XCUIElement) -> XCUICoordinate, norm: @escaping (CGFloat, CGFloat) -> XCUICoordinate,
        film: (String, () throws -> Void) throws -> Void
    ) throws {
        let appearance = app.buttons["appearance"]
        let above = norm(0.5, 0.14)
        func shown(_ element: XCUIElement, line: Int = #line) {
            XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 10), "line \(line): \(element)")
        }
        func at(_ element: XCUIElement) -> CGPoint { CGPoint(x: element.frame.midX, y: element.frame.midY) }
        let screen = app.frame.size
        func on(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: screen.width * x, y: screen.height * y) }
        func wants(_ clips: String...) -> Bool { !wanted.isDisjoint(with: clips) }

        // Going into a page and turning back before it lands, then in again.
        if wants("page-turn-reversed") {
            let item = row(app, "Walking")
            shown(item)
            let into = at(item), back = CGPoint(x: 36, y: 84)
            try film("page-turn-reversed") {
                for pair in [[into, back], [into], [back, into]] {
                    Finger.taps(pair, apart: 0.12, in: self)
                    usleep(800_000)
                }
                // Drawn back partway and let go at rest, so the page comes back.
                norm(0.15, 0.5).press(forDuration: 0.02, thenDragTo: norm(0.5, 0.5), withVelocity: 700, thenHoldForDuration: 0.2)
                usleep(700_000)
            }
            shown(appearance)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            shown(item)
        }

        // A link's page looked at before it is saved, a link inside that, Back, and a note.
        if wants("link-preview") {
            let server = try SharedPageServer()
            defer { server.stop() }
            for _ in 0..<50 where server.port == nil { usleep(50_000) }
            server.restore()
            app.buttons["add"].firstMatch.tap()
            let field = app.textFields["link"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText("http://127.0.0.1:\(try XCTUnwrap(server.port))/guide")
            app.buttons["save"].tap()
            let item = row(app, "Reading the shore")
            shown(item)
            usleep(800_000)
            item.tap()
            shown(appearance)
            usleep(600_000)
            shown(app.links["tidal pools"].firstMatch)
            let link = at(app.links["tidal pools"].firstMatch), note = at(app.links["1"].firstMatch)
            let close = app.buttons["close-reference"].firstMatch
            try film("link-preview") {
                Finger.taps([link], apart: 1.6, in: self)
                spot(close).tap()
                usleep(700_000)
                Finger.taps([note], apart: 1, in: self)
                let source = app.staticTexts["reference-note"].links["Notes from the tidal pools"].firstMatch
                shown(source)
                spot(source).tap()
                usleep(1_200_000)
                app.navigationBars.buttons["Back"].firstMatch.tap()
                usleep(700_000)
                spot(close).tap()
                usleep(600_000)
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            shown(app.otherElements["tab-bar"])
        }

        // Pictures arriving under a flick.
        if wants("reader-pictures") {
            let item = row(app, "Walking")
            shown(item)
            item.tap()
            shown(appearance)
            usleep(500_000)
            try film("reader-pictures") {
                for _ in 0..<3 {
                    norm(0.5, 0.75).press(forDuration: 0.01, thenDragTo: norm(0.5, 0.25), withVelocity: .fast, thenHoldForDuration: 0)
                    usleep(900_000)
                }
            }
            if !appearance.isHittable { norm(0.5, 0.5).tap(); shown(appearance) }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            shown(app.otherElements["tab-bar"])
        }

        guard wants("chapter-step", "tone-first", "tone-twice", "type-fast", "face-change", "note-reference", "selection-highlight", "bars-fast", "mark-spots", "mark-change", "mark-long-book", "details-passage") else { return }
        app.otherElements["tab-bar"].buttons["Library"].tap()
        func open(_ title: String) {
            let book = row(app, title)
            shown(book)
            book.tap()
            shown(appearance)
            usleep(700_000)
        }
        open("Walden")

        // A word held under the picture, in the line after it and the ones below: each picks the word touched.
        if wants("mark-spots") {
            let empty = on(0.98, 0.3)
            try film("mark-spots") {
                for y in [0.655, 0.69, 0.72, 0.752, 0.784] {
                    let word = on(0.35, y)
                    Finger.send([.drag([(word, 0), (word, 0.8)])], in: self)
                    usleep(900_000)
                    Finger.taps([empty], apart: 0.5, in: self)
                }
            }
            if !appearance.isHittable { Finger.taps([empty], apart: 0.6, in: self); shown(appearance) }
        }

        // A passage stretched by its handle, highlighted, then taken off again.
        if wants("mark-change", "details-passage") {
            func item(_ name: String) -> XCUIElement {
                app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).firstMatch
            }
            func hold(_ word: CGPoint) { Finger.send([.drag([(word, 0), (word, 0.8)])], in: self) }
            let word = on(0.35, 0.72)
            try film("mark-change") {
                hold(word)
                XCTAssertTrue(item("Highlight").waitForExistence(timeout: 5))
                usleep(400_000)
                // The end handle, at the foot of the selected word.
                let end = CGPoint(x: screen.width * 0.355, y: screen.height * 0.735)
                Finger.send([.drag([(end, 0), (end, 0.15), (CGPoint(x: end.x + 120, y: end.y + 56), 0.9), (CGPoint(x: end.x + 120, y: end.y + 56), 1.2)])], in: self)
                XCTAssertTrue(item("Highlight").waitForExistence(timeout: 5))
                usleep(500_000)
                item("Highlight").tap()
                usleep(1_000_000)
                hold(word)
                if item("Remove Highlight").waitForExistence(timeout: 3) {
                    usleep(400_000)
                    item("Remove Highlight").tap()
                }
                usleep(1_000_000)
            }
            if wants("details-passage") {
                hold(word)
                XCTAssertTrue(item("Highlight").waitForExistence(timeout: 5))
                item("Highlight").tap()
                usleep(600_000)
                app.textViews["reader"].swipeUp(velocity: .fast)
                usleep(900_000)
                if !appearance.isHittable { norm(0.98, 0.6).tap(); shown(appearance) }
                let place = app.buttons["place"]
                try film("details-passage") {
                    spot(place).tap()
                    let passage = app.buttons["passage"].firstMatch
                    shown(passage)
                    usleep(500_000)
                    spot(passage).tap()
                    usleep(900_000)
                }
            }
            if !appearance.isHittable { norm(0.98, 0.6).tap(); shown(appearance) }
        }

        // A long book. Looking anything up there reads all of it, so its menu is touched where it stands.
        if wants("mark-long-book") {
            app.navigationBars.buttons.element(boundBy: 0).tap()
            let long = row(app, "Pride and Prejudice")
            shown(long)
            Finger.taps([at(long)], apart: 2.5, in: self)
            let word = on(0.35, 0.6)
            try film("mark-long-book") {
                for _ in 0..<2 {
                    Finger.send([.drag([(word, 0), (word, 0.8)])], in: self)
                    usleep(900_000)
                    Finger.taps([CGPoint(x: 62, y: word.y - 52)], apart: 1.8, in: self)
                }
            }
            Finger.taps([CGPoint(x: 36, y: 84)], apart: 0.8, in: self)
            open("Walden")
        }

        // Night asked for as Appearance opens for the first time. After 0.7 s of stillness the
        // simulator stalls for 0.1 s whatever the app does, so this waits longer.
        if wants("tone-first") {
            let look = at(appearance), night = on(0.86, 0.675)
            try film("tone-first") {
                Finger.taps([look, night], apart: 1.1, in: self)
                usleep(1_200_000)
            }
            above.tap()
            shown(appearance)
        }

        // The bars asked for and sent away again before they arrive.
        try film("bars-fast") {
            // Beside the words, and far enough apart not to be a double tap.
            let high = on(0.98, 0.3), low = on(0.98, 0.7)
            for pair in [[high, low], [high], [low, high]] {
                Finger.taps(pair, apart: 0.1, in: self)
                usleep(800_000)
            }
        }
        if !appearance.isHittable { norm(0.98, 0.6).tap(); shown(appearance) }

        if wants("note-reference") {
            let mark = app.textViews["reader"].links["1"].firstMatch
            shown(mark)
            let note = at(mark)
            try film("note-reference") {
                Finger.taps([note], apart: 0.8, in: self)
                let close = app.buttons["close-reference"].firstMatch
                shown(close)
                usleep(600_000)
                spot(close).tap()
                usleep(600_000)
            }
        }

        if wants("tone-twice") {
            appearance.tap()
            let sepia = app.buttons["tone-sepia"]
            shown(sepia)
            usleep(500_000)
            let first = at(sepia), second = at(app.buttons["tone-night"]), last = at(app.buttons["tone-auto"])
            try film("tone-twice") {
                Finger.taps([first, second], apart: 0.12, in: self)
                usleep(900_000)
                Finger.taps([last], apart: 0, in: self)
                usleep(900_000)
            }
            above.tap()
            shown(appearance)
        }

        if wants("type-fast", "face-change") {
            let look = at(appearance)
            appearance.tap()
            let size = app.buttons["Increase Size"]
            shown(size)
            usleep(500_000)
            let steps = [size, app.buttons["Decrease Size"], app.buttons["Increase Line height"], app.buttons["Decrease Line height"]].map(at)
            let menu = app.buttons["reader-face"], face = at(menu)
            menu.tap()
            let choice = app.buttons["Avenir Next"].firstMatch
            shown(choice)
            usleep(500_000)
            let other = at(choice)
            app.buttons.matching(NSPredicate(format: "label == %@", "Source Serif 4")).firstMatch.tap()
            usleep(500_000)
            above.tap()
            shown(appearance)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            // Deep in a long book, where a new size could move the reader's line. Looking anything up
            // there has XCTest read the whole book on the main thread, so the points come from Walden.
            let long = row(app, "Pride and Prejudice")
            shown(long)
            let book = at(long)
            Finger.taps([book], apart: 2, in: self)
            Finger.taps([look], apart: 1, in: self)
            try film("type-fast") {
                for step in steps {
                    Finger.taps([step, step, step], apart: 0.12, in: self)
                    usleep(700_000)
                }
            }
            try film("face-change") {
                Finger.taps([face], apart: 0.8, in: self)
                Finger.taps([other], apart: 1, in: self)
            }
            Finger.taps([on(0.5, 0.14)], apart: 0.8, in: self)
            Finger.taps([CGPoint(x: 36, y: 84)], apart: 0.8, in: self)
            open("Walden")
        }

        // The next chapter and the one before, from Contents' arrows.
        if wants("chapter-step") {
            let contents = app.buttons["contents"]
            try film("chapter-step") {
                for name in ["Next Chapter", "Previous Chapter"] {
                    contents.tap()
                    let step = app.buttons[name].firstMatch
                    shown(step)
                    usleep(400_000)
                    spot(step).tap()
                    usleep(900_000)
                }
            }
            shown(appearance)
        }

        if wants("selection-highlight") {
            let item = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Highlight")).firstMatch
            try film("selection-highlight") {
                norm(0.35, 0.74).press(forDuration: 0.8)
                XCTAssertTrue(item.waitForExistence(timeout: 5))
                usleep(400_000)
                item.tap()
                usleep(1_000_000)
                // Holding the picture lifts it, and letting go leaves the bars alone.
                norm(0.5, 0.52).press(forDuration: 0.8)
                usleep(600_000)
            }
        }
        if !appearance.isHittable { norm(0.98, 0.6).tap(); shown(appearance) }
        app.otherElements["tab-bar"].buttons["Inbox"].tap()
        XCTAssertTrue(app.navigationBars["Inbox"].waitForExistence(timeout: 5))
    }
}
