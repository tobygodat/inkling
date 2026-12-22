import XCTest

/// The tab bar's line, read off the screen: over the tab you are in, as long as what is read of an
/// open page, down at the foot while reading, gone in a draft, and edge to edge over Ask.
extension PhoneSnapshots {
    private enum Ink { case blue, amber, violet }

    @MainActor func testOneLineForTabsReadingAndAsk() throws {
        guard let base = ProcessInfo.processInfo.environment["INKLING_SNAP_DATA"] else { throw XCTSkip("apple/snap.sh sets INKLING_SNAP_DATA") }
        let app = open(data: "\(base)/tab-line")
        let tabs = app.otherElements["tab-bar"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 5))
        let bar = tabs.frame.minY
        let onBar = bar - 2...bar + 4
        let width = app.frame.width

        // Each tap lands while the last is still moving.
        let centers = ["Inbox", "Library", "Writing", "Appearance"].map {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: tabs.buttons[$0].frame.midX, dy: tabs.buttons[$0].frame.midY))
        }
        for tab in [1, 2, 3, 0, 3, 1, 2, 0, 1] { centers[tab].tap() }
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5), "the last tap wins")
        XCTAssertTrue(tabs.buttons["Library"].isSelected)
        sleep(1)
        let mark = try XCTUnwrap(line(.blue, in: onBar), "a blue mark sits on the bar")
        XCTAssertEqual(mark.midX, tabs.buttons["Library"].frame.midX, accuracy: 1.5)
        XCTAssertEqual(mark.width, 34, accuracy: 2)

        centers[0].tap()
        app.buttons["item-An Apology for Idlers"].firstMatch.tap()
        let reader = app.textViews["reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 10))
        sleep(1)
        let opened = try XCTUnwrap(line(.amber, in: onBar), "an open page's line is how much of it is read")
        XCTAssertEqual(opened.minX, 0, accuracy: 1)
        XCTAssertNil(line(.blue, in: onBar))
        reader.swipeUp()
        sleep(1)
        XCTAssertFalse(tabs.exists, "folded tabs are out of VoiceOver's way")
        XCTAssertNil(line(.amber, in: onBar))
        let folded = try XCTUnwrap(line(.amber, in: app.frame.maxY - 40...app.frame.maxY), "folding leaves the line at the foot")
        XCTAssertGreaterThan(folded.width, opened.width + 4, "it follows the reading")
        XCTAssertLessThan(folded.maxY, app.frame.maxY - 14, "clear of the home indicator")
        attach("light-line-folded")
        reader.swipeDown(velocity: .slow)
        XCTAssertTrue(tabs.waitForExistence(timeout: 3))
        sleep(1)
        XCTAssertNotNil(line(.amber, in: onBar), "and it comes back up with the tabs")

        app.buttons["reader-ask"].tap()
        let panel = app.otherElements["ask-panel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 3))
        sleep(1)
        XCTAssertFalse(tabs.exists)
        let edge = try XCTUnwrap(line(.violet, in: panel.frame.minY - 24...panel.frame.minY), "the line is the composer's top edge")
        XCTAssertEqual(edge.width, width, accuracy: 2)
        attach("light-line-ask")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        XCTAssertTrue(tabs.waitForExistence(timeout: 3))
        sleep(1)
        XCTAssertNotNil(line(.amber, in: onBar), "closing Ask gives the page its line back")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let prompt = app.buttons["ask-bar"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        sleep(1)
        let returned = try XCTUnwrap(line(.blue, in: onBar))
        XCTAssertEqual(returned.midX, tabs.buttons["Inbox"].frame.midX, accuracy: 1.5)
        prompt.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 3))
        XCTAssertFalse(prompt.isHittable, "the composer covers the page's prompt")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        XCTAssertTrue(prompt.wait(for: \.isHittable, toEqual: true, timeout: 3), "and hands it back")

        centers[2].tap()
        app.buttons["doc-On Keeping a Quiet Desk"].tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        for ink in [Ink.blue, .amber, .violet] { XCTAssertNil(line(ink, in: onBar), "a draft has no line") }
        app.terminate()
    }

    /// Where a run of this colour at least four points long is on screen between two heights.
    @MainActor private func line(_ ink: Ink, in rows: ClosedRange<CGFloat>) -> CGRect? {
        let shot = XCUIScreen.main.screenshot().image
        guard let cg = shot.cgImage else { return nil }
        let scale = CGFloat(cg.width) / shot.size.width
        let top = Int((rows.lowerBound * scale).rounded()), bottom = min(cg.height, Int((rows.upperBound * scale).rounded()))
        guard let crop = cg.cropping(to: CGRect(x: 0, y: top, width: cg.width, height: bottom - top)) else { return nil }
        let width = crop.width, height = crop.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &rgba, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
        var found: CGRect?
        for y in 0..<height {
            var start: Int?
            for x in 0...width {
                let i = (y * width + min(x, width - 1)) * 4
                let r = Int(rgba[i]), g = Int(rgba[i + 1]), b = Int(rgba[i + 2])
                let matches = switch ink {
                case .blue: b > r + 60 && g > r + 15
                case .amber: r > b + 60 && g > b + 15
                case .violet: b > g + 50 && r > g + 15
                }
                if x < width, matches { start = start ?? x; continue }
                if let from = start, CGFloat(x - from) >= 4 * scale {
                    let run = CGRect(x: CGFloat(from) / scale, y: CGFloat(top + y) / scale, width: CGFloat(x - from) / scale, height: 1 / scale)
                    found = found?.union(run) ?? run
                }
                start = nil
            }
        }
        return found
    }

    @MainActor private func open(data: String) -> XCUIApplication {
        let given = ProcessInfo.processInfo.environment
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_DATA_DIR": data, "INKLING_FAKE_AI": "1", "INKLING_FAKE_DELAY_MS": "5", "INKLING_APPEARANCE": "light"]
        app.launchEnvironment["INKLING_DEMO"] = given["INKLING_DEMO"]
        app.launchEnvironment["INKLING_FIXTURES"] = given["INKLING_FIXTURES"]
        app.launch()
        return app
    }

    @MainActor private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "iphone-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
