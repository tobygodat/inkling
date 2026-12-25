import XCTest

/// Profile, Settings, the forms and the tab bar. Film them by name with film.sh.
/// Name `forms-account` last or alone: it signs in to the fake server.
extension PhoneSnapshots {
    @MainActor func filmProfile(
        _ app: XCUIApplication, wanted: Set<String>, data: String,
        film: (String, () throws -> Void) throws -> Void
    ) throws {
        let screen = app.frame.size
        let tabs = app.otherElements["tab-bar"]
        func wants(_ clips: String...) -> Bool { !wanted.isDisjoint(with: clips) }
        func shown(_ element: XCUIElement, line: Int = #line) {
            XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 10), "line \(line): \(element)")
        }
        func at(_ element: XCUIElement) -> CGPoint { CGPoint(x: element.frame.midX, y: element.frame.midY) }
        func on(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: screen.width * x, y: screen.height * y) }
        func rest(_ seconds: Double) { usleep(useconds_t(seconds * 1_000_000)) }
        func tap(_ points: CGPoint..., apart: Double = 0.12) { Finger.taps(points, apart: apart, in: self) }
        func drag(_ points: [(CGPoint, TimeInterval)]) { Finger.send([.drag(points)], in: self) }
        let back = CGPoint(x: 36, y: 84)
        func leave() { tap(back); rest(0.8) }
        func profile() {
            let button = app.navigationBars.buttons["open-profile"]
            shown(button)
            tap(at(button))
            shown(app.buttons["profile-activity"])
            rest(0.7)
        }
        func reveal(_ element: XCUIElement) {
            for _ in 0..<4 where element.frame.maxY > screen.height - 100 {
                drag([(on(0.5, 0.7), 0), (on(0.5, 0.7), 0.05), (on(0.5, 0.45), 0.4), (on(0.5, 0.45), 0.6)])
                rest(0.4)
            }
        }
        /// Pulls down from the title, waits, and lets go where the sheet comes back.
        func halfway(_ y: CGFloat, x: CGFloat = 0.5, by distance: CGFloat) {
            let from = on(x, y), to = CGPoint(x: from.x, y: from.y + distance)
            drag([(from, 0), (from, 0.05), (to, 0.4), (to, 0.75)])
            rest(0.7)
        }

        if wants("profile-quick") {
            let button = app.navigationBars.buttons["open-profile"]
            shown(button)
            let open = at(button), library = at(tabs.buttons["Library"]), inbox = at(tabs.buttons["Inbox"])
            try film("profile-quick") {
                tap(open); rest(0.7)
                tap(back, open, apart: 0.1); rest(0.9)
                if app.buttons["profile-activity"].exists { tap(back, library, apart: 0.1) } else { tap(library) }
                rest(0.9)
                tap(inbox); rest(0.7)
            }
        }
        if wants("profile-held") {
            profile()
            let edge = CGPoint(x: 2, y: screen.height * 0.5), half = on(0.55, 0.5), near = on(0.1, 0.5)
            try film("profile-held") {
                drag([(edge, 0), (edge, 0.05), (half, 0.35), (half, 0.6), (near, 0.9), (near, 1.1)]); rest(0.7)
                drag([(edge, 0), (edge, 0.05), (half, 0.35), (half, 0.6), (on(0.9, 0.5), 0.75)]); rest(0.9)
            }
        }
        if wants("profile-tabs") {
            let library = at(tabs.buttons["Library"]), inbox = at(tabs.buttons["Inbox"])
            profile()
            let look = at(app.buttons["profile-appearance"])
            try film("profile-tabs") {
                tap(library); rest(0.8)
                tap(at(app.navigationBars.buttons["open-profile"])); rest(0.8)
                tap(look); rest(0.8)
                tap(inbox); rest(0.8)
            }
        }
        if wants("profile-book") {
            profile()
            tap(at(app.buttons["profile-archive"]))
            let item = row(app, "Resistance to Civil Government")
            shown(item)
            rest(0.6)
            let open = at(item)
            try film("profile-book") {
                tap(open); rest(1.3)
                tap(back); rest(1.1)
                shown(item)
                tap(open); rest(1.3)
                let edge = on(0.02, 0.5)
                drag([(edge, 0), (edge, 0.05), (on(0.5, 0.5), 0.35), (on(0.5, 0.5), 0.6), (on(0.9, 0.5), 0.75)]); rest(1.1)
            }
            shown(item)
            leave(); leave()
        }
        if wants("toggles-twice") {
            profile()
            let tabsRow = app.buttons["hub-edit-tabs"]
            shown(tabsRow)
            tap(at(tabsRow))
            shown(app.switches["tab-labels"])
            rest(0.7)
            let names = at(app.switches["tab-labels"]), feel = at(app.switches["tab-haptics"])
            try film("toggles-twice") {
                tap(names, names, apart: 0.1); rest(0.8)
                tap(names); rest(0.7)
                tap(names); rest(0.7)
                tap(feel, feel, apart: 0.1); rest(0.7)
            }
            tap(at(app.buttons["Done"])); rest(0.8)
            leave()
        }
        if wants("pins-fast") {
            profile()
            tap(at(app.buttons["hub-edit-tabs"]))
            shown(app.buttons["edit-archive"])
            rest(0.7)
            let archive = at(app.buttons["edit-archive"]), sources = at(app.buttons["edit-sources"])
            try film("pins-fast") {
                tap(archive, archive, apart: 0.12); rest(0.8)
                tap(archive, sources, apart: 0.15); rest(0.8)
                tap(archive, sources, apart: 0.15); rest(0.8)
            }
            tap(at(app.buttons["Done"])); rest(0.8)
            leave()
        }
        if wants("pin-tabs", "pin-menu", "pin-book") {
            profile()
            tap(at(app.buttons["hub-edit-tabs"]))
            let archive = app.buttons["edit-archive"]
            shown(archive)
            if archive.label.contains("not pinned") { tap(at(archive)); rest(0.6) }
            tap(at(app.buttons["Done"])); rest(0.8)
            leave()
            let pinned = tabs.buttons["Archive"], look = tabs.buttons["Appearance"]
            shown(pinned)
            let a = at(pinned), l = at(look), inbox = at(tabs.buttons["Inbox"]), library = at(tabs.buttons["Library"])
            if wants("pin-tabs") {
                try film("pin-tabs") {
                    tap(a); rest(0.7)
                    tap(inbox); rest(0.7)
                    tap(l); rest(0.7)
                    tap(a); rest(0.7)
                    tap(library, a, inbox, l, apart: 0.12); rest(0.7)
                    tap(inbox); rest(0.6)
                }
            }
            if wants("pin-book") {
                tap(a)
                let item = row(app, "Resistance to Civil Government")
                shown(item)
                rest(0.6)
                let open = at(item)
                try film("pin-book") {
                    tap(open); rest(1.3)
                    tap(back); rest(1.1)
                    if item.exists { tap(open) } else { tap(a, open, apart: 0.6) }
                    rest(1.3)
                    let edge = on(0.02, 0.5)
                    drag([(edge, 0), (edge, 0.05), (on(0.5, 0.5), 0.35), (on(0.5, 0.5), 0.6), (on(0.9, 0.5), 0.75)]); rest(1.1)
                }
                shown(item)
                tap(inbox); rest(0.7)
                shown(app.navigationBars["Inbox"].buttons["open-profile"])
            }
            if wants("pin-menu") {
                try film("pin-menu") {
                    drag([(a, 0), (a, 0.8)]); rest(0.4)
                    let remove = app.buttons["Remove from Tab Bar"]
                    shown(remove)
                    tap(at(remove)); rest(1.2)
                }
            } else {
                drag([(a, 0), (a, 0.8)]); rest(0.6)
                tap(at(app.buttons["Remove from Tab Bar"])); rest(1)
            }
        }
        if wants("appearance-form", "appearance-switches") {
            profile()
            tap(at(app.buttons["profile-appearance"]))
            shown(app.buttons["tone-sepia"])
            rest(0.7)
            let dark = at(app.buttons["appearance-mode-2"]), light = at(app.buttons["appearance-mode-1"])
            let roomy = at(app.buttons["list-density-1"]), tight = at(app.buttons["list-density-0"])
            let sepia = at(app.buttons["tone-sepia"]), auto = at(app.buttons["tone-auto"]), sage = at(app.buttons["tone-sage"])
            let more = at(app.buttons["step-0-1"]), less = at(app.buttons["step-0-0"])
            try film("appearance-form") {
                tap(roomy, tight, apart: 0.12); rest(0.6)
                tap(sepia, sage, auto, apart: 0.12); rest(0.6)
                tap(more, more, less, less, apart: 0.1); rest(0.6)
                tap(dark); rest(0.7)
                tap(light); rest(0.7)
            }
            let line = app.switches["reader-progress"].firstMatch, match = app.switches["match-paper"].firstMatch
            reveal(match)
            if wants("appearance-switches") {
                let one = at(line), two = at(match)
                try film("appearance-switches") {
                    tap(one, one, apart: 0.1); rest(0.7)
                    tap(two, two, apart: 0.1); rest(0.7)
                    tap(one); rest(0.6)
                    tap(one); rest(0.6)
                }
            }
            leave(); leave()
        }
        if wants("form-provider") {
            profile()
            tap(at(app.buttons["profile-provider"]))
            shown(app.buttons["provider-1"])
            rest(0.7)
            let key = CGPoint(x: screen.width * 0.4, y: app.buttons["provider-1"].frame.midY + 102)
            let gemini = at(app.buttons["provider-1"]), claude = at(app.buttons["provider-0"])
            try film("form-provider") {
                tap(gemini, claude, apart: 0.12); rest(0.6)
                tap(key); rest(0.8)
                app.typeText("abc"); rest(0.5)
                drag([(on(0.5, 0.45), 0), (on(0.5, 0.45), 0.05), (on(0.5, 0.75), 0.4), (on(0.5, 0.75), 0.6)]); rest(0.8)
                shown(app.buttons["provider-save"])
                tap(at(app.buttons["provider-save"])); rest(0.7)
            }
            let remove = app.buttons["provider-remove"]
            if remove.exists { tap(at(remove)); rest(0.5) }
            leave(); leave()
        }
        if wants("sheets-halfway", "form-setup") {
            profile()
            if wants("sheets-halfway") {
                try film("sheets-halfway") {
                    tap(at(app.buttons["hub-edit-tabs"])); rest(0.8)
                    halfway(0.09, by: 110)
                    tap(at(app.buttons["Done"])); rest(0.8)
                    tap(at(app.buttons["profile-sources"])); rest(0.8)
                    let routing = app.buttons["sources-routing"]
                    reveal(routing)
                    tap(at(routing)); rest(0.9)
                    let top = app.navigationBars["Where saves go"].frame.midY / screen.height
                    halfway(top, by: 110)
                    halfway(top, by: 330)
                }
                if app.buttons["Done"].exists { tap(at(app.buttons["Done"])); rest(0.8) }
                leave()
            }
            if wants("form-setup") {
                tap(at(app.buttons["profile-sources"]))
                let notion = app.buttons["source-add-notion"]
                shown(notion)
                rest(0.7)
                let open = at(notion)
                try film("form-setup") {
                    tap(open); rest(0.9)
                    tap(CGPoint(x: screen.width * 0.4, y: app.navigationBars["Notion"].frame.maxY + 34)); rest(0.9)
                    app.typeText("ab\n"); rest(0.6)
                    let top = app.navigationBars["Notion"].frame.midY / screen.height
                    halfway(top, by: 110)
                    tap(at(app.buttons["Cancel"])); rest(0.9)
                }
                leave()
            }
            leave()
        }
        if wants("form-search") {
            profile()
            tap(at(app.buttons["profile-archive"]))
            let toggle = app.buttons["profile-search-toggle"]
            shown(toggle)
            rest(0.7)
            let find = at(toggle)
            try film("form-search") {
                tap(find); rest(0.9)
                app.typeText("re"); rest(0.6)
                tap(find); rest(0.9)
                tap(find, find, apart: 0.15); rest(0.9)
            }
            leave(); leave()
        }
        if wants("forms-account") {
            let letter = Data("<html><body><article><h1>Letters</h1><p>Hello.</p></article></body></html>".utf8)
            let held = [("ana@shore.example", "Letters from the Shore"), ("mara@field.example", "Field Notes Weekly")].map { address, name in
                ["address": address, "verified": true, "name": name, "subject": name, "html": String(decoding: letter, as: UTF8.self)] as [String: Any]
            }
            try JSONSerialization.data(withJSONObject: ["documents": [:], "files": [:], "held": held, "incoming": []] as [String: Any])
                .write(to: URL(filePath: "\(data)/fake-server.json"))
            profile()
            tap(at(app.buttons["sign-in-google"]))
            let newsletters = app.buttons["profile-newsletters"]
            XCTAssertTrue(newsletters.waitForExistence(timeout: 10))
            rest(1.2)
            try film("forms-account") {
                tap(at(newsletters)); rest(1.2)
                let approve = app.buttons["approve-ana@shore.example"]
                shown(approve)
                tap(at(approve)); rest(1)
                tap(back); rest(0.8)
                tap(at(app.buttons["settings"])); rest(1)
                tap(at(app.buttons["readwise-connect"])); rest(0.6)
                tap(at(app.secureTextFields["readwise-token-field"])); rest(0.8)
                app.typeText("token"); rest(0.4)
                tap(at(app.buttons["readwise-submit"])); rest(1)
                let feed = app.textFields["feed-url-field"]
                tap(at(feed)); rest(0.9)
                app.typeText("daringfireball.net/feeds/main\n"); rest(1.4)
            }
            leave(); leave()
        }
    }
}
