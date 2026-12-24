import Foundation

let ALPHA_ID = "book-alpha"
let BETA_ID = "book/\"beta\"\\é"
let STALE_ID = "book-stale"

func segKey(_ bookID: String, _ fp: String, _ ch: Int, _ off: Int) -> String {
    "\(bookID)|\(fp)|seg-\(ch).\(off)"
}

func segAudio(_ bookID: String, _ fp: String, _ ch: Int, _ off: Int) -> Data {
    Data("RIFF-AUDIO:\(bookID):\(fp):\(ch):\(off)".utf8)
}

private actor Counter {
    private(set) var made: [String] = []
    func record(_ key: String) { made.append(key) }
}

@MainActor
private final class DriverBook: BookRenderSource {
    let bookID: String
    let fingerprint: String
    let chapters: [Int]
    let counter: Counter
    var chapterCount: Int { chapters.count }

    init(_ id: String, _ fp: String, _ chapters: [Int], _ counter: Counter) {
        self.bookID = id
        self.fingerprint = fp
        self.chapters = chapters
        self.counter = counter
    }

    func length(chapter: Int) -> Int? {
        chapters.indices.contains(chapter) ? chapters[chapter] : nil
    }

    func next(chapter: Int, offset: Int) -> BookRenderPiece? {
        guard chapters.indices.contains(chapter), offset < chapters[chapter] else { return nil }
        let key = segKey(bookID, fingerprint, chapter, offset)
        let data = segAudio(bookID, fingerprint, chapter, offset)
        return BookRenderPiece(key: key, nextOffset: offset + 1) { [counter] in
            await counter.record(key)
            return data
        }
    }
}

@MainActor
func reach(_ state: BookRenderStatus.State, _ bookID: String, in coordinator: BookRenderCoordinator) async -> Bool {
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline {
        if coordinator.status(for: bookID)?.state == state { return true }
        try? await Task.sleep(for: .milliseconds(2))
    }
    return coordinator.status(for: bookID)?.state == state
}

@MainActor
@main
struct CompareRenderingSwift {
    static func main() async {
        let args = CommandLine.arguments
        guard args.count >= 2 else {
            fputs("usage: compare_rendering_swift <write-partial|verify-and-finish|verify-finished|check-hashes> [dir]\n", stderr)
            exit(2)
        }
        let cmd = args[1]
        do {
            switch cmd {
            case "check-hashes":
                let samples = [ALPHA_ID, BETA_ID, STALE_ID, "heart-v1", "bella-v2",
                               segKey(ALPHA_ID, "heart-v1", 0, 0), segKey(BETA_ID, "bella-v2", 0, 1)]
                for s in samples {
                    print(BookRenderStore.hash(s))
                }
            case "write-partial":
                guard args.count >= 3 else { exit(2) }
                let dir = URL(filePath: args[2], directoryHint: .isDirectory)
                let store = BookRenderStore(directory: dir, limit: 10_485_760, reserve: 0) { _ in .max }
                let a = try await store.start(bookID: ALPHA_ID, fingerprint: "heart-v1", chapterCount: 2)
                _ = try await store.advance(bookID: ALPHA_ID, run: a.run, chapter: 0, offset: 1, chapterFraction: 0.5,
                                            audio: (segKey(ALPHA_ID, "heart-v1", 0, 0), segAudio(ALPHA_ID, "heart-v1", 0, 0)))
                _ = try await store.advance(bookID: ALPHA_ID, run: a.run, chapter: 0, offset: 2, chapterFraction: 1.0,
                                            audio: (segKey(ALPHA_ID, "heart-v1", 0, 1), segAudio(ALPHA_ID, "heart-v1", 0, 1)))
                _ = try await store.advance(bookID: ALPHA_ID, run: a.run, chapter: 1, offset: 0, chapterFraction: 0.0)
                _ = try await store.advance(bookID: ALPHA_ID, run: a.run, chapter: 1, offset: 1, chapterFraction: 1.0 / 3.0,
                                            audio: (segKey(ALPHA_ID, "heart-v1", 1, 0), segAudio(ALPHA_ID, "heart-v1", 1, 0)))
                _ = try await store.setPhase(.paused, bookID: ALPHA_ID, run: a.run)

                try await Task.sleep(for: .milliseconds(5))

                let b = try await store.start(bookID: BETA_ID, fingerprint: "bella-v2", chapterCount: 1)
                _ = try await store.advance(bookID: BETA_ID, run: b.run, chapter: 0, offset: 1, chapterFraction: 0.5,
                                            audio: (segKey(BETA_ID, "bella-v2", 0, 0), segAudio(BETA_ID, "bella-v2", 0, 0)))
                _ = try await store.advance(bookID: BETA_ID, run: b.run, chapter: 0, offset: 2, chapterFraction: 1.0,
                                            audio: (segKey(BETA_ID, "bella-v2", 0, 1), segAudio(BETA_ID, "bella-v2", 0, 1)))
                _ = try await store.advance(bookID: BETA_ID, run: b.run, chapter: 1, offset: 0, chapterFraction: 0.0)

                try await Task.sleep(for: .milliseconds(5))

                let s = try await store.start(bookID: STALE_ID, fingerprint: "old-fp", chapterCount: 1)
                _ = try await store.setPhase(.paused, bookID: STALE_ID, run: s.run)
                print("swift write-partial ok")

            case "verify-and-finish":
                guard args.count >= 3 else { exit(2) }
                let dir = URL(filePath: args[2], directoryHint: .isDirectory)
                let counter = Counter()
                let books: [DriverBook] = [
                    DriverBook(ALPHA_ID, "heart-v1", [2, 3], counter),
                    DriverBook(BETA_ID, "bella-v2", [2], counter),
                    DriverBook(STALE_ID, "old-fp", [1], counter),
                ]
                let store = BookRenderStore(directory: dir, limit: 10_485_760, reserve: 0) { _ in .max }
                let coord = BookRenderCoordinator(store: store, recheck: .milliseconds(20)) { id in
                    books.first { $0.bookID == id }
                }
                coord.conditions = BookRenderConditions(externalPower: true)
                await coord.restore().value

                var mismatches = 0
                if coord.bookIDs != [ALPHA_ID, BETA_ID, STALE_ID] { mismatches += 1 }

                if let st = coord.status(for: ALPHA_ID) {
                    if st.state != .paused || st.finishedChapters != 1 || st.chapterCount != 2 { mismatches += 1 }
                } else { mismatches += 1 }

                if await coord.audio(bookID: ALPHA_ID, fingerprint: "heart-v1", key: segKey(ALPHA_ID, "heart-v1", 0, 0)) != segAudio(ALPHA_ID, "heart-v1", 0, 0) { mismatches += 1 }
                if await coord.audio(bookID: ALPHA_ID, fingerprint: "heart-v1", key: segKey(ALPHA_ID, "heart-v1", 0, 1)) != segAudio(ALPHA_ID, "heart-v1", 0, 1) { mismatches += 1 }
                if await coord.audio(bookID: ALPHA_ID, fingerprint: "heart-v1", key: segKey(ALPHA_ID, "heart-v1", 1, 0)) != segAudio(ALPHA_ID, "heart-v1", 1, 0) { mismatches += 1 }
                if await coord.audio(bookID: ALPHA_ID, fingerprint: "heart-v1", key: segKey(ALPHA_ID, "heart-v1", 1, 1)) != nil { mismatches += 1 }

                if let st = coord.status(for: BETA_ID) {
                    if st.state != .finished || st.fraction != 1.0 { mismatches += 1 }
                } else { mismatches += 1 }
                if await coord.audio(bookID: BETA_ID, fingerprint: "bella-v2", key: segKey(BETA_ID, "bella-v2", 0, 0)) != segAudio(BETA_ID, "bella-v2", 0, 0) { mismatches += 1 }
                if await coord.audio(bookID: BETA_ID, fingerprint: "bella-v2", key: segKey(BETA_ID, "bella-v2", 0, 1)) != segAudio(BETA_ID, "bella-v2", 0, 1) { mismatches += 1 }

                if coord.status(for: STALE_ID, fingerprint: "new-fp")?.state != .stale { mismatches += 1 }

                // Resume ALPHA_ID: must synthesize ONLY the 2 missing segments.
                await coord.resume(ALPHA_ID).value
                if !(await reach(.finished, ALPHA_ID, in: coord)) { mismatches += 1 }
                if await counter.made.count != 2 { mismatches += 1 }

                // Corrupt BETA_ID (0,0) on disk and verify repair only re-synthesizes (0,0).
                let betaSeg = dir.appending(path: "books/\(BookRenderStore.hash(BETA_ID))/\(BookRenderStore.hash(segKey(BETA_ID, "bella-v2", 0, 0)))")
                var bytes = try Data(contentsOf: betaSeg)
                bytes[bytes.count - 1] ^= 1
                try bytes.write(to: betaSeg)
                if await coord.audio(bookID: BETA_ID, fingerprint: "bella-v2", key: segKey(BETA_ID, "bella-v2", 0, 0)) != nil { mismatches += 1 }
                if !(await reach(.finished, BETA_ID, in: coord)) { mismatches += 1 }
                if await counter.made.count != 3 { mismatches += 1 }

                print("swift verify-and-finish mismatches=\(mismatches)")
                if mismatches > 0 { exit(1) }

            case "verify-finished":
                guard args.count >= 3 else { exit(2) }
                let dir = URL(filePath: args[2], directoryHint: .isDirectory)
                let store = BookRenderStore(directory: dir, limit: 10_485_760, reserve: 0) { _ in .max }
                let coord = BookRenderCoordinator(store: store, recheck: .milliseconds(20)) { _ in nil }
                await coord.restore().value
                var mismatches = 0
                if coord.bookIDs != [ALPHA_ID, BETA_ID, STALE_ID] { mismatches += 1 }
                if coord.status(for: ALPHA_ID)?.state != .finished { mismatches += 1 }
                if coord.status(for: BETA_ID)?.state != .finished { mismatches += 1 }
                let alphaCh = [2, 3]
                for ch in 0..<2 {
                    for off in 0..<alphaCh[ch] {
                        if await coord.audio(bookID: ALPHA_ID, fingerprint: "heart-v1", key: segKey(ALPHA_ID, "heart-v1", ch, off)) != segAudio(ALPHA_ID, "heart-v1", ch, off) {
                            mismatches += 1
                        }
                    }
                }
                for off in 0..<2 {
                    if await coord.audio(bookID: BETA_ID, fingerprint: "bella-v2", key: segKey(BETA_ID, "bella-v2", 0, off)) != segAudio(BETA_ID, "bella-v2", 0, off) {
                        mismatches += 1
                    }
                }
                if FileManager.default.fileExists(atPath: dir.appending(path: "scratch").path) { mismatches += 1 }
                print("swift verify-finished mismatches=\(mismatches)")
                if mismatches > 0 { exit(1) }

            default:
                fputs("unknown command: \(cmd)\n", stderr)
                exit(2)
            }
        } catch {
            fputs("swift error: \(error)\n", stderr)
            exit(1)
        }
    }
}
