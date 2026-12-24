import AVFAudio
import Foundation
import InklingCore
import Testing

/// The public fixture pack is read-only. Neither a network fetch nor playback
/// through an audio device is part of this journey.
@MainActor
final class OfflineStudio: NarrationSource {
    let voicesInstalled = true
    private let engine: NarrationEngine
    var takes: [NarrationTake] = []
    var hold: String?
    var blocked = false

    init(folder: URL) { engine = NarrationEngine(directory: folder) }
    func install() async throws { throw CocoaError(.featureUnsupported) }
    func remove() async throws { throw CocoaError(.featureUnsupported) }
    @MainActor func synthesize(_ take: NarrationTake) async throws -> Data {
        takes.append(take)
        if blocked { throw CocoaError(.featureUnsupported) }
        while hold == take.key { try await Task.sleep(for: .milliseconds(5)) }
        return try await engine.synthesize(take)
    }
}

extension MacSnapshots {
    @Test func sameCastAfterSeekingAndReflow() async throws {
        let text = """
        “Where to?” Finn whispered.
        “Home,” said Caoimhe.
        “On foot?” said Nina.
        “Yes,” replied Jules.
        “Not again,” said Caoimhe.
        “Certainly,” said Finn.
        """
        let names = await NarrationBook.speakers(in: text)
        try #require(names.count == 4)
        var cast = BookCast()
        cast.enable(speakers: names)
        cast.enabled = false
        cast.enable(speakers: names.reversed())
        #expect(cast.leads.first == names.first?.lowercased())
        for narrator in [NarrationVoice.inkling, .heart, .bella] {
            let assigned = names.map { cast.voice(for: $0, narrator: narrator) }
            #expect(Set(assigned).count == names.count)
            #expect(!assigned.contains(narrator))
        }
        for name in names {
            let original = cast.voice(for: name, narrator: .inkling)
            // Changing narrators should only move the part that would collide.
            if original != .bella {
                #expect(cast.voice(for: name, narrator: .bella) == original)
            }
        }
        var surnames = BookCast()
        surnames.enable(speakers: ["Darcy", "Mr. Darcy", "Mrs. Bennet", "Mr. Bennet", "Bennet"])
        #expect(surnames.voice(for: "Mr. Darcy", narrator: .inkling) == surnames.voice(for: "Darcy", narrator: .inkling))
        #expect(surnames.voice(for: "Mr. Bennet", narrator: .inkling) != surnames.voice(for: "Mrs. Bennet", narrator: .inkling))
        #expect(surnames.leads.contains("bennet"))
        surnames.parts["darcy"] = .voice(.sarah)
        #expect(surnames.voice(for: "Mr. Darcy", narrator: .inkling) == .sarah)
        surnames.parts["mr. darcy"] = .narrator
        #expect(surnames.voice(for: "Mr. Darcy", narrator: .inkling) == .inkling)
        cast.parts["finn"] = .narrator
        cast.parts["caoimhe"] = .voice(.fenrir)
        let narrator = Narrator(voice: .inkling, design: VoiceDesign())
        let profile = NarrationProfile(narrator: narrator, cast: cast, readings: ["Caoimhe": "Keeva"])
        let page = NSMutableAttributedString(string: text)
        let start = (text as NSString).range(of: "Home").location
        let plan = NarrationPlan(page, profile: profile)
        #expect(plan.next(from: 0)?.take.voice == narrator.voice)
        #expect(plan.next(from: start)?.take.voice == .fenrir)
        #expect(plan.next(from: start)?.spoken == "Home,”")
        let tag = try #require(plan.next(from: NSMaxRange((text as NSString).range(of: "“Home,”"))))
        #expect(tag.take.voice == .inkling && tag.spoken == "said Keeva.")
        #expect(plan.previous(before: tag.range.location)?.take.voice == .fenrir)
        let saved = try JSONDecoder().decode(BookCast.self, from: JSONEncoder().encode(cast))
        #expect(saved == cast)
        #expect(saved.voice(for: "FINN", narrator: .heart) == .heart)
        #expect(saved.voice(for: "Caoimhe", narrator: .heart) == .fenrir)

        // Move the quotation and the name across the edge of a long
        // paragraph's analysis window. The cast editor and player must agree.
        let turn = "“Not yet,” said Caoimhe."
        for shift in [2, 8, 13, 19] {
            let intro = String(repeating: "The sky was clear. ", count: 105)
            let padding = String(repeating: " ", count: 2048 - shift - intro.utf16.count)
            let story = intro + padding + turn + " The sun was setting."
            let candidates = await NarrationBook.speakers(in: story)
            #expect(candidates == ["Caoimhe"], "Split at \(shift)")
            let plan = NarrationPlan(NSAttributedString(string: story), profile: profile)
            let inside = (story as NSString).range(of: "yet").location
            #expect(plan.next(from: inside)?.take.voice == .fenrir, "Split at \(shift)")
        }
    }

    @Test func longFormSeekingPreservesWordsAndStress() throws {
        let narrator = Narrator(voice: .inkling, design: VoiceDesign())
        let profile = NarrationProfile(narrator: narrator, cast: BookCast(), readings: ["Aster Lake": "Astor Layk"])
        let lines = (0..<175).map { _ in "The quiet boat crossed Aster Lake. Then the water rose." }
        let text = lines.joined(separator: " ") + "\n\n* * *\nAnd the oars fell still."
        let page = NSMutableAttributedString(string: text)
        let word = (text as NSString).range(of: "quiet")
        page.addAttribute(.narrationStress, value: true, range: word)
        let plan = NarrationPlan(page, profile: profile)
        let first = try #require(plan.next(from: 0))
        #expect(first.take.text.contains("[quiet](+2)") && !first.spoken.contains("+2"))
        let focus = NSMutableAttributedString(string: "I did check twice.")
        focus.addAttribute(.narrationStress, value: true, range: NSRange(location: 2, length: 3))
        let contrast = try #require(NarrationPlan(focus, profile: profile).next(from: 0))
        #expect(contrast.take.text == "I [did](+2) [check](-1) twice.")
        #expect(contrast.spoken == focus.string)
        let token = (first.spoken as NSString).range(of: "Layk")
        #expect(first.sourceRange(for: token) == (text as NSString).range(of: "Aster Lake"))
        var offset = 0
        var taken: [String] = []
        while let next = plan.next(from: offset) {
            try #require(next.range.location >= offset && NSMaxRange(next.range) > offset)
            taken.append(next.spoken)
            offset = NSMaxRange(next.range)
        }
        let expected = lines.joined(separator: " ").replacingOccurrences(of: "Aster Lake", with: "Astor Layk")
            + " And the oars fell still."
        #expect(taken.joined(separator: " ") == expected)
        let tail = try #require(plan.previous(before: offset))
        #expect(tail.spoken == "And the oars fell still.")
        #expect(plan.previous(before: tail.range.location)?.spoken == "Then the water rose.")

        // The ordinary reader may encounter a saved segment with no prior
        // cache. It must ask for the same recording, including its direction.
        let speech = "Nina said, “" + String(repeating: "This could still work. ", count: 65) + "Do you see?”"
        let quote = NSAttributedString(string: speech)
        let cast = BookCast(enabled: true, parts: ["nina": .voice(.sarah)])
        let recipe = NarrationProfile(narrator: narrator, cast: cast, readings: [:])
        let playback = NarrationPlan(quote, profile: recipe)
        let point = (speech as NSString).range(of: "Do you see").location
        var cursor = 0
        while let part = playback.next(from: cursor), part.range.location < point {
            cursor = NSMaxRange(part.range)
        }
        let live = try #require(playback.next(from: cursor))
        let restored = try #require(NarrationPlan(quote, profile: recipe).next(from: cursor))
        #expect(live.take.voice == .sarah && live.range.location == point)
        #expect(live.take == restored.take && live.range == restored.range)
        #expect(NarrationPlan(quote, profile: recipe).previous(before: NSMaxRange(live.range))?.take == live.take)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["INKLING_KOKORO_FIXTURES"] != nil))
    func audiobookRendering() async throws {
        let env = ProcessInfo.processInfo.environment
        let fixtures = try #require(env["INKLING_KOKORO_FIXTURES"])
        let destination = env["INKLING_AUDIO_CAPTURE"].map { URL(filePath: $0, directoryHint: .isDirectory) }
        let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: temp)
            defaults.removePersistentDomain(forName: suite)
        }
        let file = temp.appending(path: "settings/voices.json")
        let saved = temp.appending(path: "audio")
        let studio = OfflineStudio(folder: URL(filePath: fixtures))
        func library() -> NarrationVoices {
            NarrationVoices(source: studio, defaults: defaults, preferencesFile: file)
        }
        let id = "the-latch"
        let passage = """
        The iron latch lifted, just a little.
        “Did you lock it?” Finn whispered.
        “Twice,” said Caoimhe. “I checked it twice.”
        Something struck the door, hard enough to shake the glass.
        “Wait,” Caoimhe said, “I know that sound.”
        She opened the door a crack.
        On the step, in the rain, sat a very small, very wet dog.
        Finn let out a long breath.
        “Hello, old friend,” he whispered.

        """
        let page = NSAttributedString(string: passage)
        let a = (passage as NSString).range(of: "Something struck").location
        let b = (passage as NSString).range(of: "On the step").location
        let chapters = [NSRange(location: 0, length: a), NSRange(location: a, length: b - a),
                        NSRange(location: b, length: page.length - b)]
        let rendered = Rendered(text: page, chapters: chapters, prose: chapters, titles: ["One", "Two", "Three"], runs: [])
        let design = VoiceDesign(warmth: 35, brightness: 10, character: 25)
        let voices = library()
        try #require(voices.edit(selecting: .inkling) {
            $0.designs[NarrationVoice.inkling.id] = design
            $0.presets["Evening"] = Narrator(voice: .inkling, design: design)
            $0.casts[id] = BookCast(enabled: true, parts: ["finn": .voice(.michael), "caoimhe": .voice(.bella)])
            $0.changeReading(nil, to: "Caoimhe", pronounced: "Keeva")
        })
        let book = NarrationBook(id: id, rendered: rendered, voices: voices)
        let fingerprint = book.fingerprint
        let job = BookRenderCoordinator(store: BookRenderStore(directory: saved)) { _ in book }
        voices.books = job
        let secondChapter = try #require(book.next(chapter: 1, offset: 0))
        studio.hold = secondChapter.key
        await job.start(book).value
        #expect(job.status(for: id)?.state == .waiting(.power))
        #expect(studio.takes.isEmpty)
        job.conditions = BookRenderConditions(externalPower: true)
        try await eventually { studio.takes.last?.key == secondChapter.key }
        #expect(job.status(for: id)?.finishedChapters == 1)
        await job.pause(id).value
        #expect(job.status(for: id)?.state == .paused)
        let interruption = studio.takes.count
        let restored = library()
        #expect(restored.preferences == voices.preferences)
        #expect(restored.profile(for: "another book").usesCast == false)
        let reopened = NarrationBook(id: id, rendered: rendered, voices: restored)
        #expect(reopened.fingerprint == fingerprint)
        let resumed = BookRenderCoordinator(store: BookRenderStore(directory: saved)) { _ in reopened }
        restored.books = resumed
        await resumed.restore().value
        #expect(resumed.status(for: id)?.state == .paused)
        studio.hold = nil
        resumed.conditions = BookRenderConditions(externalPower: true)
        await resumed.resume(id).value
        try await eventually { resumed.status(for: id)?.state == .finished }
        #expect(studio.takes[interruption].key == secondChapter.key)
        #expect(resumed.status(for: id)?.finishedChapters == 3)
        #expect(resumed.status(for: id)?.fraction == 1)
        #expect(studio.takes.contains { $0.voice == .michael && $0.text.contains("lock it") })
        #expect(studio.takes.contains { $0.voice == .bella && $0.text.contains("Wait") })
        #expect(studio.takes.contains { $0.voice == .inkling && $0.text.contains("Keeva") })
        #expect(!studio.takes.contains { $0.text.contains("Caoimhe") })

        let count = studio.takes.count
        studio.blocked = true
        let voice = Narration(voices: restored)
        defer { voice.stop() }
        voice.silent = true
        voice.attach(id: id, rendered: rendered)
        func readThrough(into destination: URL?) async throws -> Int {
            let plan = NarrationPlan(page, profile: restored.profile(for: id))
            voice.start(in: page, at: 0)
            var cursor = 0, index = 0, log = ""
            if let destination {
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                try passage.write(to: destination.appending(path: "Passage.txt"), atomically: true, encoding: .utf8)
            }
            while let part = plan.next(from: cursor) {
                try await eventually { voice.player != nil || voice.current != nil }
                let player = try #require(voice.player)
                try #require(!player.isPlaying && voice.cue == part.range)
                let wave = try #require(player.data)
                if let destination {
                    try wave.write(to: destination.appending(path: "\(index).wav"))
                    log += "\(index)\t0\t\(player.duration)\t\(part.spoken)\t\(part.take.voice.title)\t\(part.take.pace)\t\(part.take.gainDB)\t\(part.take.pauseMS)\n"
                }
                if part.spoken.contains("Keeva") {
                    let range = part.sourceRange(for: (part.spoken as NSString).range(of: "Keeva"))
                    #expect((passage as NSString).substring(with: range).contains("Caoimhe"))
                }
                if index == 1 {
                    voice.pause()
                    voice.resume()
                    #expect(voice.player === player)
                }
                cursor = NSMaxRange(part.range)
                index += 1
                voice.finished(player, successfully: true)
            }
            if let destination {
                try log.write(to: destination.appending(path: "timing.tsv"), atomically: true, encoding: .utf8)
            }
            #expect(voice.state == .idle)
            return index
        }

        let parts = try await readThrough(into: destination)
        #expect(studio.takes.count == count)
        #expect(parts >= 11)
        voice.start(in: page, at: a)
        try await eventually { voice.player != nil || voice.current != nil }
        voice.next()
        voice.previous()
        try await eventually { voice.player != nil || voice.current != nil }
        #expect(voice.cue?.location == a && studio.takes.count == count)
        voice.stop()
        restored.setRate(1.25)
        #expect(reopened.fingerprint == fingerprint)
        let changed = Rendered(text: NSAttributedString(string: passage.replacingOccurrences(of: "door", with: "gate")),
                               chapters: chapters, prose: chapters, titles: rendered.titles, runs: [])
        #expect(NarrationBook(id: id, rendered: changed, voices: restored).fingerprint != fingerprint)
        for edit: (inout NarrationPreferences) -> Void in [
            { $0.casts[id]?.enabled = false },
            { $0.casts[id]?.parts["finn"] = .narrator },
            { $0.readings["Caoimhe"] = "Eva" },
            { $0.designs[NarrationVoice.inkling.id] = VoiceDesign() }
        ] {
            restored.edit(edit)
            #expect(resumed.status(for: id, fingerprint: reopened.fingerprint)?.state == .stale)
            #expect(await resumed.audio(bookID: id, fingerprint: reopened.fingerprint, key: secondChapter.key) == nil)
            restored.edit { $0 = voices.preferences }
        }
        // A stale cast recording must not bleed into a live, single-narrator
        // reading. Every take, even prose with the same text, comes from the
        // new recipe. Keep the dictionary so the word offsets are exercised.
        restored.setRate(1)
        restored.edit {
            $0.casts[id]?.enabled = false
            $0.designs[NarrationVoice.inkling.id] = VoiceDesign()
        }
        studio.blocked = false
        let single = try await readThrough(into: destination?.appending(path: "single"))
        let live = studio.takes.dropFirst(count)
        #expect(single < parts && live.count == single)
        #expect(live.allSatisfy { $0.voice == .inkling && $0.design == VoiceDesign() })
        #expect(live.contains { $0.text.contains("Keeva") })
        restored.edit { $0 = voices.preferences }
        restored.select(.bella)
        #expect(reopened.fingerprint != fingerprint)
        await resumed.remove(id).value
        #expect(resumed.status(for: id) == nil && resumed.totalBytes == 0)
    }

    private func eventually(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while !condition() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(condition())
    }
}
