import XCTest

/// Additional proof, separate from the unchanged shipping journeys.
nonisolated final class WriterFiles: XCTestCase {
    @MainActor func testRoundTrip() throws {
        let parent = try XCTUnwrap(ProcessInfo.processInfo.environment["INKLING_SNAP_DATA"])
        for (name, text) in [("bom", "\u{feff}Desk\n\nRiver"), ("nul", "Desk\n\nRi\0ver"), ("crlf", "Desk\r\n\r\nRiver\r\n")] {
            let base = URL(fileURLWithPath: parent).appendingPathComponent(name)
            let folder = base.appendingPathComponent("documents")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let path = folder.appendingPathComponent("draft.md")
            try Data(text.utf8).write(to: path)
            let app = XCUIApplication()
            app.launchEnvironment = ["INKLING_DATA_DIR": base.path, "INKLING_SNAPSHOTS":"YES", "INKLING_FAKE_AI":"1"]
            app.launch()
            let tab = app.otherElements["tab-bar"].buttons["Writing"]
            XCTAssertTrue(tab.waitForExistence(timeout: 10))
            tab.tap()
            let doc = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'doc-'")).firstMatch
            XCTAssertTrue(doc.waitForExistence(timeout: 6))
            doc.tap()
            let editor = app.textViews["editor"]
            XCTAssertTrue(editor.waitForExistence(timeout: 6))
            editor.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.45)).tap()
            editor.typeText("z")
            app.buttons["done-typing"].tap()
            app.terminate()
            let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".md") }
            XCTAssertEqual(left, [], name)
            XCTAssertEqual(try Data(contentsOf: base.appendingPathComponent("drafts-moved/draft.md")), Data(text.utf8), "\(name): the draft it was is kept")
            let writing = base.appendingPathComponent("Writing")
            let files = try FileManager.default.contentsOfDirectory(atPath: writing.path).filter { $0.hasSuffix(".md") }
            XCTAssertEqual(files.count, 1, name)
            var bytes = try Data(contentsOf: writing.appendingPathComponent(XCTUnwrap(files.first)))
            let i = try XCTUnwrap(bytes.firstIndex(where: { $0 == 122 || $0 == 90 }), name)
            bytes.remove(at: i)
            XCTAssertEqual(Array(bytes), Array(text.utf8), name)
            print("iPhone roundtrip", name, files.count, bytes.count)
        }
    }

    @MainActor func testLifecycle() throws {
        let parent = try XCTUnwrap(ProcessInfo.processInfo.environment["INKLING_SNAP_DATA"])
        let base = URL(fileURLWithPath: parent).appendingPathComponent("phone-exits")
        let folder = base.appendingPathComponent("documents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent("draft.md")
        try Data("Desk".utf8).write(to: path)
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_DATA_DIR": base.path, "INKLING_SNAPSHOTS":"YES", "INKLING_FAKE_AI":"1", "INKLING_WRITER_EXITS":"1"]
        app.launch()
        let tab = app.otherElements["tab-bar"].buttons["Writing"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.tap()
        let doc = app.buttons["doc-Desk"]
        XCTAssertTrue(doc.waitForExistence(timeout: 6))
        doc.tap()
        let editor = app.textViews["editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        editor.tap()
        let report = base.appendingPathComponent("phone-exits.txt")
        for _ in 0..<60 where !FileManager.default.fileExists(atPath: report.path) { usleep(100_000) }
        let log = try String(contentsOf: report, encoding: .utf8)
        print(log)
        XCTAssertEqual(log.components(separatedBy: "pending true kept true").count, 7, log)
        XCTAssertEqual(try String(contentsOf: base.appendingPathComponent("Writing/Desk.md"), encoding: .utf8), "Deskinkinkinkにほんにほんにほん")
        app.terminate()
    }

    @MainActor func testAutosaveWhileTyping() throws {
        let parent = try XCTUnwrap(ProcessInfo.processInfo.environment["INKLING_SNAP_DATA"])
        let base = URL(fileURLWithPath: parent).appendingPathComponent("continuous-typing")
        let folder = base.appendingPathComponent("documents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent("draft.md")
        let original = "# Desk\n\nFirst watch "
        try Data(original.utf8).write(to: path)
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_DATA_DIR": base.path, "INKLING_SNAPSHOTS":"YES", "INKLING_FAKE_AI":"1"]
        app.launch()
        defer { app.terminate() }
        let tab = app.otherElements["tab-bar"].buttons["Writing"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.tap()
        app.buttons["doc-Desk"].tap()
        let editor = app.textViews["editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.45)).tap()
        let text = String(repeating: "northbound ", count: 32)
        editor.typeText(text)
        let note = base.appendingPathComponent("Writing/Desk.md")
        let saved = try String(contentsOf: note, encoding: .utf8)
        let kept = try FileManager.default.contentsOfDirectory(atPath: base.appendingPathComponent("Folders").path).filter { $0.hasPrefix("Inkling-swap-") }
        print("replaced files kept while typing:", kept.count)
        XCTAssertLessThanOrEqual(kept.count, 7, "Typing must not pile up copies of the note")
        XCTAssertTrue(saved.hasPrefix(original + "northbound "), "Continuous typing must reach disk before Done or an idle pause")
        XCTAssertTrue((original + text).hasPrefix(saved))
        app.buttons["done-typing"].tap()
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), original + text)
    }

    @MainActor func testClearDraftSearch() throws {
        let parent = try XCTUnwrap(ProcessInfo.processInfo.environment["INKLING_SNAP_DATA"])
        let base = URL(fileURLWithPath: parent).appendingPathComponent("clear-search")
        let folder = base.appendingPathComponent("documents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("# Desk".utf8).write(to: folder.appendingPathComponent("draft.md"))
        let app = XCUIApplication()
        app.launchEnvironment = ["INKLING_DATA_DIR": base.path, "INKLING_SNAPSHOTS":"YES", "INKLING_FAKE_AI":"1"]
        app.launch()
        defer { app.terminate() }
        let tab = app.otherElements["tab-bar"].buttons["Writing"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.tap()
        let doc = app.buttons["doc-Desk"]
        XCTAssertTrue(doc.waitForExistence(timeout: 6))
        app.navigationBars["Writing"].buttons["Search"].tap()
        let field = app.textFields["list-search"]
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        field.typeText("zzz")
        XCTAssertTrue(doc.waitForNonExistence(timeout: 4))
        let clear = app.buttons["clear-draft-search"]
        XCTAssertTrue(clear.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(clear.frame.height, 43.999)
        clear.tap()
        XCTAssertTrue(doc.waitForExistence(timeout: 4))
        XCTAssertTrue(field.exists)
        app.buttons["close-search"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 4))
    }
}
