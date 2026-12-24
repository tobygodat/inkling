import Foundation

/// One book's words, cut into the segments playback reads. The coordinator asks for one at a time
/// and never holds the book.
@MainActor
public protocol BookRenderSource: AnyObject {
    var bookID: String { get }
    /// Changes whenever the text, the voice or the way segments are cut or spoken does.
    var fingerprint: String { get }
    var chapterCount: Int { get }
    /// The first segment at or after a UTF-16 offset, or `nil` at the end of the chapter.
    func next(chapter: Int, offset: Int) -> BookRenderPiece?
    /// The chapter's UTF-16 length, for smoother progress. Optional: without it progress moves a
    /// chapter at a time.
    func length(chapter: Int) -> Int?
}

public extension BookRenderSource {
    func length(chapter: Int) -> Int? { nil }
}

public struct BookRenderPiece: Sendable {
    /// Names the audio exactly. Playback must look it up with the same key.
    public let key: String
    public let nextOffset: Int
    /// `nil` for a passage only the system voice can read, which is left for playback.
    public let synthesize: (@Sendable () async throws -> Data)?

    public init(key: String, nextOffset: Int, synthesize: (@Sendable () async throws -> Data)?) {
        self.key = key
        self.nextOffset = nextOffset
        self.synthesize = synthesize
    }
}

/// What the device is doing. The default holds everything until a monitor reports.
public struct BookRenderConditions: Equatable, Sendable {
    public var externalPower: Bool
    public var lowPowerMode: Bool
    public var thermalState: ProcessInfo.ThermalState

    public init(externalPower: Bool = false, lowPowerMode: Bool = false, thermalState: ProcessInfo.ThermalState = .nominal) {
        self.externalPower = externalPower
        self.lowPowerMode = lowPowerMode
        self.thermalState = thermalState
    }

    var wait: BookRenderWait? {
        if !externalPower { return .power }
        if lowPowerMode { return .lowPowerMode }
        return thermalState == .serious || thermalState == .critical ? .heat : nil
    }
}

/// Why a render is holding. Each clears without the reader doing anything, except `limit`.
public enum BookRenderWait: Equatable, Sendable {
    case power, lowPowerMode, heat
    /// The device is nearly full.
    case storage
    /// Book audio has reached its own cap. Removing a book makes room.
    case limit
    /// The app isn't active and has no background time.
    case inactive
    /// The synthesizer is serving the current page or a voice preview.
    case listening
}

public enum BookRenderFailure: Equatable, Sendable {
    /// A segment failed twice.
    case synthesis
    /// The book couldn't be opened. Tried again at the next launch or resume.
    case unavailable
    /// The source gave a segment that doesn't move forward.
    case source
    /// The audio folder couldn't be read or written.
    case storage
}

public struct BookRenderStatus: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// Behind another book, or about to start.
        case queued
        case rendering
        case waiting(BookRenderWait)
        case paused
        case finished
        /// The audio is from another text or voice. `start` replaces it.
        case stale
        case failed(BookRenderFailure)
    }

    public let state: State
    public let finishedChapters: Int
    public let chapterCount: Int
    /// 0 to 1, by chapter, and within the chapter when the source gives its length.
    public let fraction: Double
    /// Disk space this book's audio takes.
    public let bytes: Int64
}
