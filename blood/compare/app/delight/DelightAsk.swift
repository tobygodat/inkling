import XCTest

/// Ask and edits at a real model's pace. Film them by name with film.sh and INKLING_FAKE_DELAY_MS=60.
extension PhoneSnapshots {
    @MainActor func openAsk(_ app: XCUIApplication) {
        let reference = app.buttons["ask"]
        if reference.exists { reference.tap(); return }
        let active = app.otherElements["tab-bar"].buttons.matching(NSPredicate(format: "selected == YES")).firstMatch
        XCTAssertTrue(active.wait(for: \.isHittable, toEqual: true, timeout: 5))
        active.press(forDuration: 0.8)
        let ask = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Ask'")).firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        ask.tap()
    }

    @MainActor func filmAsk(
        _ app: XCUIApplication, data: String, wanted: Set<String>, film: (String, () throws -> Void) throws -> Void
    ) throws {
        func wants(_ clips: String...) -> Bool { !wanted.isDisjoint(with: clips) }
        guard wants("ask-wait", "ask-twice", "ask-fails", "edit-wait", "edit-stop", "edit-fails") else { return }
        continueAfterFailure = true
        let (send, close) = (app.buttons["ask-send"], app.buttons["ask-close"])
        let field = app.descendants(matching: .any).matching(identifier: "ask-field").firstMatch
        let fix = app.buttons["suggest-fixGrammar"], problem = app.staticTexts["ask-problem"]
        func pause(_ seconds: Double) { usleep(useconds_t(seconds * 1_000_000)) }
        func shown(_ element: XCUIElement, line: Int = #line) {
            XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 20), "line \(line): \(element)")
        }
        func tap(_ element: XCUIElement) { Finger.taps([CGPoint(x: element.frame.midX, y: element.frame.midY)], apart: 0, in: self) }
        /// The wait before the first word, and what goes wrong.
        func next(_ wait: Int, _ fault: String = "") throws { try Data("\(wait) \(fault)".utf8).write(to: URL(filePath: "\(data)/fake.txt")) }
        func compose(_ question: String) {
            openAsk(app)
            shown(field)
            pause(0.7)
            field.tap()
            field.typeText(question)
            shown(send)
        }
        func leave() { close.tap(); pause(0.8) }

        if wants("edit-wait", "edit-stop", "edit-fails") {
            app.otherElements["tab-bar"].buttons["Writing"].tap()
            let doc = app.buttons["doc-On Keeping a Quiet Desk"].firstMatch
            shown(doc)
            doc.tap()
            pause(0.8)
            /// Once Ask has an answer it offers this only with the keyboard.
            func offer() {
                openAsk(app)
                if !fix.waitForExistence(timeout: 1.5) { field.tap() }
                shown(fix)
                pause(0.5)
            }
            if wants("edit-fails") {
                try film("edit-fails") {
                    for fault in ["cut", "key"] {
                        try next(500, fault)
                        offer()
                        tap(fix)
                        pause(2.8)
                    }
                }
                if close.isHittable { leave() }
            }
            try next(1200)
            // Cancelled while it waits, and asked again.
            if wants("edit-stop") {
                try film("edit-stop") {
                    offer()
                    tap(fix)
                    pause(0.9)
                    tap(app.buttons["Cancel"])
                    pause(0.9)
                    shown(app.otherElements["tab-bar"].buttons["Writing"])
                }
            }
            if wants("edit-wait") {
                offer()
                try film("edit-wait") {
                    tap(fix)
                    shown(app.buttons["review-use"])
                    pause(1.2)
                }
            }
            let back = app.buttons["Back to draft"]
            if back.isHittable { tap(back); pause(0.8) }
            app.otherElements["tab-bar"].buttons["Inbox"].tap()
            pause(0.8)
        }

        // A wait, the first words, the rest and its sources.
        if wants("ask-wait") {
            try next(1500)
            compose("What does Walden say about simplicity?")
            try film("ask-wait") {
                tap(send)
                shown(app.buttons["citation-1"])
                pause(1.2)
            }
            leave()
        }
        // Sent with two quick taps, over an answer with sources, then stopped and sent again.
        if wants("ask-twice") {
            try next(1500)
            compose("What is a pond?")
            let at = CGPoint(x: send.frame.midX, y: send.frame.midY)
            try film("ask-twice") {
                Finger.taps([at, at], apart: 0.25, in: self)
                pause(0.6)
                XCTAssertTrue(app.otherElements["ask-pending"].exists, "A second tap leaves the question alone")
                tap(send)
                pause(0.8)
                XCTAssertEqual(field.value as? String, "What is a pond?")
                tap(send)
                XCTAssertTrue(app.otherElements["ask-pending"].waitForExistence(timeout: 5))
                XCTAssertTrue(app.otherElements["ask-pending"].waitForNonExistence(timeout: 30))
                pause(0.8)
            }
            leave()
        }
        // No connection, one that drops halfway, and no key. The question comes back each time.
        if wants("ask-fails") {
            compose("What is a pond?")
            try film("ask-fails") {
                for fault in ["offline", "cut", "key"] {
                    try next(500, fault)
                    tap(send)
                    XCTAssertTrue(app.otherElements["ask-pending"].waitForNonExistence(timeout: 30))
                    pause(0.6)
                    shown(problem)
                    XCTAssertEqual(field.value as? String, "What is a pond?", fault)
                    pause(0.8)
                }
            }
            leave()
        }
    }
}
