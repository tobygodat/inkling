import Foundation
import Observation

/// Makes whole books' audio, one segment at a time and one book at a time, whenever the device can
/// spare it. Commands return at once. Await the task they return to know the change is on disk.
@MainActor @Observable
public final class BookRenderCoordinator {
    public typealias Opener = @MainActor (String) async -> (any BookRenderSource)?

    /// Kept current by a power monitor.
    public var conditions = BookRenderConditions() { didSet { if conditions != oldValue { update() } } }
    /// Whether to work outside background time. On iPhone, false once the app leaves the screen.
    public var isActive = true { didSet { if isActive != oldValue { update() } } }
    public var listening = false { didSet { if listening != oldValue { update() } } }
    /// Whether a background task has lent the app time.
    public private(set) var inBackgroundTime = false

    private var records: [String: BookRenderRecord] = [:]
    private var issues: [String: BookRenderFailure] = [:]
    private var full: BookRenderWait?
    private var working: String?

    @ObservationIgnored private let store: BookRenderStore
    @ObservationIgnored private let open: Opener
    @ObservationIgnored private let recheck: Duration
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var tail: Task<Void, Never>?
    @ObservationIgnored private var commands = 0
    /// The book most recently started, so it needn't be opened again to begin.
    @ObservationIgnored private var fresh: (any BookRenderSource)?
    @ObservationIgnored private var idle: [CheckedContinuation<Void, Never>] = []

    /// - Parameters:
    ///   - recheck: How often to look again when the disk is nearly full.
    ///   - open: Opens a book by ID after a relaunch, or `nil` if it can't be opened now.
    public init(store: BookRenderStore = .shared, recheck: Duration = .seconds(60), open: @escaping Opener) {
        self.store = store
        self.recheck = recheck
        self.open = open
    }

    // MARK: Status

    /// `nil` when the book has no audio and none was asked for. Pass the open book's fingerprint to
    /// learn that its audio is out of date before anything tries to continue it.
    public func status(for bookID: String, fingerprint: String? = nil) -> BookRenderStatus? {
        guard let record = records[bookID] else {
            return issues[bookID].map {
                BookRenderStatus(state: .failed($0), finishedChapters: 0, chapterCount: 0, fraction: 0, bytes: 0)
            }
        }
        let state: BookRenderStatus.State = if let fingerprint, BookRenderStore.hash(fingerprint) != record.fingerprint {
            .stale
        } else if let issue = issues[bookID] {
            .failed(issue)
        } else {
            switch record.phase {
            case .paused: .paused
            case .finished: .finished
            case .stale: .stale
            case .failed: .failed(.synthesis)
            case .queued: wait.map { .waiting($0) } ?? (working == bookID ? .rendering : .queued)
            }
        }
        let share = Double(record.chapter) + record.chapterFraction
        return BookRenderStatus(
            state: state, finishedChapters: min(record.chapter, record.chapterCount), chapterCount: record.chapterCount,
            fraction: record.phase == .finished ? 1 : min(1, share / Double(max(1, record.chapterCount))), bytes: record.bytes
        )
    }

    /// Every book with audio or a request for it, oldest request first.
    public var bookIDs: [String] { records.values.sorted { $0.requested < $1.requested }.map(\.bookID) }
    public var totalBytes: Int64 { records.values.reduce(0) { $0 + $1.bytes } }
    /// Whether background time would be of use. The cap only clears when a book is removed.
    public var hasPendingWork: Bool { next != nil && full != .limit }

    /// Finished audio for playback, even while the rest of the book is still being made.
    public func audio(bookID: String, fingerprint: String, key: String) async -> Data? {
        switch await store.lookup(bookID: bookID, fingerprint: fingerprint, key: key) {
        case .hit(let data): return data
        case .miss: return nil
        case .repair(let record):
            publish(record)
            update()
            return nil
        }
    }

    // MARK: Commands

    /// Call at launch. Unfinished books carry on when conditions allow. Later calls only wait their
    /// turn, or read the saved books again if a locked phone wouldn't give them up.
    @discardableResult
    public func restore() -> Task<Void, Never> { perform {} }

    /// Asks for a book's audio, or continues it. Audio from another fingerprint is replaced.
    @discardableResult
    public func start(_ source: any BookRenderSource) -> Task<Void, Never> {
        let id = source.bookID
        return perform(on: id) { [self] in
            if records[id].map({ $0.fingerprint != BookRenderStore.hash(source.fingerprint) }) == true { stopWork(on: id) }
            let record = try await store.start(bookID: id, fingerprint: source.fingerprint, chapterCount: source.chapterCount)
            records[id] = record
            if record.phase == .queued { fresh = source }
            if full == .limit { full = nil }
        }
    }

    /// Stops after at most the segment in hand, and stays stopped across launches.
    @discardableResult
    public func pause(_ bookID: String) -> Task<Void, Never> {
        stopWork(on: bookID)
        return perform(on: bookID) { [self] in
            guard let record = records[bookID], record.phase == .queued else { return }
            publish(try await store.setPhase(.paused, bookID: bookID, run: record.run))
        }
    }

    /// Continues a paused, failed or stale book from where it stopped. It opens the book again, so
    /// one that is still out of date goes back to stale.
    @discardableResult
    public func resume(_ bookID: String) -> Task<Void, Never> {
        perform(on: bookID) { [self] in
            guard let record = records[bookID], record.phase != .finished else { return }
            publish(try await store.setPhase(.queued, bookID: bookID, run: record.run))
            if full == .limit { full = nil }
        }
    }

    /// Gives up on an unfinished book and deletes what was made. A finished book is left alone.
    @discardableResult
    public func cancel(_ bookID: String) -> Task<Void, Never> {
        perform(on: bookID) { [self] in
            guard records[bookID]?.phase != .finished else { return }
            try await delete(bookID)
        }
    }

    /// Deletes a book's audio, finished or not.
    @discardableResult
    public func remove(_ bookID: String) -> Task<Void, Never> {
        perform(on: bookID) { [self] in try await delete(bookID) }
    }

    private func delete(_ bookID: String) async throws {
        stopWork(on: bookID)
        try await store.remove(bookID)
        records[bookID] = nil
        full = nil
    }

    /// Commands run in the order they were given, each after the saved books are read.
    private func perform(on bookID: String? = nil, _ change: @escaping @MainActor () async throws -> Void) -> Task<Void, Never> {
        commands += 1
        let task = Task { [self, tail] in
            await tail?.value
            do {
                if !loaded {
                    for record in try await store.all() { records[record.bookID] = record }
                    loaded = true
                }
                if let bookID { issues[bookID] = nil }
                try await change()
            } catch {
                if let bookID { issues[bookID] = .storage }
            }
            commands -= 1
            update()
        }
        tail = task
        return task
    }

    // MARK: Background time

    /// Works through what it can until nothing more can be done now or `endBackgroundTime` is called.
    public func useBackgroundTime() async {
        inBackgroundTime = true
        await restore().value
        if inBackgroundTime, worker != nil {
            await withCheckedContinuation { idle.append($0) }
        }
        inBackgroundTime = false
        update()
    }

    /// Returns `useBackgroundTime` at once. At most the segment in hand is lost.
    public func endBackgroundTime() {
        inBackgroundTime = false
        if !isActive { worker?.cancel() }
        releaseIdle()
    }

    private func releaseIdle() {
        let waiting = idle
        idle = []
        for continuation in waiting { continuation.resume() }
    }

    // MARK: Work

    private var wait: BookRenderWait? {
        if listening { return .listening }
        if !isActive && !inBackgroundTime { return .inactive }
        return conditions.wait ?? full
    }

    private var next: BookRenderRecord? {
        records.values.filter { $0.phase == .queued && issues[$0.bookID] == nil }.min { $0.requested < $1.requested }
    }

    private func stopWork(on bookID: String) {
        if fresh?.bookID == bookID { fresh = nil }
        if working == bookID { worker?.cancel() }
    }

    /// Takes a change from the store unless a newer one, or a new run, got here first.
    private func publish(_ record: BookRenderRecord?) {
        guard let record, let held = records[record.bookID], held.run == record.run, held.revision <= record.revision
        else { return }
        records[record.bookID] = record
    }

    /// Starts work if there is any and nothing holds it. A running worker checks for itself
    /// between segments, and a command waiting its turn may be about to stop this very book. Both
    /// come back here when they're done.
    private func update() {
        guard worker == nil, commands == 0 else { return }
        guard loaded, wait == nil, let record = next else {
            fresh = nil
            releaseIdle()
            return
        }
        if fresh?.bookID != record.bookID { fresh = nil }
        working = record.bookID
        worker = Task(priority: .utility) { [self] in
            #if os(macOS)
            // Keeps App Nap away without keeping the Mac awake.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Preparing book audio")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            #endif
            await render(record)
            if !Task.isCancelled { fresh = nil }
            worker = nil
            working = nil
            update()
        }
    }

    private func render(_ start: BookRenderRecord) async {
        let id = start.bookID
        do {
            var source = fresh?.bookID == id ? fresh : nil
            fresh = nil
            if source == nil { source = await open(id) }
            guard !Task.isCancelled else { return }
            guard let source, source.bookID == id else { issues[id] = .unavailable; return }
            let fingerprint = source.fingerprint
            guard BookRenderStore.hash(fingerprint) == start.fingerprint, source.chapterCount == start.chapterCount else {
                publish(try await store.setPhase(.stale, bookID: id, run: start.run))
                return
            }
            while !Task.isCancelled, wait == nil,
                  let record = records[id], record.run == start.run, record.phase == .queued {
                guard source.fingerprint == fingerprint else {
                    publish(try await store.setPhase(.stale, bookID: id, run: start.run))
                    return
                }
                guard try await step(record, in: source) else { return }
            }
        } catch BookRenderStore.Full.limit {
            full = .limit
        } catch BookRenderStore.Full.disk {
            full = .storage
            retry?.cancel()
            retry = Task { [weak self, recheck] in
                try? await Task.sleep(for: recheck)
                guard !Task.isCancelled, let self, self.full == .storage else { return }
                self.full = nil
                self.update()
            }
        } catch {
            if !Task.isCancelled { issues[id] = .storage }
        }
    }

    /// Makes one segment, or crosses into the next chapter. False when the book can't go on.
    private func step(_ record: BookRenderRecord, in source: any BookRenderSource) async throws -> Bool {
        let id = record.bookID, run = record.run, chapter = record.chapter
        guard chapter < record.chapterCount, let piece = source.next(chapter: chapter, offset: record.offset) else {
            publish(try await store.advance(bookID: id, run: run, chapter: chapter + 1, offset: 0,
                                            chapterFraction: 0, revision: record.revision))
            return true
        }
        guard piece.nextOffset > record.offset else { issues[id] = .source; return false }
        var audio: (key: String, data: Data)?
        if let synthesize = piece.synthesize, !(await store.contains(piece.key, bookID: id)) {
            try await store.checkSpace()
            guard let data = await attempt(synthesize) else {
                if !Task.isCancelled { publish(try await store.setPhase(.failed, bookID: id, run: run)) }
                return false
            }
            audio = (piece.key, data)
        }
        guard !Task.isCancelled else { return false }
        let share = source.length(chapter: chapter).map { min(1, Double(piece.nextOffset) / Double(max(1, $0))) } ?? 0
        publish(try await store.advance(bookID: id, run: run, chapter: chapter, offset: piece.nextOffset,
                                        chapterFraction: share, audio: audio, revision: record.revision))
        return true
    }

    private func attempt(_ synthesize: @Sendable () async throws -> Data) async -> Data? {
        for _ in 0..<2 where !Task.isCancelled {
            if let data = try? await synthesize(), !data.isEmpty { return Task.isCancelled ? nil : data }
        }
        return nil
    }
}
