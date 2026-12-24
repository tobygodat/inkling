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
        try await engine.remove()
        #expect(!NarrationEngine.ready(at: dir))
        await #expect(throws: (any Error).self) { try await engine.synthesize(text, voice: .heart) }
    }
}
