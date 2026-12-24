import InklingCore
import XCTest

private final class NoBookPictures: Fetcher {
    func fetch(url: String) -> Data? { nil }
}

private nonisolated struct Checkpoint: Decodable, Sendable {
    let chapter: Int
    let phase: String
    let run: UUID
    let bytes: Int64
}

extension PhoneSnapshots {
    private func copyVoices(from fixtures: String, to directory: URL) throws {
        let pack = directory.appending(path: "InklingVoices/kokoro-v1")
        try FileManager.default.createDirectory(at: pack, withIntermediateDirectories: true)
        for name in ["model_quantized.onnx", "af_heart.bin", "af_bella.bin", "af_sarah.bin", "am_michael.bin", "am_fenrir.bin"] {
            try FileManager.default.copyItem(at: URL(filePath: fixtures).appending(path: name), to: pack.appending(path: name))
        }
    }

    @MainActor func testChargingBook() throws {
        let env = ProcessInfo.processInfo.environment
        let dir = URL(filePath: try XCTUnwrap(env["INKLING_SNAP_DATA"])).appending(path: "charging")
        let book = URL(filePath: try XCTUnwrap(env["INKLING_FIXTURES"])).appending(path: "walden.epub")
        let item = try Library.open(data: dir.path).addFile(path: book.path)
        XCTAssertGreaterThan(item.chapters, 1)
        if let pack = env["INKLING_KOKORO_FIXTURES"] { try copyVoices(from: pack, to: dir) }

        func openBook(_ app: XCUIApplication) {
            tapTab(app, "Library")
            let title = row(app, "Walden")
            XCTAssertTrue(title.waitForExistence(timeout: 8))
            title.tap()
            XCTAssertTrue(app.buttons["listen"].wait(for: \.isHittable, toEqual: true, timeout: 10))
        }
        func tap(_ label: String, in app: XCUIApplication) {
            let action = app.buttons[label].firstMatch
            XCTAssertTrue(action.wait(for: \.isHittable, toEqual: true, timeout: 8), label)
            action.tap()
        }
        let app = launch(data: dir.path, demo: false, silentSpeech: true, bookPower: true)
        defer { app.terminate() }
        openBook(app)
        app.buttons["listen"].press(forDuration: 1)
        tap("Voice and speed", in: app)
        guard env["INKLING_KOKORO_FIXTURES"] != nil else {
            XCTAssertTrue(app.buttons["download-voices"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["voice-book"].exists)
            return
        }
        tap("voice-book", in: app)
        let original = try XCTUnwrap(Library.open(data: dir.path).items().first)
        tap("prepare-audio", in: app)
        let folder = dir.appending(path: "InklingBookAudio/v1/books")
        let checkpoint: @Sendable () -> Checkpoint? = {
            guard let job = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first,
                  let data = try? Data(contentsOf: job.appending(path: "manifest.json")) else { return nil }
            return try? JSONDecoder().decode(Checkpoint.self, from: data)
        }
        func waitFor(_ predicate: @escaping @Sendable (Checkpoint?) -> Bool) {
            wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in predicate(checkpoint()) }, object: nil)], timeout: 120)
        }
        waitFor { ($0?.bytes ?? 0) > 0 }
        let partial = try XCTUnwrap(checkpoint())
        XCTAssertEqual(partial.phase, "queued")
        shoot("light-reader-preparing")
        app.terminate()

        // Relaunch on power with no reader open. The cursor must come from
        // disk and background preparation must not move the saved bookmark.
        let recovering = launch(data: dir.path, demo: false, silentSpeech: true, bookPower: true)
        waitFor { $0?.phase == "finished" }
        let ready = try XCTUnwrap(checkpoint())
        XCTAssertEqual(ready.run, partial.run)
        XCTAssertEqual(ready.chapter, Int(item.chapters))
        XCTAssertGreaterThan(ready.bytes, partial.bytes)
        let unchanged = try XCTUnwrap(Library.open(data: dir.path).items().first)
        XCTAssertEqual(unchanged.chapter, original.chapter)
        XCTAssertEqual(unchanged.fraction, original.fraction)
        recovering.terminate()

        // Damage only the isolated copy, without changing its byte count.
        // Playback in a new process has no in-memory cache or working model.
        // A cache miss would select System and hide Voice design.
        let model = dir.appending(path: "InklingVoices/kokoro-v1/model_quantized.onnx")
        let handle = try FileHandle(forWritingTo: model)
        try handle.write(contentsOf: Data("bad".utf8))
        try handle.close()
        let offline = launch(data: dir.path, demo: false, silentSpeech: true, bookPower: false)
        defer { offline.terminate() }
        openBook(offline)
        for id in ["listen", "next-sentence", "pause-listening", "listening-speed", "voice-book"] {
            tap(id, in: offline)
        }
        XCTAssertTrue(offline.buttons["remove-audio"].waitForExistence(timeout: 5))
        XCTAssertFalse(offline.buttons["replace-audio"].exists)
        shoot("light-reader-audio-ready")
        tap("voice-back", in: offline)
        tap("voice-design", in: offline)
        offline.sliders["design-warmth"].adjust(toNormalizedSliderPosition: 0.85)
        tap("save-design", in: offline)
        tap("voice-book", in: offline)
        XCTAssertTrue(offline.buttons["replace-audio"].waitForExistence(timeout: 5))
        shoot("light-reader-audio-stale")
        tap("remove-audio", in: offline)
        tap("Delete prepared audio", in: offline)
        waitFor { $0 == nil }
        XCTAssertTrue(offline.buttons["prepare-audio"].waitForExistence(timeout: 5))
    }

    @MainActor func testAudiobookSettings() throws {
        let environment = ProcessInfo.processInfo.environment
        let base = try XCTUnwrap(environment["INKLING_SNAP_DATA"])
        let directory = URL(filePath: base).appending(path: "listen-studio")
        let fixtures = environment["INKLING_KOKORO_FIXTURES"]
        if let fixtures { try copyVoices(from: fixtures, to: directory) }
        let library = try Library.open(data: directory.path)
        let story = """
        <html><head><title>The iron latch</title></head><body><article><h1>The iron latch</h1>
        <p>The iron latch lifted, just a little.</p><p>“Did you lock it?” Finn whispered.</p>
        <p>“Twice,” said Caoimhe. “I checked it twice.”</p>
        <p>Something struck the door, hard enough to shake the glass.</p>
        <p>“Wait,” Caoimhe said, “I know that sound.”</p>
        <p>She opened the door a crack. On the step, in the rain, sat a very small, very wet dog.</p>
        <p>Finn let out a long breath. “Hello, old friend,” he whispered.</p></article></body></html>
        """
        let item = try library.saveArticle(url: "https://latch.example/story", html: story, fetcher: NoBookPictures())
        var app = launch(data: directory.path, demo: false, silentSpeech: true, bookPower: false)
        defer { app.terminate() }

        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 8), id)
            XCTAssertGreaterThanOrEqual(button.frame.height, 43.99, id)
            XCTAssertGreaterThanOrEqual(button.frame.width, 43.99, id)
            button.tap()
        }

        func enter(_ words: String, into id: String) {
            let field = app.textFields[id].firstMatch
            XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 4), id)
            field.tap()
            field.typeText(words)
        }

        func audition(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), id)
            let idle = button.label
            tap(id)
            // Silent previews still synthesize and decode. Wait for the
            // transport to settle before saving an edit or leaving the page.
            XCTAssertTrue(button.wait(for: \.label, toEqual: idle, timeout: 30), id)
            XCTAssertFalse(app.staticTexts["voice-notice"].exists, id)
        }

        tap("item-\(item.title)")
        tap("listen")
        tap("pause-listening")
        tap("listening-speed")
        tap("voice-words")
        enter("Caoimhe", into: "pronunciation-term")
        enter("Keeva", into: "pronunciation-sound")
        audition("audition-pronunciation")
        tap("save-pronunciation")
        let term = app.buttons["pronunciation-Caoimhe"]
        XCTAssertTrue(term.waitForExistence(timeout: 5))
        shoot("light-reader-pronunciations")
        tap("pronunciation-Caoimhe")
        XCTAssertEqual(app.textFields["pronunciation-sound"].value as? String, "Keeva")
        tap("save-pronunciation")
        tap("voice-back")
        if fixtures != nil {
            tap("voice-design")
            for (id, value) in [("warmth", 0.75), ("brightness", 0.65), ("character", 0.3)] {
                let slider = app.sliders["design-\(id)"]
                XCTAssertTrue(slider.wait(for: \.isHittable, toEqual: true, timeout: 5))
                slider.adjust(toNormalizedSliderPosition: value)
            }
            audition("audition-design")
            shoot("light-reader-voice-design")
            enter("Lantern", into: "voice-name")
            tap("save-design")
            tap("voice-cast")
            let toggle = app.switches["use-cast"].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 4))
            toggle.tap()
            tap("cast-finn")
            let michael = app.buttons["Michael"].firstMatch
            XCTAssertTrue(michael.waitForExistence(timeout: 4))
            michael.tap()
            audition("audition-finn")
            shoot("light-reader-cast")
            tap("voice-back")
            tap("voice-book")
            tap("prepare-audio")
            tap("pause-audio")
            XCTAssertTrue(app.buttons["resume-audio"].waitForExistence(timeout: 4))
            shoot("light-reader-book-audio")
            tap("resume-audio")
            tap("cancel-audio")
            XCTAssertTrue(app.buttons["prepare-audio"].waitForExistence(timeout: 4))
            tap("voice-back")
            shoot("light-reader-voice-settings")
            tap("voice-design")
            tap("reset-design")
            tap("saved-designs")
            app.buttons["Lantern"].firstMatch.tap()
            tap("save-design")
        }
        tap("close-voice-settings")
        tap("resume-listening")
        tap("next-sentence")
        tap("stop-listening")
        app.terminate()
        appearance = "dark"
        app = launch(data: directory.path, demo: false, largeType: true, silentSpeech: true, bookPower: false)
        let row = row(app, item.title)
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        tap("listen")
        tap("pause-listening")
        tap("listening-speed")
        if fixtures != nil {
            let design = app.buttons["voice-design"].firstMatch
            XCTAssertTrue(design.waitForExistence(timeout: 5))
            XCTAssertEqual(design.value as? String, "Lantern")
            XCTAssertEqual(app.buttons["voice-cast"].firstMatch.value as? String, "On")
            shoot("dark-reader-voice-large")
            tap("voice-cast")
            let finn = app.buttons["cast-finn"].firstMatch
            XCTAssertTrue(finn.waitForExistence(timeout: 5))
            XCTAssertEqual(finn.value as? String, "Michael")
            shoot("dark-reader-cast-large")
            tap("voice-back")
        }
        tap("voice-words")
        let restored = app.buttons["pronunciation-Caoimhe"]
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        if !restored.isHittable { app.swipeUp() }
        shoot("dark-reader-pronunciations-large")
        tap("Remove pronunciation for Caoimhe")
        XCTAssertTrue(restored.waitForNonExistence(timeout: 4))
    }
}
