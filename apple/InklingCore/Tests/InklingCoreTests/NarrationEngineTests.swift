import AVFAudio
import Foundation
import Testing
@testable import InklingCore

struct NarrationEngineTests {
    @Test func rejectsPartialVoicePack() async throws {
        let parent = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: parent) }
        let dir = parent.appending(path: "voices")
        let engine = NarrationEngine(directory: dir)
        await #expect(throws: (any Error).self) {
            try await engine.install { _, destination in try Data("incomplete".utf8).write(to: destination) }
        }
        #expect(!NarrationEngine.ready(at: dir))
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.path).isEmpty)
        await #expect(throws: CancellationError.self) {
            try await engine.install { _, _ in throw CancellationError() }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.path).isEmpty)
    }

    // Opt in with a directory of pinned fixtures. No test contacts the network.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["INKLING_KOKORO_FIXTURES"] != nil))
    func voicesWorkOffline() async throws {
        let fixtures = try #require(ProcessInfo.processInfo.environment["INKLING_KOKORO_FIXTURES"])
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appending(path: "voices")
        let engine = NarrationEngine(directory: dir)
        try await engine.install { url, destination in
            try FileManager.default.copyItem(at: URL(filePath: fixtures).appending(path: url.lastPathComponent), to: destination)
        }
        #expect(NarrationEngine.ready(at: dir))
        let text = narrationPhrases(text: "At 6:15 a.m., the library was still dark.")[0].spoken
        var seen = Set<Data>()
        for voice in NarrationVoice.allCases where voice != .system {
            let data = try await engine.synthesize(text, voice: voice)
            let player = try AVAudioPlayer(data: data)
            #expect((1...10).contains(player.duration))
            #expect(seen.insert(data).inserted)
            #expect(try await engine.synthesize(text, voice: voice) == data)
        }
        let plain = NarrationTake(text, voice: .inkling)
        let original = try await engine.synthesize(plain)
        for tone in [VoiceDesign(warmth: 75), VoiceDesign(brightness: 75), VoiceDesign(character: 75)] {
            let take = NarrationTake(text, voice: .inkling, design: tone)
            let data = try await engine.synthesize(take)
            #expect(seen.insert(data).inserted)
            #expect(take.key != plain.key)
            #expect(try await engine.synthesize(take) == data)
        }
        let unstressed = try await engine.synthesize("I did check twice.", voice: .inkling)
        let focused = try await engine.synthesize("I [did](+2) [check](-1) twice.", voice: .inkling)
        #expect(unstressed != focused)
        let slower = try await engine.synthesize(NarrationTake(text, voice: .inkling, pace: 0.92))
        #expect(slower.count > original.count)
        let breath = try await engine.synthesize(NarrationTake(text, voice: .inkling, pauseMS: 490))
        #expect(breath.count - original.count == 24_000 * 2 * 4 / 10)
        #expect(try await engine.synthesize(plain) == original)
        try await engine.remove()
        #expect(!NarrationEngine.ready(at: dir))
        await #expect(throws: (any Error).self) { try await engine.synthesize(text, voice: .heart) }
    }
}
