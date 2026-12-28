import XCTest

extension FoundationJourney {
    /// `snap.sh` puts the phone itself in this tone.
    private var shareTone: String { ProcessInfo.processInfo.environment["INKLING_SHARE_TONE"] ?? "light" }

    /// Opens inkling with an empty library that reads what the share sheet leaves.
    @MainActor private func shareReader(_ dir: URL) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_DATA_DIR": dir.path, "INKLING_FAKE_AI": "1", "INKLING_APPEARANCE": shareTone,
                                 "INKLING_TEST_SHARE": "1", "INKLING_SNAPSHOTS": "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 15))
        return app
    }

    /// Picks inkling in the system's share sheet.
    @MainActor private func pickInkling(_ host: XCUIApplication) {
        let target = host.descendants(matching: .any).matching(NSPredicate(format: "label == 'inkling qa'")).firstMatch
        if !target.waitForExistence(timeout: 15) {
            let more = host.buttons.matching(NSPredicate(format: "label == 'More' AND identifier != 'MoreMenuButton'")).firstMatch
            XCTAssertTrue(more.exists, host.debugDescription)
            more.tap()
        }
        XCTAssertTrue(target.waitForExistence(timeout: 10), host.debugDescription)
        target.tap()
    }

    /// The card says where it went, and goes by itself.
    @MainActor private func saved(_ host: XCUIApplication, _ words: String, _ picture: String, undo: Bool = false) {
        let card = host.staticTexts[words]
        XCTAssertTrue(card.waitForExistence(timeout: 25), host.debugDescription)
        usleep(300_000)
        capture(picture)
        XCTAssertEqual(cardIsDark(above: card.frame), shareTone == "dark")
        if undo { host.buttons["share-undo"].tap() }
        XCTAssertTrue(card.waitForNonExistence(timeout: 8))
    }

    /// The notes in Writing, as they are on disk.
    private func notes(_ dir: URL) -> [String] {
        var out: [String] = []
        for case let file as URL in FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)! where file.pathExtension == "md" {
            if !file.path.contains("/library/"), let text = try? String(contentsOf: file, encoding: .utf8) { out.append(text) }
        }
        return out.sorted()
    }

    /// The titles in the library, and all the text it holds.
    private func library(_ dir: URL) -> (titles: [String], text: String) {
        let library = dir.appending(path: "library")
        var text = ""
        if let files = FileManager.default.enumerator(at: library, includingPropertiesForKeys: nil) {
            for case let file as URL in files { text += (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
        }
        let data = (try? Data(contentsOf: library.appending(path: "library.json"))) ?? Data()
        let index = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return (((index?["books"] as? [[String: Any]]) ?? []).compactMap { $0["title"] as? String }.sorted(), text)
    }

    /// Waits for inkling to take in what was shared, and checks that this is all there is.
    @MainActor private func holds(_ dir: URL, notes expected: [String], titles: [String]) {
        for _ in 0..<150 where notes(dir) != expected.sorted() || library(dir).titles != titles.sorted() { usleep(200_000) }
        XCTAssertEqual(notes(dir), expected.sorted())
        XCTAssertEqual(library(dir).titles, titles.sorted())
    }

    /// Whether the card is dark, from the screen itself just above its first line.
    @MainActor private func cardIsDark(above words: CGRect) -> Bool {
        let screen = XCUIScreen.main.screenshot().image
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        UIGraphicsPushContext(context)
        context.translateBy(x: 0, y: 1)
        context.scaleBy(x: 1, y: -1)
        screen.draw(at: CGPoint(x: -words.midX, y: -(words.minY - 8)))
        UIGraphicsPopContext()
        return pixel[0] < 128
    }

    /// Short enough to run at the largest text sizes, where the system's sheet hides most of the apps.
    @MainActor func testShareQuote() {
        continueAfterFailure = false
        let source = XCUIApplication(bundleIdentifier: "com.tobygodat.inkling.share-source")
        source.launchEnvironment = ["INKLING_SHARE_URL": "http://127.0.0.1/pools"]
        source.launch()
        XCTAssertTrue(source.buttons["send-quote"].waitForExistence(timeout: 10))
        source.buttons["send-quote"].tap()
        pickInkling(source)
        saved(source, "Saved to Writing", "share-quote-undo", undo: true)
        source.buttons["send-page"].tap()
        pickInkling(source)
        saved(source, "Saved to Inbox and Writing", "share-mixed-undo", undo: true)
        // Neither reached inkling.
        let dir = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        _ = shareReader(dir)
        sleep(5)
        holds(dir, notes: [], titles: [])
    }

    /// Shares from an app with the site down, so an article can only come from its copy.
    @MainActor private func sharing(_ run: (_ dir: URL, _ link: String, _ server: SharedPageServer, _ app: XCUIApplication, _ send: (String, String, String, Bool) -> Void) -> Void) throws {
        continueAfterFailure = false
        let server = try SharedPageServer()
        defer { server.stop() }
        for _ in 0..<100 where server.port == nil { usleep(50_000) }
        let port = try XCTUnwrap(server.port)
        let link = "http://127.0.0.1:\(port)/pools"
        let dir = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        let app = shareReader(dir)
        let source = XCUIApplication(bundleIdentifier: "com.tobygodat.inkling.share-source")
        source.launchEnvironment = ["INKLING_SHARE_URL": link]
        source.launch()
        run(dir, link, server, app) { id, words, picture, undo in
            source.activate()
            XCTAssertTrue(source.buttons[id].waitForExistence(timeout: 10))
            source.buttons[id].tap()
            self.pickInkling(source)
            self.saved(source, words, picture, undo: undo)
            app.activate()
        }
    }

    @MainActor func testSharePageAndNote() throws {
        try sharing { dir, _, _, app, send in
            let title = "Notes from the tidal pools"
            send("send-page", "Saved to Inbox and Writing", "share-mixed-undo", true)
            sleep(3)
            holds(dir, notes: [], titles: [])
            send("send-page", "Saved to Inbox and Writing", "share-mixed", false)
            holds(dir, notes: ["Call Mi\n"], titles: [title])
            XCTAssertTrue(library(dir).text.contains("ninety-one lanterns"))
            XCTAssertTrue(app.buttons["item-\(title)"].waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertFalse(app.buttons["share-retry"].exists)
        }
    }

    /// Picks inkling for something it can't save, and closes the card that says why.
    @MainActor private func refused(_ source: XCUIApplication, _ id: String, _ words: String, _ picture: String) {
        source.activate()
        XCTAssertTrue(source.buttons[id].waitForExistence(timeout: 10))
        source.buttons[id].tap()
        pickInkling(source)
        let card = source.staticTexts[words]
        XCTAssertTrue(card.waitForExistence(timeout: 25), source.debugDescription)
        usleep(300_000)
        capture(picture)
        XCTAssertEqual(cardIsDark(above: card.frame), shareTone == "dark")
        source.buttons["share-cancel"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 8))
    }

    /// One thing that can't be read stops the share before anything is saved, and he can try again.
    @MainActor func testShareUnread() throws {
        try sharing { dir, link, server, app, send in
            let source = XCUIApplication(bundleIdentifier: "com.tobygodat.inkling.share-source")
            refused(source, "send-unread", "Not everything here could be read, so nothing was saved. Try sharing it again.", "share-unread")
            app.activate()
            sleep(3)
            holds(dir, notes: [], titles: [])
            XCTAssertFalse(app.buttons["share-retry"].exists)
            // The system's sheet is still there.
            source.activate()
            pickInkling(source)
            saved(source, "Saved to Writing", "share-unread-again")
            app.activate()
            let guide = link.replacingOccurrences(of: "/pools", with: "/guide")
            holds(dir, notes: ["Call Mi\n\n\(guide)\n"], titles: [])
            server.restore()
            send("send-fallback", "Saved to Inbox", "share-fallback", false)
            holds(dir, notes: ["Call Mi\n\n\(guide)\n"], titles: ["Reading the shore"])
        }
    }

    /// Safari's page without its copy is only its link, and the card says so. An address inkling can't open is not left out.
    @MainActor func testShareIncomplete() throws {
        try sharing { dir, _, server, app, _ in
            let source = XCUIApplication(bundleIdentifier: "com.tobygodat.inkling.share-source")
            let title = "Notes from the tidal pools"
            server.restore()
            source.activate()
            XCTAssertTrue(source.buttons["send-bare"].waitForExistence(timeout: 10))
            source.buttons["send-bare"].tap()
            pickInkling(source)
            XCTAssertTrue(source.staticTexts["Just the link, without any text you selected."].waitForExistence(timeout: 25), source.debugDescription)
            usleep(300_000)
            capture("share-bare")
            XCTAssertTrue(source.staticTexts["Saved to Inbox"].exists)
            XCTAssertTrue(source.buttons["share-undo"].waitForNonExistence(timeout: 14))
            app.activate()
            holds(dir, notes: [], titles: [title])
            refused(source, "send-odd", "inkling can’t save everything here, so nothing was saved. It takes web pages, links and text.", "share-odd")
            app.activate()
            sleep(3)
            holds(dir, notes: [], titles: [title])
            XCTAssertFalse(app.buttons["share-retry"].exists)
        }
    }

    /// Remove takes the share he was asked about, and not one that came while he was asked.
    @MainActor func testShareRemove() throws {
        try sharing { dir, _, _, app, send in
            let retry = app.buttons["share-retry"], remove = app.buttons["share-remove"]
            let alert = app.alerts["Remove this link from the queue?"]
            func ask() {
                XCTAssertTrue(retry.waitForExistence(timeout: 30), app.debugDescription)
                remove.tap()
                XCTAssertTrue(alert.waitForExistence(timeout: 10), app.debugDescription)
            }
            // The site is down.
            send("send-article", "Saved to Inbox", "share-remove-first", false)
            ask()
            usleep(500_000)
            capture("share-remove")
            alert.buttons["Cancel"].tap()
            XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
            XCTAssertTrue(retry.exists)
            // Away and back, inkling tries it again, and it is still the same share.
            ask()
            XCUIApplication(bundleIdentifier: "com.tobygodat.inkling.share-source").activate()
            sleep(1)
            app.activate()
            sleep(3)
            alert.buttons["Remove from queue"].tap()
            XCTAssertTrue(retry.waitForNonExistence(timeout: 10), app.debugDescription)
            app.terminate()
            app.launch()
            sleep(4)
            XCTAssertFalse(retry.exists)
            holds(dir, notes: [], titles: [])
            // Shared again with its page while he is asked, that one stays. The site is still down.
            send("send-article", "Saved to Inbox", "share-remove-second", false)
            ask()
            send("send-page", "Saved to Inbox and Writing", "share-remove-page", false)
            XCTAssertTrue(alert.waitForExistence(timeout: 10), app.debugDescription)
            alert.buttons["Remove from queue"].tap()
            holds(dir, notes: ["Call Mi\n"], titles: ["Notes from the tidal pools"])
            XCTAssertTrue(retry.waitForNonExistence(timeout: 10), app.debugDescription)
        }
    }

    /// A copy that can't be combined with the article he has waits, and neither Retry nor Remove changes that article.
    @MainActor func testShareApart() throws {
        try sharing { dir, _, server, app, send in
            let title = "Notes from the tidal pools"
            let why = "This share couldn’t be combined with your saved copy, which is safe. Remove discards only this share."
            let retry = app.buttons["share-retry"], details = app.buttons["share-failure"], alert = app.alerts["Shared link"]
            @MainActor func kept() {
                holds(dir, notes: ["Call Mi\n"], titles: [title])
                XCTAssertTrue(library(dir).text.contains("ribbon of kelp"))
                XCTAssertFalse(library(dir).text.contains("ninety-one lanterns"))
                XCTAssertTrue(app.buttons["item-\(title)"].exists, app.debugDescription)
            }
            @MainActor func explains(_ picture: String) {
                XCTAssertTrue(retry.waitForExistence(timeout: 30), app.debugDescription)
                usleep(500_000)
                capture(picture)
                for button in [retry, details, app.buttons["share-remove"]] { XCTAssertTrue(button.isHittable, app.debugDescription) }
                details.tap()
                XCTAssertTrue(alert.waitForExistence(timeout: 10), app.debugDescription)
                XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", why)).firstMatch.exists, app.debugDescription)
                usleep(500_000)
                capture("\(picture)-details")
                alert.buttons["Keep for later"].tap()
                XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
            }
            server.restore()
            send("send-article", "Saved to Inbox", "share-apart-first", false)
            holds(dir, notes: [], titles: [title])
            server.disconnect()
            // Safari's copy says something new, and lacks half of what he has.
            send("send-page", "Saved to Inbox and Writing", "share-apart-second", false)
            explains("share-apart")
            kept()
            retry.tap()
            sleep(4)
            XCTAssertTrue(retry.exists)
            kept()
            // At the largest text, after closing the app.
            app.terminate()
            app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
            app.launch()
            explains("share-apart-large")
            app.buttons["share-remove"].tap()
            let remove = app.alerts["Remove this link from the queue?"].buttons["Remove from queue"]
            XCTAssertTrue(remove.waitForExistence(timeout: 10), app.debugDescription)
            remove.tap()
            XCTAssertTrue(retry.waitForNonExistence(timeout: 10), app.debugDescription)
            kept()
        }
    }

    /// Several things at once, as other apps hand them over.
    @MainActor func testShareTogether() throws {
        try sharing { dir, link, server, app, send in
            let guide = link.replacingOccurrences(of: "/pools", with: "/guide")
            send("send-reminders", "Saved to Writing", "share-reminders", false)
            let reminders = "Ask Jo about \(link)\n\nCall Mi\n\n\(guide)\n"
            holds(dir, notes: [reminders], titles: [])
            send("send-items", "Saved to Writing", "share-items", false)
            let items = "Reading the shore\n\nCall Mi\r\nBring notes\r\n\(link)\n\n\(guide)\n"
            holds(dir, notes: [reminders, items], titles: [])
            send("send-reminder", "Saved to Writing", "share-reminder", false)
            let reminder = "Call Mi\n\(guide)\n"
            holds(dir, notes: [reminders, items, reminder], titles: [])
            XCTAssertFalse(app.buttons["share-retry"].exists)
            app.buttons["tab-writing"].tap()
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'doc-Ask Jo about'")).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
            capture("share-together-writing")
            // A link with its own title is only that.
            server.restore()
            send("send-titled", "Saved to Inbox", "share-titled", false)
            holds(dir, notes: [reminders, items, reminder], titles: ["Reading the shore"])
            send("send-list", "2 links saved to Inbox", "share-list", false)
            holds(dir, notes: [reminders, items, reminder], titles: ["Reading the shore", "Notes from the tidal pools"])
        }
    }

    @MainActor func testSafariShare() throws {
        continueAfterFailure = false
        let server = try SharedPageServer()
        defer { server.stop() }
        for _ in 0..<100 where server.port == nil { usleep(50_000) }
        let port = try XCTUnwrap(server.port)
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/members"))
        let dir = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        let app = shareReader(dir)
        server.restore()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCUIDevice.shared.system.open(url)
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 30))
        let title = "The tide book"
        XCTAssertTrue(safari.webViews.staticTexts[title].firstMatch.waitForExistence(timeout: 45), safari.debugDescription)
        func tapCenter(_ element: XCUIElement) {
            let frame = element.frame
            safari.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
        }
        let share = safari.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Share'")).firstMatch
        let tip = safari.staticTexts["View Bookmarks, Share Menu, and Open Tabs"]
        for _ in 0..<3 {
            if share.exists { break }
            if tip.exists { tapCenter(safari.buttons["xmark.circle.fill"]) }
            let menu = safari.buttons["MoreMenuButton"]
            XCTAssertTrue(menu.waitForExistence(timeout: 10), safari.debugDescription)
            tapCenter(menu)
            if share.waitForExistence(timeout: 4) { break }
        }
        XCTAssertTrue(share.exists, safari.debugDescription)
        tapCenter(share)
        // From here on only the page in front of him can give inkling its words.
        server.disconnect()
        pickInkling(safari)
        saved(safari, "Saved to Inbox", "share-page")
        app.activate()
        let article = app.buttons["item-\(title)"]
        XCTAssertTrue(article.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertFalse(app.buttons["share-retry"].exists)
        capture("share-page-saved")
        holds(dir, notes: [], titles: [title])
        let pages = library(dir).text
        XCTAssertTrue(pages.contains("brass instrument"))
        XCTAssertFalse(pages.contains("private-session-value"))
        XCTAssertFalse(pages.contains("getElementById"))
    }

    @MainActor func testShareEverythingElse() throws {
        continueAfterFailure = false
        let server = try SharedPageServer()
        defer { server.stop() }
        for _ in 0..<100 where server.port == nil { usleep(50_000) }
        let port = try XCTUnwrap(server.port)
        let dir = URL(filePath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        let app = shareReader(dir)
        let source = XCUIApplication(bundleIdentifier: "com.tobygodat.inkling.share-source")
        source.launchEnvironment = ["INKLING_SHARE_URL": "http://127.0.0.1:\(port)/pools"]
        source.launch()
        func send(_ id: String) {
            XCTAssertTrue(source.buttons[id].waitForExistence(timeout: 10))
            source.buttons[id].tap()
            pickInkling(source)
        }
        // Taken back, it never reaches inkling.
        send("send-article")
        saved(source, "Saved to Inbox", "share-undo", undo: true)
        // Text with its link is his, whole, and nothing is downloaded.
        send("send-text")
        saved(source, "Saved to Writing", "share-text")
        // Kept through a site that is down, and through closing the app.
        let title = "Notes from the tidal pools"
        send("send-article")
        saved(source, "Saved to Inbox", "share-link")
        app.activate()
        let retry = app.buttons["share-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertFalse(app.buttons["item-\(title)"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(retry.waitForExistence(timeout: 30), app.debugDescription)
        server.restore()
        retry.tap()
        XCTAssertTrue(app.buttons["item-\(title)"].waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(retry.waitForNonExistence(timeout: 5))
        source.activate()
        send("send-several")
        saved(source, "2 links saved to Inbox", "share-several")
        source.activate()
        send("send-quote")
        saved(source, "Saved to Writing", "share-quote")
        app.activate()
        XCTAssertTrue(app.buttons["item-Reading the shore"].waitForExistence(timeout: 30), app.debugDescription)
        holds(dir, notes: ["“The water settles, a shell shifts, and another crab edges out.”\n", "\(title)\nhttp://127.0.0.1:\(port)/pools#crabs\n"], titles: [title, "Reading the shore"])
        app.buttons["tab-writing"].tap()
        let quote = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'doc-“The water settles'")).firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout: 10), app.debugDescription)
        capture("share-quote-saved")
    }
}
