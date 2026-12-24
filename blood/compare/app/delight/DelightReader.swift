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

        guard wants("chapter-step", "tone-first", "tone-twice", "type-fast", "face-change", "note-reference", "selection-highlight", "bars-fast") else { return }
        app.otherElements["tab-bar"].buttons["Library"].tap()
        func open(_ title: String) {
            let book = row(app, title)
            shown(book)
            book.tap()
            shown(appearance)
            usleep(700_000)
        }
        open("Walden")

        // Night asked for as Appearance opens for the first time, while the wash gets ready.
        if wants("tone-first") {
            let look = at(appearance), night = on(0.86, 0.675)
            try film("tone-first") {
                Finger.taps([look, night], apart: 0.7, in: self)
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
