import Foundation
import Testing
@testable import InklingCore

/// Books are invented: each number is a segment of one UTF-16 unit, and its audio is its key.
@MainActor
private final class FakeBook: BookRenderSource {
    let bookID: String
    var fingerprint: String
    let chapters: [Int]
    let desk: Desk
    var skipped: Set<String> = []
    var chapterCount: Int { chapters.count }

    init(_ id: String = "book", voice: String = "heart", chapters: [Int] = [2, 3], desk: Desk) {
        bookID = id
        fingerprint = voice
        self.chapters = chapters
        self.desk = desk
    }

    func key(_ chapter: Int, _ offset: Int) -> String { "\(bookID) \(fingerprint) secret words \(chapter).\(offset)" }

    func next(chapter: Int, offset: Int) -> BookRenderPiece? {
        guard offset < chapters[chapter] else { return nil }
        let key = key(chapter, offset)
        guard !skipped.contains(key) else { return BookRenderPiece(key: key, nextOffset: offset + 1, synthesize: nil) }
        return BookRenderPiece(key: key, nextOffset: offset + 1) { [desk] in try await desk.make(key) }
    }

    func length(chapter: Int) -> Int? { chapters[chapter] }
}

/// The synthesizer. `hold` keeps the nth segment in hand until released.
private actor Desk {
    private(set) var made: [String] = []
    private var failures: Set<String> = []
    private var holdAt: Int?
    private var held: CheckedContinuation<Void, Never>?
    private var arrival: CheckedContinuation<Void, Never>?

    func hold(at count: Int) { holdAt = count }
    func fail(_ key: String) { failures.insert(key) }
    func mend() { failures = [] }
    func arrived() async { if held == nil { await withCheckedContinuation { arrival = $0 } } }
    func release() {
        holdAt = nil
        held?.resume()
        held = nil
    }

    func make(_ key: String) async throws -> Data {
        if failures.contains(key) { throw CocoaError(.featureUnsupported) }
        made.append(key)
        if made.count == holdAt {
            await withCheckedContinuation {
                held = $0
                arrival?.resume()
                arrival = nil
            }
        }
        return Data(key.utf8)
    }
}

private final class Disk: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64 = .max
    var free: Int64 {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct BookRenderTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "book-render-\(UUID().uuidString)")
    private let desk = Desk()
    private let disk = Disk()

    private func store(limit: Int64 = 1 << 20) -> BookRenderStore {
        BookRenderStore(directory: root, limit: limit, reserve: 0) { [disk] _ in disk.free }
    }

    private func coordinator(_ store: BookRenderStore, powered: Bool = true, books: [FakeBook] = []) -> BookRenderCoordinator {
        let coordinator = BookRenderCoordinator(store: store, recheck: .milliseconds(20)) { id in
            books.first { $0.bookID == id }
        }
        coordinator.conditions = BookRenderConditions(externalPower: powered)
        return coordinator
    }

    private func reach(_ state: BookRenderStatus.State, _ book: String = "book", in coordinator: BookRenderCoordinator) async throws {
        while coordinator.status(for: book)?.state != state { try await Task.sleep(for: .milliseconds(2)) }
    }

    private func clean() { try? FileManager.default.removeItem(at: root) }

    @Test func pausedBookContinuesAfterRelaunchAndServesWhatItHas() async throws {
        defer { clean() }
        let book = FakeBook(desk: desk)
        let first = coordinator(store())
        await desk.hold(at: 4)
        await first.start(book).value
        await desk.arrived()
        #expect(first.status(for: "book")?.state == .rendering)
        #expect(first.status(for: "book")?.finishedChapters == 1)
        #expect(await first.audio(bookID: "book", fingerprint: "heart", key: book.key(1, 0)) == Data(book.key(1, 0).utf8))
        #expect(await first.audio(bookID: "book", fingerprint: "bella", key: book.key(1, 0)) == nil)
        await first.pause("book").value
        await desk.release()
        #expect(first.status(for: "book")?.state == .paused)

        let second = coordinator(store(), books: [book])
        await second.restore().value
        #expect(second.status(for: "book")?.state == .paused)
        #expect(!second.hasPendingWork)
        await second.resume("book").value
        try await reach(.finished, in: second)
        #expect(second.status(for: "book")?.fraction == 1)
        // The segment in hand at the pause is the only one made twice.
        let made = await desk.made
        #expect(made.count == 6)
        #expect(Set(made).count == 5)
        for (chapter, count) in book.chapters.enumerated() {
            for offset in 0..<count {
                let key = book.key(chapter, offset)
                #expect(await second.audio(bookID: "book", fingerprint: "heart", key: key) == Data(key.utf8))
            }
        }
    }

    @Test func diskHoldsNoTextAndStaysOutOfBackups() async throws {
        defer { clean() }
        let coordinator = coordinator(store())
        await coordinator.start(FakeBook(desk: desk)).value
        try await reach(.finished, in: coordinator)
        #expect(try root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        #expect(files.filter { $0.lastPathComponent == "manifest.json" }.count == 1)
        for file in files {
            #expect(!file.path.contains("secret"))
            if file.lastPathComponent == "manifest.json" {
                let text = try String(contentsOf: file, encoding: .utf8)
                #expect(!text.contains("secret") && !text.contains("heart"))
            }
        }
    }

    @Test func damagedAudioAndLeftoversAreNotServed() async throws {
        defer { clean() }
        let book = FakeBook(desk: desk)
        let first = coordinator(store())
        await first.start(book).value
        try await reach(.finished, in: first)
        let folder = root.appending(path: "books/\(BookRenderStore.hash("book"))")
        let file = folder.appending(path: BookRenderStore.hash(book.key(0, 0)))
        var bytes = try Data(contentsOf: file)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: file)
        let orphan = root.appending(path: "books/orphan")
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        let draft = root.appending(path: "scratch/draft")
        try Data("half".utf8).write(to: draft)

        let second = coordinator(store(), books: [book])
        second.listening = true
        await second.restore().value
        #expect(await second.audio(bookID: "book", fingerprint: "heart", key: book.key(0, 0)) == nil)
        try #require(second.status(for: "book")?.state == .waiting(.listening))
        second.listening = false
        try await reach(.finished, in: second)
        #expect(await desk.made.count == 6)
        #expect(await desk.made.last == book.key(0, 0))
        #expect(await second.audio(bookID: "book", fingerprint: "heart", key: book.key(0, 0)) != nil)
        #expect(await second.audio(bookID: "book", fingerprint: "heart", key: book.key(0, 1)) != nil)
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(!FileManager.default.fileExists(atPath: draft.path))
    }

    @Test func audioWrittenBeforeACrashIsNotMadeAgain() async throws {
        defer { clean() }
        let book = FakeBook(desk: desk)
        let early = store()
        let record = try await early.start(bookID: "book", fingerprint: "heart", chapterCount: 2)
        _ = try await early.advance(bookID: "book", run: record.run, chapter: 0, offset: 0, chapterFraction: 0,
                                    audio: (book.key(0, 0), Data(book.key(0, 0).utf8)))
        let later = coordinator(store(), books: [book])
        await later.restore().value
        try await reach(.finished, in: later)
        #expect(await desk.made.count == 4)
    }

    @Test func changedVoiceGoesStaleUntilStartedAgain() async throws {
        defer { clean() }
        let old = FakeBook(desk: desk)
        let changed = FakeBook(voice: "bella", desk: desk)
        let coordinator = coordinator(store(), powered: false, books: [changed])
        await coordinator.start(old).value
        #expect(coordinator.status(for: "book", fingerprint: "bella")?.state == .stale)
        coordinator.conditions.externalPower = true
        try await reach(.stale, in: coordinator)
        #expect(await desk.made.isEmpty)
        await coordinator.start(changed).value
        try await reach(.finished, in: coordinator)
        #expect(await coordinator.audio(bookID: "book", fingerprint: "bella", key: changed.key(0, 0)) != nil)
        #expect(await coordinator.audio(bookID: "book", fingerprint: "heart", key: old.key(0, 0)) == nil)
    }

    @Test func conditionsHoldWorkAndReleaseIt() async throws {
        defer { clean() }
        let book = FakeBook(desk: desk)
        let coordinator = coordinator(store(), powered: false, books: [book])
        await coordinator.start(book).value
        #expect(coordinator.status(for: "book")?.state == .waiting(.power))
        coordinator.conditions = BookRenderConditions(externalPower: true, lowPowerMode: true)
        #expect(coordinator.status(for: "book")?.state == .waiting(.lowPowerMode))
        coordinator.conditions = BookRenderConditions(externalPower: true, thermalState: .serious)
        #expect(coordinator.status(for: "book")?.state == .waiting(.heat))
        coordinator.isActive = false
        coordinator.conditions = BookRenderConditions(externalPower: true, thermalState: .fair)
        #expect(coordinator.status(for: "book")?.state == .waiting(.inactive))
        #expect(await desk.made.isEmpty)
        await desk.hold(at: 2)
        coordinator.listening = true
        coordinator.isActive = true
        #expect(coordinator.status(for: "book")?.state == .waiting(.listening))
        coordinator.listening = false
        await desk.arrived()
        coordinator.conditions.externalPower = false
        await desk.release()
        try await reach(.waiting(.power), in: coordinator)
        try await Task.sleep(for: .milliseconds(30))
        #expect(await desk.made.count == 2)
    }

    @Test func nearlyFullDiskWaitsThenContinues() async throws {
        defer { clean() }
        let unknown = BookRenderStore(directory: root) { _ in nil }
        await #expect(throws: BookRenderStore.Full.disk) { try await unknown.checkSpace() }
        disk.free = 0
        let book = FakeBook(desk: desk)
        let coordinator = coordinator(store(), books: [book])
        await coordinator.start(book).value
        try await reach(.waiting(.storage), in: coordinator)
        #expect(await desk.made.isEmpty)
        disk.free = .max
        try await reach(.finished, in: coordinator)
    }

    @Test func capHoldsAcrossBooksUntilOneIsRemoved() async throws {
        defer { clean() }
        let one = FakeBook("one", desk: desk), two = FakeBook("two", desk: desk)
        let segment = Int64(one.key(0, 0).utf8.count + 32)
        let limit = segment * 7
        let coordinator = coordinator(store(limit: limit), books: [one, two])
        await coordinator.start(one).value
        await coordinator.start(two).value
        try await reach(.waiting(.limit), "two", in: coordinator)
        #expect(coordinator.status(for: "one")?.state == .finished)
        #expect(coordinator.totalBytes == limit)
        #expect(!coordinator.hasPendingWork)
        await coordinator.cancel("one").value
        #expect(coordinator.status(for: "one")?.state == .finished)
        await coordinator.remove("one").value
        #expect(coordinator.status(for: "one") == nil)
        #expect(await coordinator.audio(bookID: "one", fingerprint: "heart", key: one.key(0, 0)) == nil)
        try await reach(.finished, "two", in: coordinator)
        #expect(coordinator.totalBytes == segment * 5)
    }

    @Test func workInHandCannotReviveACanceledBook() async throws {
        defer { clean() }
        let book = FakeBook(desk: desk)
        let coordinator = coordinator(store(), books: [book])
        await desk.hold(at: 2)
        await coordinator.start(book).value
        await desk.arrived()
        await coordinator.cancel("book").value
        await desk.release()
        try await Task.sleep(for: .milliseconds(30))
        #expect(coordinator.status(for: "book") == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "books").path).isEmpty)
        await coordinator.start(book).value
        try await reach(.finished, in: coordinator)
    }

    @Test func failuresStopOneBookAndResumeRetries() async throws {
        defer { clean() }
        let bad = FakeBook("bad", desk: desk), good = FakeBook("good", desk: desk)
        good.skipped = [good.key(0, 1)]
        await desk.fail(bad.key(1, 0))
        let coordinator = coordinator(store(), powered: false, books: [bad, good])
        await coordinator.start(bad).value
        await coordinator.start(FakeBook("missing", desk: desk)).value
        await coordinator.start(good).value
        coordinator.conditions.externalPower = true
        try await reach(.finished, "good", in: coordinator)
        #expect(coordinator.status(for: "bad")?.state == .failed(.synthesis))
        #expect(coordinator.status(for: "missing")?.state == .failed(.unavailable))
        #expect(await coordinator.audio(bookID: "good", fingerprint: "heart", key: good.key(0, 1)) == nil)
        await desk.mend()
        await coordinator.resume("bad").value
        try await reach(.finished, "bad", in: coordinator)
    }

    @Test func backgroundTimeWorksWhileInactiveAndEndsAtOnce() async throws {
        defer { clean() }
        let book = FakeBook(desk: desk)
        let coordinator = coordinator(store(), books: [book])
        coordinator.isActive = false
        await coordinator.start(book).value
        await desk.hold(at: 3)
        let time = Task { await coordinator.useBackgroundTime() }
        await desk.arrived()
        coordinator.endBackgroundTime()
        // Returns with the third segment still in hand.
        await time.value
        #expect(coordinator.status(for: "book")?.state == .waiting(.inactive))
        #expect(coordinator.hasPendingWork)
        await desk.release()
        await coordinator.useBackgroundTime()
        #expect(coordinator.status(for: "book")?.state == .finished)
        #expect(!coordinator.hasPendingWork)
    }
}
