import XCTest

final class Handoff: XCTestCase {
    @MainActor func testDraft() async throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        let stage = try XCTUnwrap(env["INKLING_STAGE"])
        let dir = try XCTUnwrap(env["INKLING_DATA_DIR"])
        let app = XCUIApplication(bundleIdentifier: "com.tobygodat.inkling.bloodproof")
        app.launchEnvironment = ["INKLING_DATA_DIR": dir, "INKLING_FAKE_AI": "1", "INKLING_TEST_SHARE": "1"]
        app.launch()
        defer { app.terminate() }
        let title = stage == "before" ? "Walking" : "Low tide"
        XCTAssertTrue(app.buttons["item-\(title)"].firstMatch.waitForExistence(timeout: 25), app.debugDescription)
        app.buttons["tab-writing"].tap()
        let url = URL(filePath: dir).appending(path: "documents/handoff.md")
        let original = try String(contentsOf: url, encoding: .utf8)
        let heading = try XCTUnwrap(original.split(separator: "\n").first)
        let draft = app.buttons["doc-\(heading.trimmingCharacters(in: CharacterSet(charactersIn: "# ")))"].firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 10), app.debugDescription)
        draft.tap()
        let editor = app.textViews["editor"].firstMatch
        XCTAssertTrue(editor.wait(for: \.isHittable, toEqual: true, timeout: 10))
        XCTAssertEqual(editor.value as? String, original)
        if stage == "return" { return }
        editor.tap()
        let addition = stage == "before" ? "4731" : "8526"
        editor.typeText(addition)
        let edited = try XCTUnwrap(editor.value as? String)
        XCTAssertEqual(edited.utf8.count, original.utf8.count + addition.utf8.count)
        XCTAssertEqual(edited.replacingOccurrences(of: addition, with: ""), original)
        for _ in 0..<100 {
            if try String(contentsOf: url, encoding: .utf8) == edited { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("The editor never saved the complete edit")
    }
}
