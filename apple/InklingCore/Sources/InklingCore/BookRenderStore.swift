import CryptoKit
import Foundation

/// Where one book's audio has got to. Hashes stand in for the fingerprint and the segment keys,
/// so nothing on disk can carry a line of the book.
struct BookRenderRecord: Codable, Equatable, Sendable {
    enum Phase: String, Codable { case queued, paused, finished, stale, failed }

    let bookID: String
    /// A new one each time a book starts over, so late work from the last run can't land in this one.
    let run: UUID
    let fingerprint: String
    let requested: Date
    var chapterCount: Int
    var phase = Phase.queued
    var chapter = 0
    var offset = 0
    /// How far through `chapter` the offset is, when the source knows its length.
    var chapterFraction = 0.0
    var bytes: Int64 = 0
    /// Counts changes, so an older copy arriving late is recognisable.
    var revision = 0

    /// Walk the book again, reusing every intact segment. A manual pause survives damage.
    mutating func revisit() {
        if phase == .finished { phase = .queued }
        chapter = 0
        chapterFraction = 0
        offset = 0
        revision += 1
    }
}

/// Finished book audio, one file a segment, kept beside the voices: outside the library, its sync
/// and backups. A file appears under its name only once it is whole.
public actor BookRenderStore {
    public static let shared = BookRenderStore(directory: root)

    private static var root: URL {
        let base = ProcessInfo.processInfo.environment["INKLING_DATA_DIR"].map {
            URL(filePath: $0, directoryHint: .isDirectory)
        } ?? URL.applicationSupportDirectory
        return base.appending(path: "InklingBookAudio/v1", directoryHint: .isDirectory)
    }

    enum Full: Error { case limit, disk }
    private struct Damaged: Error {}

    private let directory: URL
    private let limit: Int64
    private let reserve: Int64
    private let freeSpace: @Sendable (URL) -> Int64?
    private var records: [String: BookRenderRecord]?

    private var books: URL { directory.appending(path: "books", directoryHint: .isDirectory) }
    /// Half-written and half-deleted files. Emptied at launch.
    private var scratch: URL { directory.appending(path: "scratch", directoryHint: .isDirectory) }

    /// - Parameters:
    ///   - limit: The most every book's audio may take together. Kokoro's WAVs run about 173 MB an hour.
    ///   - reserve: Free space always left on the disk.
    ///   - freeSpace: `nil` when the disk won't say.
    public init(directory: URL, limit: Int64 = 4 << 30, reserve: Int64 = 2 << 30,
                freeSpace: @escaping @Sendable (URL) -> Int64? = BookRenderStore.availableSpace) {
        self.directory = directory
        self.limit = limit
        self.reserve = reserve
        self.freeSpace = freeSpace
    }

    public static func availableSpace(at url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        // Zero is also how a volume without purgeable space answers the first question.
        if let space = values.volumeAvailableCapacityForImportantUsage, space > 0 { return space }
        return values.volumeAvailableCapacity.map(Int64.init)
    }

    // MARK: Playback

    enum Lookup: Sendable {
        case hit(Data)
        case miss
        case repair(BookRenderRecord)
    }

    /// A seek into a sentence is a normal miss, not a reason to restart a book.
    func lookup(bookID: String, fingerprint: String, key: String) -> Lookup {
        guard var record = try? load()[bookID], record.fingerprint == Self.hash(fingerprint) else { return .miss }
        let file = file(key, in: bookID)
        guard let stored = try? Data(contentsOf: file) else { return .miss }
        let audio = stored.dropFirst(SHA256.byteCount)
        if !audio.isEmpty, SHA256.hash(data: audio).elementsEqual(stored.prefix(SHA256.byteCount)) {
            return .hit(Data(audio))
        }
        // Speak this one live. Repair the stored copy only under the normal power guards.
        do {
            try FileManager.default.removeItem(at: file)
            record.bytes = max(0, record.bytes - Int64(stored.count))
            record.revisit()
            try save(record)
            return .repair(record)
        } catch {
            return .miss
        }
    }

    // MARK: Rendering

    func all() throws -> [BookRenderRecord] { Array(try load().values) }

    /// Carries on with matching audio, or replaces audio made from another text or voice.
    func start(bookID: String, fingerprint: String, chapterCount: Int) throws -> BookRenderRecord {
        if let existing = try load()[bookID], existing.fingerprint == Self.hash(fingerprint),
           existing.chapterCount == chapterCount {
            return existing.phase == .finished ? existing : try setPhase(.queued, bookID: bookID, run: existing.run) ?? existing
        }
        try remove(bookID)
        try prepare()
        let record = BookRenderRecord(bookID: bookID, run: UUID(), fingerprint: Self.hash(fingerprint),
                                      requested: .now, chapterCount: chapterCount)
        try FileManager.default.createDirectory(at: folder(bookID), withIntermediateDirectories: true)
        try save(record)
        return record
    }

    /// `nil` when that run is gone.
    func setPhase(_ phase: BookRenderRecord.Phase, bookID: String, run: UUID) throws -> BookRenderRecord? {
        guard var record = try load()[bookID], record.run == run else { return nil }
        guard record.phase != phase else { return record }
        record.phase = phase
        record.revision += 1
        try save(record)
        return record
    }

    func contains(_ key: String, bookID: String) -> Bool {
        let size = try? file(key, in: bookID).resourceValues(forKeys: [.fileSizeKey]).fileSize
        return (size ?? 0) > SHA256.byteCount
    }

    /// Whether another segment may be made at all. Checked before the work of making it.
    func checkSpace() throws {
        if try total() >= limit { throw Full.limit }
        guard let free = freeSpace(directory), free > reserve else { throw Full.disk }
    }

    /// Keeps a segment's audio, then moves the place past it. A crash between the two finds the
    /// audio already there. `nil` when the run was removed or stopped meanwhile.
    func advance(bookID: String, run: UUID, chapter: Int, offset: Int, chapterFraction: Double,
                 audio: (key: String, data: Data)? = nil, revision: Int? = nil) throws -> BookRenderRecord? {
        guard var record = try load()[bookID], record.run == run, record.phase == .queued else { return nil }
        if let revision, record.revision != revision { return record }
        if let audio, !contains(audio.key, bookID: bookID) {
            let stored = Data(SHA256.hash(data: audio.data)) + audio.data
            let size = Int64(stored.count)
            if try total() + size > limit { throw Full.limit }
            guard let free = freeSpace(directory), free >= size, free - size >= reserve else { throw Full.disk }
            try write(stored, to: file(audio.key, in: bookID))
            record.bytes += size
            records?[bookID]?.bytes = record.bytes
        }
        record.chapter = chapter
        record.offset = offset
        record.chapterFraction = chapterFraction
        if chapter >= record.chapterCount { record.phase = .finished }
        record.revision += 1
        try save(record)
        return record
    }

    func remove(_ bookID: String) throws {
        guard try load()[bookID] != nil else { return }
        // Move it away whole first, so an interrupted delete can't leave a place without its audio.
        let trash = scratch.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: folder(bookID), to: trash)
        records?[bookID] = nil
        try? FileManager.default.removeItem(at: trash)
    }

    // MARK: Files

    static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func folder(_ bookID: String) -> URL {
        books.appending(path: Self.hash(bookID), directoryHint: .isDirectory)
    }

    private func file(_ key: String, in bookID: String) -> URL {
        folder(bookID).appending(path: Self.hash(key))
    }

    private func manifest(_ bookID: String) -> URL { folder(bookID).appending(path: "manifest.json") }

    private func total() throws -> Int64 { try load().values.reduce(0) { $0 + $1.bytes } }

    /// Reads what earlier launches left. A read that fails, as before a phone's first unlock,
    /// throws and is tried again later. Only a folder that can never be resumed is deleted.
    private func load() throws -> [String: BookRenderRecord] {
        if let records { return records }
        let files = FileManager.default
        var found: [String: BookRenderRecord] = [:]
        if files.fileExists(atPath: directory.path) {
            try excludeFromBackup()
            if files.fileExists(atPath: scratch.path) { try files.removeItem(at: scratch) }
        }
        if files.fileExists(atPath: books.path) {
            for folder in try files.contentsOfDirectory(at: books, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
                do {
                    let data = try Data(contentsOf: folder.appending(path: "manifest.json"))
                    var record = try JSONDecoder().decode(BookRenderRecord.self, from: data)
                    guard Self.hash(record.bookID) == folder.lastPathComponent,
                          record.chapterCount >= 0, (0...record.chapterCount).contains(record.chapter),
                          record.offset >= 0, (0...1).contains(record.chapterFraction),
                          (0..<Int.max / 2).contains(record.revision),
                          (record.phase == .finished) == (record.chapter == record.chapterCount)
                    else { throw Damaged() }
                    let actual = try size(of: folder)
                    if actual < record.bytes {
                        record.revisit()
                        record.bytes = actual
                        try save(record)
                    }
                    record.bytes = actual
                    found[record.bookID] = record
                } catch let error where error is DecodingError || error is Damaged
                    || (error as? CocoaError)?.code == .fileReadNoSuchFile {
                    try files.removeItem(at: folder)
                }
            }
        }
        records = found
        return found
    }

    private func size(of folder: URL) throws -> Int64 {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
            .filter { $0.lastPathComponent != "manifest.json" }
            .reduce(0) { $0 + Int64(try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
    }

    private func prepare() throws {
        var attributes: [FileAttributeKey: Any] = [:]
        #if os(iOS)
        // Overnight work runs on a locked phone. New files take their folder's protection.
        attributes[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
        #endif
        for folder in [directory, books, scratch] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: attributes)
        }
        try excludeFromBackup()
    }

    private func excludeFromBackup() throws {
        var root = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
    }

    private func save(_ record: BookRenderRecord) throws {
        try write(JSONEncoder().encode(record), to: manifest(record.bookID))
        records?[record.bookID] = record
    }

    /// Writes beside the target, flushes, then renames over it.
    private func write(_ data: Data, to file: URL) throws {
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let draft = scratch.appending(path: UUID().uuidString)
        do {
            try data.write(to: draft)
            let handle = try FileHandle(forWritingTo: draft)
            try handle.synchronize()
            try handle.close()
            guard rename(draft.path, file.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            try? FileManager.default.removeItem(at: draft)
            if (error as? CocoaError)?.code == .fileWriteOutOfSpace || (error as? POSIXError)?.code == .ENOSPC {
                throw Full.disk
            }
            throw error
        }
    }
}
